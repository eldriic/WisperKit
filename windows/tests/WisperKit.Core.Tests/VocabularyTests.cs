using WisperKit.Core;

namespace WisperKit.Core.Tests;

// Mêmes cas que Tests/WisperKitCoreTests/VocabularyTests.swift (parité macOS / Windows).
public class VocabularyTests
{
    [Fact]
    public void ParsesTermsReplacementsAndComments()
    {
        var v = new Vocabulary("# outils SOC\nKQL\n  Sentinel  \r\ncool elle -> KQL\nedr => EDR\neldric → eldriic\n");
        Assert.Equal(["KQL", "Sentinel"], v.Terms);
        Assert.Equal(["cool elle", "edr", "eldric"], v.Replacements.Select(r => r.Heard));
        Assert.Equal(["KQL", "EDR", "eldriic"], v.Replacements.Select(r => r.Written));
    }

    [Fact]
    public void EmptyTextIsEmpty()
    {
        Assert.True(new Vocabulary("").IsEmpty);
        Assert.True(new Vocabulary("# rien\n\n  ").IsEmpty);
        Assert.Null(new Vocabulary().Prompt);
        Assert.True(new Vocabulary("-> KQL").IsEmpty);
    }

    [Fact]
    public void PromptIsBounded() =>
        Assert.True(new Vocabulary(string.Join("\n", Enumerable.Range(1, 200).Select(i => $"mot{i}"))).Prompt!.Length
                    <= Vocabulary.PromptLimit);
}

/// <summary>Cas de SpeechTrimmer : voir ParityTests (Tests/Fixtures/parity.json).</summary>
public class SpeechTrimmerTests
{
    internal static float[] Tone(double seconds, float amplitude) =>
        Enumerable.Range(0, (int)(seconds * 16_000)).Select(i => amplitude * MathF.Sin(i * 0.2f)).ToArray();
}

public class DictationVocabularyTests
{
    [Fact]
    public async Task AppliesVocabularyAndPassesPrompt()
    {
        var t = new FakeTranscriber { Text = " une requête kql sur l'edr " };
        var out_ = new FakeOutput();
        var c = new DictationController(new FakeRecorder(), t, out_) { Vocabulary = new Vocabulary("KQL\nedr -> EDR") };
        c.Toggle(); c.Toggle();
        await c.WaitForCompletionAsync();
        Assert.Equal(["une requête KQL sur l'EDR"], out_.Delivered);
        Assert.Equal(["KQL, EDR"], t.Prompts);
    }

    [Fact]
    public async Task NoVocabularyMeansNoPrompt()
    {
        var t = new FakeTranscriber();
        var c = new DictationController(new FakeRecorder(), t, new FakeOutput());
        c.Toggle(); c.Toggle();
        await c.WaitForCompletionAsync();
        Assert.Equal([null], t.Prompts);
    }

    [Fact]
    public async Task PromptEchoIsNotPasted()
    {
        var out_ = new FakeOutput();
        var c = new DictationController(new FakeRecorder(), new FakeTranscriber { Text = "KQL, Sentinel." }, out_)
            { Vocabulary = new Vocabulary("KQL\nSentinel") };
        var events = new List<DictationController.Event>();
        c.EventRaised += events.Add;
        c.Toggle(); c.Toggle();
        await c.WaitForCompletionAsync();
        Assert.Empty(out_.Delivered);
        Assert.IsType<DictationController.Event.Cancelled>(events[^1]);
    }

    [Fact]
    public async Task SilentRecordingSkipsTranscription()
    {
        var t = new FakeTranscriber();
        var c = new DictationController(new FakeRecorder { Samples = new float[16_000] }, t, new FakeOutput());
        var events = new List<DictationController.Event>();
        c.EventRaised += events.Add;
        c.Toggle(); c.Toggle();
        await c.WaitForCompletionAsync();
        Assert.Empty(t.SampleCounts);
        Assert.Equal(DictationController.DictationState.Idle, c.State);
        Assert.IsType<DictationController.Event.Cancelled>(events[^1]);
    }

    [Fact]
    public async Task TrimmedAudioIsSentToTranscriber()
    {
        var quiet = SpeechTrimmerTests.Tone(1, 0.001f);
        var rec = new FakeRecorder { Samples = [.. quiet, .. SpeechTrimmerTests.Tone(1, 0.2f), .. quiet] };
        var t = new FakeTranscriber();
        var c = new DictationController(rec, t, new FakeOutput());
        c.Toggle(); c.Toggle();
        await c.WaitForCompletionAsync();
        Assert.Single(t.SampleCounts);
        Assert.True(t.SampleCounts[0] < rec.Samples.Length);
    }
}
