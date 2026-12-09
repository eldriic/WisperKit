using WisperKit.Core;

namespace WisperKit.Core.Tests;

// Mêmes cas que VoiceCommandsTests.swift et DictationFeaturesTests.swift (parité macOS / Windows).
public class VoiceCommandsTests
{
    private static string Run(string s) => VoiceCommands.Apply(s).Text;

    [Fact]
    public void PlainTextIsUnchanged() => Assert.Equal("Bonjour, je lance le scan.", Run("Bonjour, je lance le scan."));

    [Theory]
    [InlineData("Bonjour. Nouvelle ligne. Comment vas-tu ?", "Bonjour.\nComment vas-tu ?")]
    [InlineData("Salut, nouvelle ligne merci", "Salut\nMerci")]
    [InlineData("Titre nouveau paragraphe le corps", "Titre\n\nLe corps")]
    [InlineData("Hello new line world", "Hello\nWorld")]
    [InlineData("bonjour virgule ça va point d'interrogation", "bonjour, ça va?")]
    [InlineData("Bonjour, virgule, ça va", "Bonjour, ça va")]
    [InlineData("hello comma world exclamation mark", "hello, world!")]
    [InlineData("wait question mark then go", "wait? Then go")]
    [InlineData("Le point clé est là", "Le point clé est là")]
    [InlineData("C'est fini point", "C'est fini.")]
    [InlineData("C'est fini point. Nouvelle ligne la suite", "C'est fini.\nLa suite")]
    [InlineData("The trial period ends today", "The trial period ends today")]
    [InlineData("It ends today period", "It ends today.")]
    [InlineData("Voici deux points", "Voici:")]
    [InlineData("Il a deux points d'avance", "Il a deux points d'avance")]
    [InlineData("Bonjour NOUVELLE LIGNE fin", "Bonjour\nFin")]
    public void Commands(string input, string expected) => Assert.Equal(expected, Run(input));

    [Fact]
    public void DeleteThat()
    {
        Assert.Equal(new VoiceCommands.Result("Bonjour Pierre", false), VoiceCommands.Apply("Bonjour Paul, supprime ça. Bonjour Pierre"));
        Assert.Equal(new VoiceCommands.Result("", false), VoiceCommands.Apply("Une phrase ratée scratch that"));
        Assert.Equal(new VoiceCommands.Result("", true), VoiceCommands.Apply("Supprime ça."));
        Assert.Equal(new VoiceCommands.Result("", true), VoiceCommands.Apply("delete that"));
    }
}

sealed class LiveRecorder : IAudioRecorder
{
    public float[] Samples = Enumerable.Range(0, 32_000).Select(i => 0.2f * MathF.Sin(i * 0.2f)).ToArray();
    public float Level => 0;
    public void Start() { }
    public float[] Stop() => Samples;
    public float[] RecentSamples(double seconds) => Samples[^Math.Min(Samples.Length, (int)(seconds * 16_000))..];
}

sealed class ScriptedTranscriber(params string[] texts) : ITranscriber
{
    private readonly Queue<string> _texts = new(texts);
    public readonly List<(string Language, bool Translate)> Calls = [];
    public Task<string> TranscribeAsync(float[] samples, string language, bool translate, string? prompt, CancellationToken ct)
    {
        lock (Calls) Calls.Add((language, translate));
        return Task.FromResult(_texts.Count > 1 ? _texts.Dequeue() : _texts.Peek());
    }
}

public class DictationFeaturesTests
{
    private static async Task Dictate(DictationController c)
    {
        c.Toggle(); c.Toggle();
        await c.WaitForCompletionAsync();
    }

    [Fact]
    public async Task VoiceCommandsAreAppliedAndCanBeTurnedOff()
    {
        var out_ = new FakeOutput();
        var c = new DictationController(new FakeRecorder(), new FakeTranscriber { Text = "Bonjour nouvelle ligne merci" }, out_);
        await Dictate(c);
        c.VoiceCommands = false;
        await Dictate(c);
        Assert.Equal(["Bonjour\nMerci", "Bonjour nouvelle ligne merci"], out_.Delivered);
    }

    [Fact]
    public async Task DeleteThatErasesPreviousInsertion()
    {
        var out_ = new FakeOutput();
        var c = new DictationController(new FakeRecorder(), new ScriptedTranscriber("Bonjour Paul.", "Supprime ça."), out_);
        var events = new List<DictationController.Event>();
        c.EventRaised += events.Add;
        await Dictate(c);
        await Dictate(c);
        Assert.Equal(["Bonjour Paul.".Length], out_.Erased);
        Assert.Empty(c.History);
        Assert.IsType<DictationController.Event.Erased>(events[^1]);
    }

