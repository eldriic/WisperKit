using System.Text.RegularExpressions;

namespace WisperKit.Core;

/// <summary>Vocabulaire personnel, saisi en texte libre (une entrée par ligne), mêmes règles que Vocabulary.swift :
/// <c>KQL</c> → mot à reconnaître, sa casse est rétablie ; <c>cool elle -> KQL</c> → remplacement
/// (<c>-></c>, <c>=></c> ou <c>→</c>), insensible à la casse, mot entier ; <c># commentaire</c> → ignoré.
/// Avec Whisper, les mots servent aussi d'amorce (prompt) ; avec Parakeet, ils sont appliqués après coup,
/// y compris mal entendus (Vocabulary.Fuzzy.cs).</summary>
public sealed partial class Vocabulary
{
    public sealed record Replacement(string Heard, string Written);

    /// <summary>Taille maximale de l'amorce (Whisper accepte environ 220 jetons ; on reste large).</summary>
    public const int PromptLimit = 400;
    private static readonly string[] Separators = ["->", "=>", "→"];

    public IReadOnlyList<string> Terms { get; }
    public IReadOnlyList<Replacement> Replacements { get; }

    public Vocabulary(string? text = null)
    {
        var terms = new List<string>();
        var replacements = new List<Replacement>();
        foreach (var entry in Entries(text))
        {
            if (entry.Removes || entry.Written.Length > 0) replacements.Add(new(entry.Heard, entry.Removes ? "" : entry.Written));
            else terms.Add(entry.Heard);
        }
        Terms = terms;
        Replacements = replacements;
    }

    /// <summary>Une ligne du vocabulaire telle que l'affiche l'écran Réglages : « quand j'entends <c>Heard</c> → écrire
    /// <c>Written</c> » ; <c>Written</c> vide = garder <c>Heard</c> tel quel ; <c>Removes</c> = retirer <c>Heard</c> du texte.</summary>
    public sealed record Entry(string Heard, string Written = "", bool Removes = false)
    {
        /// <summary>Forme texte de la ligne ; null si rien n'est entendu (ligne en cours de saisie).</summary>
        internal string? Line
        {
            get
            {
                var heard = Heard.Trim();
                var written = Written.Trim();
                if (heard.Length == 0) return null;
                if (Removes) return heard + " ->";
                if (written.Length == 0 || written == heard) return heard;
                return heard + " -> " + written;
            }
        }
    }

    /// <summary>Lit le texte libre : commentaires et lignes vides ignorés, séparateurs <c>-></c>, <c>=></c> ou <c>→</c>.</summary>
    public static List<Entry> Entries(string? text)
    {
        var output = new List<Entry>();
        foreach (var line in (text ?? "").Split('\n', '\r'))
        {
            var entry = line.Trim();
            if (entry.Length == 0 || entry.StartsWith('#')) continue;
            var (index, sep) = Separators.Select(s => (Index: entry.IndexOf(s, StringComparison.Ordinal), Sep: s))
                                         .Where(x => x.Index >= 0).OrderBy(x => x.Index)
                                         .FirstOrDefault((-1, ""));
            if (index >= 0)
            {
                var heard = entry[..index].Trim();
                var written = entry[(index + sep.Length)..].Trim();
                if (heard.Length > 0) output.Add(new(heard, written, written.Length == 0));
            }
            else
            {
                output.Add(new(entry));
            }
        }
        return output;
    }

    /// <summary>Inverse de <see cref="Entries"/> : une ligne par entrée, les lignes sans mot entendu sont omises.</summary>
    public static string Text(IEnumerable<Entry> entries) =>
        string.Join("\n", entries.Select(e => e.Line).OfType<string>());

    public bool IsEmpty => Terms.Count == 0 && Replacements.Count == 0;

    /// <summary>Amorce pour Whisper : les mots puis les formes écrites des remplacements, sans doublon ; null si vide.</summary>
    public string? Prompt
    {
        get
        {
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            var output = "";
            foreach (var word in Terms.Concat(Replacements.Select(r => r.Written)))
            {
                if (word.Length == 0 || !seen.Add(word)) continue;
                var next = output.Length == 0 ? word : output + ", " + word;
                if (next.Length > PromptLimit) break;
                output = next;
            }
            return output.Length == 0 ? null : output;
        }
    }

    /// <summary>Applique les remplacements (les plus longs d'abord), la casse des mots puis la correspondance
    /// approximative (Vocabulary.Fuzzy.cs).</summary>
    public string Apply(string text)
    {
        var output = text;
        foreach (var r in Replacements.OrderByDescending(r => r.Heard.Length))
            output = ReplaceWholeWord(r.Heard, r.Written, output);
        foreach (var term in Terms)
            output = ReplaceWholeWord(term, term, output);
        output = ApplyFuzzy(output);
        if (Replacements.Any(r => r.Written.Length == 0))
        {
            // Un mot supprimé laisse des espaces doubles ou un espace avant la ponctuation.
            output = DoubleSpaces().Replace(output, " ");
            output = SpaceBeforePunctuation().Replace(output, "$1").Trim(' ');
        }
        return output;
    }

    /// <summary>Whisper recopie parfois son amorce quand il n'entend rien : ce texte-là n'est pas une dictée.</summary>
    public bool IsPromptEcho(string text)
    {
        if (Prompt is not { } prompt) return false;
        static string Key(string s) => s.ToLowerInvariant().Trim(' ', '.', ',', '!', '…', '\n', '\r', '\t');
        return Key(text) == Key(prompt);
    }

    /// <summary>Mot entier : pas de lettre ni de chiffre collé avant ou après.</summary>
    internal static string ReplaceWholeWord(string word, string replacement, string text) =>
        Regex.Replace(text, @"(?<![\p{L}\p{N}])" + Regex.Escape(word) + @"(?![\p{L}\p{N}])",
                      _ => replacement, RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);

    [GeneratedRegex(" {2,}")]
    private static partial Regex DoubleSpaces();

    [GeneratedRegex(@" +([,.;:!?…])")]
    private static partial Regex SpaceBeforePunctuation();
}
