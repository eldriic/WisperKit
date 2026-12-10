namespace WisperKit.Core;

/// <summary>Langues du menu « Langue de dictée », en plus de « Auto » : les 25 langues européennes de Parakeet
/// et Canary, plus celles de Cohere. Whisper les connaît toutes. Même liste que macOS
/// (cas partagés : Tests/Fixtures/parity.json, <c>dictationLanguages</c>).</summary>
public static class DictationLanguages
{
    /// <summary>Code ISO 639-1 et nom anglais (clé de traduction).</summary>
    public static IReadOnlyList<(string Code, string Name)> All { get; } =
    [
        ("en", "English"), ("fr", "French"), ("de", "German"),
        ("es", "Spanish"), ("it", "Italian"), ("pt", "Portuguese"),
        ("nl", "Dutch"), ("pl", "Polish"), ("ru", "Russian"),
        ("uk", "Ukrainian"), ("cs", "Czech"), ("sk", "Slovak"),
        ("sl", "Slovenian"), ("hr", "Croatian"), ("bg", "Bulgarian"),
        ("ro", "Romanian"), ("hu", "Hungarian"), ("el", "Greek"),
        ("da", "Danish"), ("sv", "Swedish"), ("fi", "Finnish"),
        ("et", "Estonian"), ("lv", "Latvian"), ("lt", "Lithuanian"),
        ("mt", "Maltese"), ("ar", "Arabic"), ("ja", "Japanese"),
        ("zh", "Chinese"), ("ko", "Korean"), ("vi", "Vietnamese"),
    ];
}
