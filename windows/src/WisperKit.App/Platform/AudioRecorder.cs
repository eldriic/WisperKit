using NAudio.Wave;
using WisperKit.Core;

namespace WisperKit.App.Platform;

/// <summary>Micro choisi (ou par défaut) via NAudio, 16 kHz mono, entièrement en mémoire.
/// WaveIn (NAudio 3) livre les tampons sur son propre thread : l'arrêt peut ainsi attendre le tampon
/// en cours (la fin de la dernière syllabe) sans dépendre de la boucle de messages de l'interface.</summary>
internal sealed class AudioRecorder : IAudioRecorder
{
    private const int BufferMilliseconds = 50;
    private readonly object _lock = new();
    private readonly List<float> _samples = [];
    private WaveIn? _wave;
    private readonly LevelMeter _meter = new();
    private float _level;
    private ManualResetEventSlim? _tail;

    public float Level { get { lock (_lock) return _level; } }

    /// <summary>Nom du micro choisi ; null, ou micro débranché : micro par défaut de Windows.
    /// Le nom (et non le numéro, qui change au branchement d'un périphérique) identifie le micro.</summary>
    public string? DeviceName { get; set; }

    /// <summary>Noms des micros branchés (WaveIn tronque les noms à 31 caractères).</summary>
    public static IReadOnlyList<string> InputNames() =>
        Enumerable.Range(0, WaveIn.DeviceCount).Select(i => WaveIn.GetCapabilities(i).ProductName).Distinct().ToList();

    public void Start()
    {
        if (WaveIn.DeviceCount == 0) throw new InvalidOperationException("No microphone available.");
        lock (_lock) { _samples.Clear(); _level = 0; _tail = null; _meter.BeginSession(); }
        var wave = new WaveIn
        {
            WaveFormat = new WaveFormat(AudioFormat.SampleRate, 16, 1),
            BufferMilliseconds = BufferMilliseconds,
        };
        if (DeviceName is { } name)
        {
            var index = Enumerable.Range(0, WaveIn.DeviceCount).FirstOrDefault(i => WaveIn.GetCapabilities(i).ProductName == name, -1);
            if (index >= 0) wave.DeviceNumber = index;
            else DiagnosticLog.Write("micro choisi introuvable : micro par défaut");
        }
        wave.DataAvailable += OnData;
        try
        {
            wave.StartRecording();
        }
        catch
        {
            // Micro occupé ou refusé : ne pas garder le périphérique ouvert.
            wave.DataAvailable -= OnData;
            wave.Dispose();
            throw;
        }
        _wave = wave;
    }

    public float[] RecentSamples(double seconds)
    {
        lock (_lock)
        {
            var count = Math.Min(_samples.Count, (int)(seconds * AudioFormat.SampleRate));
            return _samples.GetRange(_samples.Count - count, count).ToArray();
        }
    }

    public float[] Stop()
    {
        var wave = _wave;
        _wave = null;
        if (wave is not null)
        {
            // Le tampon en cours contient l'instant du relâchement : on attend qu'il soit livré
            // (au plus un tampon, avec une marge) avant d'arrêter, sinon la fin de phrase est perdue.
            using var tail = new ManualResetEventSlim();
            lock (_lock) _tail = tail;
            tail.Wait(BufferMilliseconds * 3);
            lock (_lock) _tail = null;
            wave.DataAvailable -= OnData;
            try { wave.StopRecording(); } catch (Exception e) { DiagnosticLog.Write($"arrêt du micro : {e.Message}"); }
            wave.Dispose();
        }
        lock (_lock)
        {
            if (_samples.Count > 0)
                DiagnosticLog.Write($"niveau micro : crête {_meter.SessionPeakDb:0} dBFS, bruit de fond {_meter.FloorDb:0} dBFS");
            var result = _samples.ToArray();
            _samples.Clear();
            _level = 0;
            return result;
        }
    }

    private void OnData(object? sender, WaveInEventArgs e)
    {
        var count = e.BytesRecorded / 2;
        var chunk = new float[count];
        for (var i = 0; i < count; i++)
            chunk[i] = BitConverter.ToInt16(e.Buffer, i * 2) / 32768f;
        lock (_lock)
        {
            _samples.AddRange(chunk);
            _level = _meter.Next(chunk);
            _tail?.Set();
        }
    }
}