    [Fact]
    public async Task DeleteThatDoesNothingWhenOnlyCopiedOrTooLate()
    {
        var out_ = new FakeOutput();
        var c = new DictationController(new FakeRecorder(), new ScriptedTranscriber("Bonjour Paul.", "Supprime ça."), out_)
            { AutoInsert = false };
        await Dictate(c); await Dictate(c);
        Assert.Empty(out_.Erased);

        var late = new DictationController(new FakeRecorder(), new ScriptedTranscriber("Bonjour Paul.", "Supprime ça."), out_)
            { UndoWindow = TimeSpan.Zero };
        await Dictate(late);
        await Task.Delay(5);
        await Dictate(late);
        Assert.Empty(out_.Erased);
    }

    [Fact]
    public async Task HistoryKeepsFiveNewestWithoutDuplicates()
    {
        var c = new DictationController(new FakeRecorder(),
            new ScriptedTranscriber("Un.", "Deux.", "Trois.", "Un.", "Quatre.", "Cinq.", "Six."), new FakeOutput());
        for (var i = 0; i < 7; i++) await Dictate(c);
        Assert.Equal(["Six.", "Cinq.", "Quatre.", "Un.", "Trois."], c.History);
        Assert.Equal("Six.", c.LastText);
        c.ClearHistory();
        Assert.Empty(c.History);
    }

    [Fact]
    public async Task ReinsertDeliversAndMovesToTop()
    {
        var out_ = new FakeOutput();
        var c = new DictationController(new FakeRecorder(), new ScriptedTranscriber("Un.", "Deux."), out_);
        await Dictate(c); await Dictate(c);
        Assert.Equal(DeliveryResult.Pasted, c.Reinsert("Un."));
        Assert.Equal("Un.", out_.Delivered[^1]);
        Assert.Equal(["Un.", "Deux."], c.History);
    }

    [Fact]
    public async Task ProfileOverridesLanguageTranslationAndMethod()
    {
        var out_ = new FakeOutput();
        var t = new ScriptedTranscriber("Hello.");
        var c = new DictationController(new FakeRecorder(), t, out_)
        {
            Language = "fr",
            ProfileProvider = () => new AppProfile("WindowsTerminal", "Terminal") { Language = "en", Translate = true, Insertion = InsertionMethod.Type },
        };
        await Dictate(c);
        Assert.Equal(("en", true), t.Calls[0]);
        Assert.Equal([InsertionMethod.Type], out_.Methods);
        Assert.Equal("Terminal", c.ActiveProfile?.Name);
    }

    [Fact]
    public async Task ProfileWithNullsKeepsGeneralSettings()
    {
        var out_ = new FakeOutput();
        var t = new ScriptedTranscriber("Salut.");
        var c = new DictationController(new FakeRecorder(), t, out_) { Language = "fr", ProfileProvider = () => new AppProfile("x", "X") };
        await Dictate(c);
        Assert.Equal(("fr", false), t.Calls[0]);
        Assert.Equal([InsertionMethod.Paste], out_.Methods);
    }

    [Fact]
    public void ProfilesRoundTripInSettings()
    {
        var path = Path.Combine(Path.GetTempPath(), "wk-prof-" + Guid.NewGuid() + ".json");
        var s = new AppSettings
        {
            Profiles = [new("slack", "Slack") { Language = "fr" }, new("WindowsTerminal", "Terminal") { Insertion = InsertionMethod.Type }],
        };
        s.Save(path);
        var loaded = AppSettings.Load(path);
        File.Delete(path);
        Assert.Equal(s.Profiles, loaded.Profiles);
        Assert.True(loaded.VoiceCommands);
        Assert.True(loaded.LivePreview);
    }

    [Fact]
    public async Task LivePreviewShowsTextWhileRecording()
    {
        var c = new DictationController(new LiveRecorder(), new ScriptedTranscriber("Bonjour virgule le monde"), new FakeOutput())
            { PreviewInterval = TimeSpan.FromMilliseconds(20) };
        c.Start();
        for (var i = 0; i < 100 && c.LiveText.Length == 0; i++) await Task.Delay(10);
        Assert.Equal("Bonjour, le monde", c.LiveText);
        c.Stop();
        Assert.Equal("", c.LiveText);
        await c.WaitForCompletionAsync();
    }

    [Fact]
    public async Task LivePreviewOffNeverTranscribesDuringRecording()
    {
        var t = new ScriptedTranscriber("x");
        var c = new DictationController(new LiveRecorder(), t, new FakeOutput())
            { PreviewInterval = TimeSpan.FromMilliseconds(10), LivePreview = false };
        c.Start();
        await Task.Delay(80);
        Assert.Empty(t.Calls);
        c.Cancel();
    }
}
