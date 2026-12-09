namespace WisperKit.Core;

/// <summary>Détection d'activité vocale par énergie : retire le silence au début et à la fin de l'enregistrement
/// et repère un enregistrement sans voix. Seuils relatifs au bruit de fond (le micro brut de Windows est 15 à
/// 25 dB plus faible que sous macOS). Mêmes constantes que SpeechTrimmer.swift.</summary>
public static class SpeechTrimmer
{
    /// <summary>Trames de 30 ms à 16 kHz.</summary>
    public const int Frame = 480;
    /// <summary>Sous ce niveau de crête (dBFS), rien n'a été dit, même sur un micro très faible.</summary>
    public const double SilenceDb = -60;
    /// <summary>Écart crête / bruit de fond en dessous duquel voix et fond ne se distinguent pas : on ne coupe rien.</summary>
    public const double MinContrastDb = 10;
    /// <summary>Marge gardée autour de la voix (attaque des consonnes, fin de syllabe).</summary>
    public const int Padding = AudioFormat.SampleRate * 3 / 10;

    /// <summary>null : aucune voix, ne pas transcrire. Sinon les échantillons à transcrire (éventuellement inchangés).</summary>
    public static float[]? Trim(float[] samples)
    {
        var levels = FrameLevels(samples);
        if (levels.Length == 0) return null;
        var peak = levels.Max();
        if (peak < SilenceDb) return null;
        var floor = Percentile(levels, 0.15);
        if (peak - floor < MinContrastDb) return samples;

        // Seuil au quart de la dynamique au-dessus du fond.
        var threshold = floor + (peak - floor) * 0.25;
        var first = Array.FindIndex(levels, l => l > threshold);
        var last = Array.FindLastIndex(levels, l => l > threshold);
        if (first < 0) return samples;
        var start = Math.Max(0, first * Frame - Padding);
        var end = Math.Min(samples.Length, (last + 1) * Frame + Padding);
        return end - start < samples.Length ? samples[start..end] : samples;
    }

    /// <summary>Niveau RMS de chaque trame en dBFS (calcul en float, comme la version macOS).</summary>
    internal static double[] FrameLevels(float[] samples)
    {
        var count = (samples.Length + Frame - 1) / Frame;
        var levels = new double[count];
        for (var f = 0; f < count; f++)
        {
            var start = f * Frame;
            var end = Math.Min(start + Frame, samples.Length);
            float sum = 0;
            for (var i = start; i < end; i++) sum += samples[i] * samples[i];
            var rms = MathF.Sqrt(sum / (end - start));
            levels[f] = 20 * Math.Log10(Math.Max(rms, 1e-7));
        }
        return levels;
    }

    internal static double Percentile(double[] values, double p)
    {
        var sorted = values.Order().ToArray();
        return sorted[Math.Min(sorted.Length - 1, (int)((sorted.Length - 1) * p))];
    }
}
