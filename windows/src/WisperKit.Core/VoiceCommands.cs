using System.Text;
using System.Text.RegularExpressions;

namespace WisperKit.Core;

/// <summary>Commandes dites pendant la dictée, en français et en anglais (mêmes règles que VoiceCommands.swift) :
/// retours à la ligne, ponctuation (« point » et « deux points » seulement en fin de phrase), et
/// « supprime ça » qui efface ce qui précède, ou, dit seul, la dictée précédente.</summary>
public static class VoiceCommands
{
    public readonly record struct Result(string Text, bool UndoPrevious);

    // Marqueurs internes : ponctuation insérée par une commande, et majuscule à mettre ensuite.
    private const string Inserted = "\u001F";
    private const string Capitalize = "\u001E";

    private static readonly string[] DeletePhrases = ["supprime ça", "supprime ca", "efface ça", "efface ca", "delete that", "scratch that"];
    private static readonly string[] ParagraphPhrases = ["nouveau paragraphe", "new paragraph"];
    private static readonly string[] LinePhrases = ["nouvelle ligne", "à la ligne", "a la ligne", "new line", "newline"];
    private static readonly (string[] Words, string Mark, bool Cap)[] Anywhere =
    [
        (["point d'interrogation", "point d’interrogation", "question mark"], "?", true),
        (["point d'exclamation", "point d’exclamation", "exclamation mark", "exclamation point"], "!", true),
        (["virgule", "comma"], ",", false),
        (["point-virgule", "point virgule", "semicolon"], ";", false),
    ];
    private static readonly (string[] Words, string Mark, bool Cap)[] AtEnd =
    [
        (["deux points", "deux-points", "colon"], ":", false),
        (["point final", "point", "period", "full stop"], ".", true),
    ];

    public static Result Apply(string raw)
    {
        var deletes = Matches(DeletePhrases, raw);
        if (deletes.Count > 0)
        {
            var last = deletes[^1];
            var before = raw[..last.Index].Trim().Trim(PunctuationAndSpace);
            var rest = Finish(raw[(last.Index + last.Length)..]);
            return new(rest, rest.Length == 0 && before.Length == 0);
        }
        return new(Finish(raw), false);
    }

    private static readonly char[] PunctuationAndSpace = [' ', '\t', '\n', '\r', '.', ',', ';', ':', '!', '?', '…'];

    private static string Finish(string input)
    {
        var text = input;
        const string sep = "[ \\t]*";
        const string trailing = "[.,;:!?]?[ \\t]*";
        text = Replace(ParagraphPhrases, text, ",?" + sep, trailing, "\n\n" + Capitalize);
        text = Replace(LinePhrases, text, ",?" + sep, trailing, "\n" + Capitalize);
        foreach (var (words, mark, cap) in Anywhere)
            text = Replace(words, text, "[,.]?" + sep, "[.,]?", Inserted + mark + (cap ? Capitalize : ""));
        foreach (var (words, mark, cap) in AtEnd)
            text = Replace(words, text, "[,.]?" + sep, "[.,!]?(?=[ \\t]*(?:\\n|" + Capitalize + "|$))",
                           Inserted + mark + (cap ? Capitalize : ""));
        // Espace après une ponctuation insérée, suivie d'un mot.
        text = Regex.Replace(text, Inserted + "([,.;:!?])(" + Capitalize + "?)[ \\t]*(?=[\\p{L}\\p{N}«\"])",
                             Inserted + "$1$2 ");
        text = CapitalizeMarked(text).Replace(Inserted, "");
        text = Regex.Replace(text, "[ \\t]*\\n[ \\t]*", "\n");
        return text.Trim(' ', '\t');
    }

    /// <summary>Met en majuscule la première lettre qui suit chaque marqueur.</summary>
    private static string CapitalizeMarked(string text)
    {
        var output = new StringBuilder();
        var pending = false;
        foreach (var ch in text)
        {
            if (ch.ToString() == Capitalize) { pending = true; continue; }
            if (pending && char.IsLetter(ch)) { output.Append(char.ToUpperInvariant(ch)); pending = false; continue; }
            if (pending && !(char.IsWhiteSpace(ch) || ch.ToString() == Inserted || char.IsPunctuation(ch))) pending = false;
            output.Append(ch);
        }
        return output.ToString();
    }

    private static string Alternation(string[] words) =>
        string.Join("|", words.Select(w => Regex.Escape(w).Replace("\\ ", "[ \\t]+")));

    private static string Replace(string[] words, string text, string before, string after, string replacement) =>
        Regex.Replace(text, before + "(?<![\\p{L}\\p{N}])(?:" + Alternation(words) + ")(?![\\p{L}\\p{N}])" + after,
                      _ => replacement, RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    private static MatchCollection Matches(string[] words, string text) =>
        Regex.Matches(text, "(?<![\\p{L}\\p{N}])(?:" + Alternation(words) + ")(?![\\p{L}\\p{N}])[.!]?",
                      RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
}
