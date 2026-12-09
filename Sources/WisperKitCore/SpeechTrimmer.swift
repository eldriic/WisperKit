import Foundation

/// Détection d'activité vocale par énergie : retire le silence au début et à la fin de l'enregistrement
/// (transcription plus rapide, moins d'hallucinations) et repère un enregistrement sans voix.
/// Seuils relatifs au bruit de fond de l'enregistrement : un micro Windows brut, 15 à 25 dB plus faible
/// que sous macOS, est traité comme un autre. Mêmes constantes que la version Windows (SpeechTrimmer.cs).
public enum SpeechTrimmer {
    public enum Result: Equatable, Sendable {
        /// Aucune voix : ne pas transcrire.
        case silent
        /// Échantillons à transcrire (éventuellement inchangés).
        case speech([Float])
    }

    /// Trames de 30 ms à 16 kHz.
    static let frame = 480
    /// Sous ce niveau de crête (dBFS), rien n'a été dit, même sur un micro très faible.
    static let silenceDb: Float = -60
    /// Écart crête / bruit de fond en dessous duquel voix et fond ne se distinguent pas : on ne coupe rien.
    static let minContrastDb: Float = 10
    /// Marge gardée autour de la voix (attaque des consonnes, fin de syllabe).
    static let padding = 16_000 * 3 / 10

    public static func trim(_ samples: [Float]) -> Result {
        let levels = frameLevels(samples)
        guard let peak = levels.max() else { return .silent }
        if peak < silenceDb { return .silent }
        let floor = percentile(levels, 0.15)
        guard peak - floor >= minContrastDb else { return .speech(samples) }

        // Seuil au quart de la dynamique au-dessus du fond.
        let threshold = floor + (peak - floor) * 0.25
        guard let first = levels.firstIndex(where: { $0 > threshold }),
              let last = levels.lastIndex(where: { $0 > threshold }) else { return .speech(samples) }
        let start = max(0, first * frame - padding)
        let end = min(samples.count, (last + 1) * frame + padding)
        guard end - start < samples.count else { return .speech(samples) }
        return .speech(Array(samples[start..<end]))
    }

    /// Niveau RMS de chaque trame complète ou partielle, en dBFS.
    static func frameLevels(_ samples: [Float]) -> [Float] {
        stride(from: 0, to: samples.count, by: frame).map { start in
            let end = min(start + frame, samples.count)
            var sum: Float = 0
            for i in start..<end { sum += samples[i] * samples[i] }
            let rms = (sum / Float(end - start)).squareRoot()
            return 20 * log10(max(rms, 1e-7))
        }
    }

    static func percentile(_ values: [Float], _ p: Double) -> Float {
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p))]
    }
}
