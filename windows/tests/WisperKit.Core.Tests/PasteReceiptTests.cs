using WisperKit.Core;

namespace WisperKit.Core.Tests;

// Mêmes cas que Tests/WisperKitCoreTests/PasteReceiptTests.swift (parité macOS / Windows).
public class PasteReceiptTests
{
    [Fact]
    public void WaitsWhileNothingIsRead()
    {
        var r = new PasteReceipt(0);
        r.Injected(0.05);
        Assert.Null(r.Evaluate(2));
    }

    [Fact]
    public void RestoresAfterQuietPeriodFollowingRead()
    {
        var r = new PasteReceipt(0);
        r.Injected(0.05);
        r.Received(1.5);
        Assert.Null(r.Evaluate(1.6));
        Assert.True(r.Evaluate(1.71));
    }

    [Fact]
    public void NewReadRestartsQuietPeriod()
    {
        var r = new PasteReceipt(0);
        r.Injected(0.05);
        r.Received(1.0);
        r.Received(1.15);
        Assert.Null(r.Evaluate(1.25));
        Assert.True(r.Evaluate(1.36));
    }

    [Fact]
    public void IgnoresReadsBeforeShortcut()
    {
        var r = new PasteReceipt(0);
        r.Received(0.01);
        r.Injected(0.05);
        Assert.False(r.WasRead);
        Assert.Null(r.Evaluate(1));
    }

    [Fact]
    public void RestoresAnywayAfterTimeout()
    {
        var r = new PasteReceipt(0);
        r.Injected(0.05);
        Assert.Null(r.Evaluate(PasteReceipt.Timeout - 0.01));
        Assert.True(r.Evaluate(PasteReceipt.Timeout));
    }

    [Fact]
    public void FailedShortcutRestoresQuickly()
    {
        var r = new PasteReceipt(0);
        r.Injected(0.05, succeeded: false);
        Assert.Null(r.Evaluate(0.3));
        Assert.True(r.Evaluate(0.6));
    }

    [Fact]
    public void UserCopyWins()
    {
        var r = new PasteReceipt(0);
        r.Injected(0.05);
        r.Received(0.5);
        r.LostOwnership();
        Assert.False(r.Evaluate(5));
    }
}
