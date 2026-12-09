using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace WisperKit.Core;

/// <summary>Correspondance approximative des mots du vocabulaire. Parakeet n'a pas d'amorce : il écrit
/// « eldric », « kubernets » ou « charge b » au lieu de « eldriic », « Kubernetes », « ChargeBee ».
/// On rapproche les mots dictés (seuls ou par groupes de 2-3, pour un mot coupé en deux) des mots du
/// vocabulaire par distance d'édition, sans accents ni casse. Volontairement prudent pour ne pas abîmer
/// du français courant : mots de 5 lettres et plus, 1 faute tolérée (2 à partir de 9 lettres), même première
/// lettre (c/k/q équivalents), et un simple ajout en fin de mot (pluriel, « sentinelle ») n'est pas corrigé.
/// Même règle que VocabularyFuzzy.swift.</summary>
public sealed partial class Vocabulary
{
    internal const int FuzzyMinLength = 5;

    private sealed record FuzzyTerm(string Term, string Key, int Words);

    /// <summary>Mots éligibles : lettres, chiffres, espaces et tirets seulement (« $HOME » ou « C++ » restent exacts).</summary>
    private IEnumerable<FuzzyTerm> FuzzyTerms() =>
        Terms.Where(t => t.All(c => char.IsLetterOrDigit(c) || c is ' ' or '-'))
             .Select(t => new FuzzyTerm(t, MatchKey(t), t.Split([' ', '-'], StringSplitOptions.RemoveEmptyEntries).Length))
             .Where(t => t.Key.Length >= FuzzyMinLength);

    /// <summary>Minuscules, sans accents, lettres et chiffres seulement.</summary>
    internal static string MatchKey(string s)
    {
        var sb = new StringBuilder(s.Length);
        foreach (var c in s.Normalize(NormalizationForm.FormD))
            if (char.IsLetterOrDigit(c)) sb.Append(char.ToLowerInvariant(c));
        return sb.ToString();
    }

    internal static int MaxDistance(int length) => length >= 9 ? 2 : 1;

    private static bool SameStart(string a, string b) =>
        a.Length > 0 && b.Length > 0 && (a[0] == b[0] || ("ckq".Contains(a[0]) && "ckq".Contains(b[0])));

    internal static int Levenshtein(string a, string b)
    {
        if (a.Length == 0 || b.Length == 0) return Math.Max(a.Length, b.Length);
        var previous = Enumerable.Range(0, b.Length + 1).ToArray();
        for (var i = 1; i <= a.Length; i++)
        {
            var current = new int[b.Length + 1];
            current[0] = i;
            for (var j = 1; j <= b.Length; j++)
                current[j] = Math.Min(Math.Min(previous[j] + 1, current[j - 1] + 1), previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1));
            previous = current;
        }
        return previous[b.Length];
    }

    /// <summary>Distance si <paramref name="candidate"/> peut s'écrire le mot, sinon null.</summary>
    private static int? FuzzyDistance(string candidate, FuzzyTerm term)
    {
        var key = term.Key;
        if (candidate.Length < 4 || Math.Abs(candidate.Length - key.Length) > 2 || !SameStart(candidate, key)) return null;
        if (candidate == key) return 0;
        if (candidate.StartsWith(key, StringComparison.Ordinal)) return null; // pluriel ou mot plus long : on n'y touche pas
        var d = Levenshtein(candidate, key);
        return d <= MaxDistance(key.Length) ? d : null;
    }

    internal string ApplyFuzzy(string text)
    {
        var candidates = FuzzyTerms().ToList();
        if (candidates.Count == 0) return text;
        var tokens = WordToken().Matches(text);
        // Deux mots ne se rejoignent que séparés par un espace ou un tiret (jamais par une ponctuation).
        bool Joinable(Match left, Match right)
        {
            var gap = text[(left.Index + left.Length)..right.Index];
            return gap.Length is 1 or 2 && gap.All(c => c is ' ' or '-');
        }

        var output = new StringBuilder();
        int cursor = 0, i = 0;
        while (i < tokens.Count)
        {
            (int End, string Term, int Distance)? best = null;
            foreach (var term in candidates)
            {
                var key = "";
                for (var width = 1; width <= Math.Min(term.Words + 1, 3) && i + width <= tokens.Count; width++)
                {
                    var last = i + width - 1;
                    if (width > 1 && !Joinable(tokens[last - 1], tokens[last])) break;
                    key += MatchKey(tokens[last].Value);
                    if (FuzzyDistance(key, term) is not { } d) continue;
                    if (best is null || d < best.Value.Distance || (d == best.Value.Distance && i + width > best.Value.End))
                        best = (i + width, term.Term, d);
                }
            }
            if (best is { } b)
            {
                output.Append(text, cursor, tokens[i].Index - cursor).Append(b.Term);
                cursor = tokens[b.End - 1].Index + tokens[b.End - 1].Length;
                i = b.End;
            }
            else i++;
        }
        return output.Append(text, cursor, text.Length - cursor).ToString();
    }

    [GeneratedRegex(@"[\p{L}\p{N}]+")]
    private static partial Regex WordToken();
}
