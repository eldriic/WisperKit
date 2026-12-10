using System.Text.Json;
using WisperKit.Core;

namespace WisperKit.Core.Tests;

/// <summary>Cas partagés avec les tests macOS (ParityTests.swift) : Tests/Fixtures/parity.json, copié à côté
/// des binaires de test. Un cas ajouté là-bas est vérifié des deux côtés.</summary>
public class ParityTests
{
    private static readonly JsonElement Root = JsonDocument.Parse(
        File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", "parity.json"))).RootElement;

    private static IEnumerable<JsonElement> Cases(string name) => Root.GetProperty(name).EnumerateArray();

    private static string? OptString(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;

    public static TheoryData<string, string> TextCleanerCases()
    {
        var data = new TheoryData<string, string>();
        foreach (var c in Cases("textCleaner")) data.Add(c.GetProperty("input").GetString()!, c.GetProperty("expected").GetString()!);
        return data;
    }

    public static TheoryData<string, string, bool> VoiceCommandCases()
    {
        var data = new TheoryData<string, string, bool>();
        foreach (var c in Cases("voiceCommands"))
            data.Add(c.GetProperty("input").GetString()!, c.GetProperty("expected").GetString()!,
                     c.TryGetProperty("undoPrevious", out var u) && u.GetBoolean());
        return data;
    }

    public static TheoryData<string, string, string> VocabularyCases()
    {
        var data = new TheoryData<string, string, string>();
        foreach (var c in Cases("vocabulary"))
            data.Add(c.GetProperty("vocabulary").GetString()!, c.GetProperty("input").GetString()!, c.GetProperty("expected").GetString()!);
        return data;
    }

    public static TheoryData<string, string?> PromptCases()
    {
        var data = new TheoryData<string, string?>();
        foreach (var c in Cases("vocabularyPrompt")) data.Add(c.GetProperty("vocabulary").GetString()!, OptString(c, "prompt"));
        return data;
    }

    public static TheoryData<string, string, bool> EchoCases()
    {
        var data = new TheoryData<string, string, bool>();
        foreach (var c in Cases("promptEcho"))
            data.Add(c.GetProperty("vocabulary").GetString()!, c.GetProperty("input").GetString()!, c.GetProperty("isEcho").GetBoolean());
        return data;
    }

    public static TheoryData<string> EntriesCases()
    {
        var data = new TheoryData<string>();
        foreach (var c in Cases("vocabularyEntries")) data.Add(c.GetProperty("text").GetString()!);
        return data;
    }

    [Fact]
    public void DictationLanguagesMatch() =>
        Assert.Equal(Cases("dictationLanguages").Select(e => e.GetString()!), DictationLanguages.All.Select(l => l.Code));

    public static TheoryData<int> LanguageCases()
    {
        var data = new TheoryData<int>();
        for (var i = 0; i < Cases("explicitLanguage").Count(); i++) data.Add(i);
        return data;
    }

    [Theory, MemberData(nameof(LanguageCases))]
    public void ExplicitLanguageMatches(int index)
    {
        var c = Cases("explicitLanguage").ElementAt(index);
        var supported = c.GetProperty("supported").EnumerateArray().Select(e => e.GetString()!).ToList();
        Assert.Equal(c.GetProperty("expected").GetString(),
                     ExplicitLanguage.Resolve(OptString(c, "requested"), supported, OptString(c, "system")));
    }

    public static TheoryData<string> TrimCases()
    {
        var data = new TheoryData<string>();
        foreach (var c in Cases("speechTrimmer")) data.Add(c.GetProperty("name").GetString()!);
        return data;
    }

    [Theory, MemberData(nameof(TextCleanerCases))]
    public void TextCleanerMatches(string input, string expected) => Assert.Equal(expected, TextCleaner.Clean(input));

    [Theory, MemberData(nameof(VoiceCommandCases))]
    public void VoiceCommandsMatch(string input, string expected, bool undoPrevious) =>
        Assert.Equal(new VoiceCommands.Result(expected, undoPrevious), VoiceCommands.Apply(input));

    [Theory, MemberData(nameof(VocabularyCases))]
    public void VocabularyMatches(string vocabulary, string input, string expected) =>
        Assert.Equal(expected, new Vocabulary(vocabulary).Apply(input));

    [Theory, MemberData(nameof(PromptCases))]
    public void VocabularyPromptMatches(string vocabulary, string? prompt) => Assert.Equal(prompt, new Vocabulary(vocabulary).Prompt);

    [Theory, MemberData(nameof(EchoCases))]
    public void PromptEchoMatches(string vocabulary, string input, bool isEcho) =>
        Assert.Equal(isEcho, new Vocabulary(vocabulary).IsPromptEcho(input));

    [Theory, MemberData(nameof(EntriesCases))]
    public void VocabularyEntriesMatch(string text)
    {
        var c = Cases("vocabularyEntries").First(e => e.GetProperty("text").GetString() == text);
        var expected = c.GetProperty("entries").EnumerateArray()
            .Select(e => new Vocabulary.Entry(e.GetProperty("heard").GetString()!, e.GetProperty("written").GetString()!,
                                              e.GetProperty("removes").GetBoolean()));
        var entries = Vocabulary.Entries(text);
        Assert.Equal(expected, entries);
        var normalized = c.GetProperty("normalized").GetString()!;
        Assert.Equal(normalized, Vocabulary.Text(entries));
        // Le texte normalisé produit le même comportement que l'original.
        Vocabulary before = new(text), after = new(normalized);
        Assert.Equal(before.Prompt, after.Prompt);
        const string sample = "le edr et siem sur Sentinel, euh KQL";
        Assert.Equal(before.Apply(sample), after.Apply(sample));
    }

    /// <summary>Même génération que ParityTests.swift : amplitude · sin(i · 0,2), i repartant de 0 à chaque segment.</summary>
    [Theory, MemberData(nameof(TrimCases))]
    public void SpeechTrimmerMatches(string name)
    {
        var c = Cases("speechTrimmer").Single(e => e.GetProperty("name").GetString() == name);
        var samples = c.GetProperty("segments").EnumerateArray()
            .SelectMany(s =>
            {
                var amplitude = s.GetProperty("amplitude").GetSingle();
                return Enumerable.Range(0, (int)(s.GetProperty("seconds").GetDouble() * 16_000))
                    .Select(i => amplitude * MathF.Sin(i * 0.2f));
            })
            .ToArray();
        var expected = c.GetProperty("expected");
        var kept = SpeechTrimmer.Trim(samples);
        if (expected.ValueKind == JsonValueKind.String)
        {
            Assert.Equal("silent", expected.GetString());
            Assert.Null(kept);
        }
        else
        {
            Assert.NotNull(kept);
            Assert.Equal(samples[expected.GetProperty("start").GetInt32()..expected.GetProperty("end").GetInt32()], kept);
        }
    }
}
