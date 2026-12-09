import AVFoundation
import CoreAudio

/// Source audio abstraite (permet de tester le contrôleur sans micro).
@MainActor
public protocol AudioRecording: AnyObject {
    func start() throws
    /// Arrête l'enregistrement et renvoie les échantillons 16 kHz mono.
    func stop() -> [Float]
    /// Niveau sonore récent, normalisé 0…1 (pour l'indicateur à l'écran).
    var level: Float { get }
    /// Copie des dernières secondes enregistrées, sans arrêter l'écoute (aperçu en direct).
    func recentSamples(seconds: Double) -> [Float]
}

public extension AudioRecording {
    var level: Float { 0 }
    func recentSamples(seconds: Double) -> [Float] { [] }
}

public enum AudioRecorderError: LocalizedError {
    case noInputDevice
    case converterUnavailable

    public var errorDescription: String? {
        switch self {
        case .noInputDevice: "No microphone available."
        case .converterUnavailable: "Unsupported microphone audio format."
        }
    }
}

/// Enregistre le micro par défaut via AVAudioEngine, converti à la volée en
/// Float32 16 kHz mono (format attendu par Whisper), entièrement en mémoire.
@MainActor
public final class AudioRecorder: AudioRecording {
    public static let sampleRate: Double = 16_000

    private var engine: AVAudioEngine?
    private let buffer = SampleBuffer()
    /// UID CoreAudio du micro choisi ; nil, ou micro débranché : micro par défaut du système.
    public var deviceUID: String?

    public init() {}

    public func start() throws {
        buffer.reset()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if let uid = deviceUID {
            if let id = AudioDevices.deviceID(forUID: uid), let unit = input.audioUnit {
                var device = id
                let status = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
                                                  0, &device, UInt32(MemoryLayout<AudioDeviceID>.size))
                if status != noErr { DiagnosticLog.write("micro choisi inutilisable (\(status)) : micro par défaut") }
            } else {
                DiagnosticLog.write("micro choisi introuvable : micro par défaut")
            }
        }
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.channelCount > 0, inputFormat.sampleRate > 0 else {
            throw AudioRecorderError.noInputDevice
        }
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.sampleRate,
                                         channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inputFormat, to: target) else {
            throw AudioRecorderError.converterUnavailable
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: inputFormat,
                         block: Self.makeTap(converter: ConverterBox(converter), target: target, sink: buffer))
        engine.prepare()
        try engine.start()
        self.engine = engine
    }

    /// Construit hors du MainActor : le bloc est appelé sur le thread audio temps réel,
    /// une closure isolée au MainActor y déclencherait un piège d'isolation (SIGTRAP).
    /// Le convertisseur suit le format réel des tampons : après un changement de micro, le format
    /// annoncé par le nœud peut rester celui de l'ancien micro (écouteurs 24 kHz, micro intégré 48 kHz).
    private nonisolated static func makeTap(converter box: ConverterBox, target: AVAudioFormat,
                                            sink: SampleBuffer) -> AVAudioNodeTapBlock {
        return { pcm, _ in
            guard let converter = box.converter(for: pcm.format, to: target) else { return }
            let ratio = target.sampleRate / pcm.format.sampleRate
            let capacity = AVAudioFrameCount(Double(pcm.frameLength) * ratio) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
            var consumed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if consumed { status.pointee = .noDataNow; return nil }
                consumed = true
                status.pointee = .haveData
                return pcm
            }
            guard error == nil, let data = out.floatChannelData else { return }
            sink.append(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength)))
        }
    }

    public var level: Float { buffer.level }

    public func recentSamples(seconds: Double) -> [Float] {
        buffer.recent(Int(seconds * Self.sampleRate))
    }

    public func stop() -> [Float] {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        return buffer.drain()
    }
}

/// Convertisseur utilisé seulement sur le thread audio, recréé si le format des tampons change.
final class ConverterBox: @unchecked Sendable {
    private var current: AVAudioConverter

    init(_ converter: AVAudioConverter) { current = converter }

    func converter(for format: AVAudioFormat, to target: AVAudioFormat) -> AVAudioConverter? {
        if current.inputFormat != format {
            guard let fresh = AVAudioConverter(from: format, to: target) else { return nil }
            current = fresh
        }
        return current
    }
}

/// Tampon partagé avec le thread audio temps réel.
final class SampleBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var lastLevel: Float = 0

    var level: Float {
        lock.lock(); defer { lock.unlock() }
        return lastLevel
    }

    func append(_ chunk: UnsafeBufferPointer<Float>) {
        let level = Self.normalizedLevel(chunk)
        lock.lock(); samples.append(contentsOf: chunk); lastLevel = level; lock.unlock()
    }

    func recent(_ count: Int) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        return Array(samples.suffix(count))
    }

    func reset() {
        lock.lock(); samples.removeAll(keepingCapacity: true); lastLevel = 0; lock.unlock()
    }

    /// RMS du bloc en dB, ramené à 0…1 entre -50 dB (silence) et -10 dB (voix forte).
    static func normalizedLevel(_ chunk: UnsafeBufferPointer<Float>) -> Float {
        guard !chunk.isEmpty else { return 0 }
        var sum: Float = 0
        for s in chunk { sum += s * s }
        let rms = (sum / Float(chunk.count)).squareRoot()
        let db = 20 * log10(max(rms, 1e-7))
        return min(max((db + 50) / 40, 0), 1)
    }

    func drain() -> [Float] {
        lock.lock(); defer { lock.unlock() }
        let out = samples
        samples.removeAll()
        return out
    }
}

/// Micros disponibles (CoreAudio).
public enum AudioDevices {
    public struct Device: Identifiable, Hashable, Sendable {
        /// UID stable d'un branchement à l'autre (contrairement à l'AudioDeviceID).
        public var id: String
        public var name: String
    }

    /// Périphériques ayant au moins un canal d'entrée, par nom.
    public static func inputs() -> [Device] {
        allDeviceIDs().compactMap { id in
            guard inputChannels(id) > 0, let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            return Device(id: uid, name: name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func deviceID(forUID uid: String) -> AudioDeviceID? {
        allDeviceIDs().first { string($0, kAudioDevicePropertyDeviceUID) == uid && inputChannels($0) > 0 }
    }

    private static func allDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr
        else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &ids) == noErr
        else { return [] }
        return ids
    }

    private static func inputChannels(_ id: AudioDeviceID) -> Int {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreamConfiguration,
                                                 mScope: kAudioDevicePropertyScopeInput,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private static func string(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
              let value else { return nil }
        return value.takeRetainedValue() as String
    }
}
