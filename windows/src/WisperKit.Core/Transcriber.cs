using SherpaOnnx;
using Whisper.net;
using Whisper.net.LibraryLoader;

namespace WisperKit.Core;

/// <summary>Enveloppe Whisper.net (whisper.cpp) ou sherpa-onnx (Parakeet, Cohere, Canary) : le modèle est chargé une fois
/// puis gardé en mémoire.</summary>
public sealed class Transcriber : ITranscriber, IDisposable
{
    private readonly SemaphoreSlim _gate = new(1, 1);
    private GpuGuard? _guard;
    private WhisperFactory? _factory;
    private OfflineRecognizer? _sherpa;

    /// <param name="useGpu">Faux : processeur seulement (Vulkan ignoré). Fixé au premier chargement
    /// pour tout le processus : un changement demande de relancer l'app.</param>
    /// <param name="guard">Témoin de plantage GPU (voir <see cref="GpuGuard"/>).</param>
    public Transcriber(bool useGpu = true, GpuGuard? guard = null)
    {
        UsesGpu = useGpu;
        _guard = useGpu ? guard : null;
        if (!useGpu) RuntimeOptions.RuntimeLibraryOrder = [RuntimeLibrary.Cpu, RuntimeLibrary.CpuNoAvx];
    }

    public bool UsesGpu { get; }

    /// <summary>Bibliothèque native réellement chargée (Vulkan, Cpu…), connue après le premier chargement.</summary>
    public string? Runtime => RuntimeOptions.LoadedLibrary?.ToString();

    public WhisperModel? LoadedModel { get; private set; }

    /// <summary>Télécharge (si besoin) puis charge le modèle.</summary>
    public async Task LoadAsync(WhisperModel model, ModelStore store, IProgress<double>? progress = null,
                                CancellationToken cancellationToken = default)
    {
        await _gate.WaitAsync(cancellationToken);
        try
        {
            if (LoadedModel == model && (_factory is not null || _sherpa is not null)) return;
            Release();
            var path = await store.EnsureAsync(model, progress, cancellationToken);
            if (model.Engine != ModelEngine.Whisper)
            {
                // Processeur seulement (ONNX Runtime) : rapide en int8/int4, sans dépendre du pilote graphique.
                _sherpa = await Task.Run(() => new OfflineRecognizer(SherpaConfig(model, path)), cancellationToken);
                LoadedModel = model;
                return;
            }
            _factory = await Task.Run(() =>
            {
                using var _ = _guard?.Enter();
                return WhisperFactory.FromPath(path);
            }, cancellationToken);
            // Repli de Whisper.net sur le processeur (pas de pilote Vulkan) : un plantage ne viendrait pas du GPU.
            if (RuntimeOptions.LoadedLibrary is { } loaded && loaded != RuntimeLibrary.Vulkan) _guard = null;
            LoadedModel = model;
        }
        finally
        {
            _gate.Release();
        }
    }

    public async Task<string> TranscribeAsync(float[] samples, string language, bool translate, string? prompt,
                                              CancellationToken cancellationToken)
    {
        await _gate.WaitAsync(cancellationToken);
        try
        {
            var plan = DecodingPlan.Make(language, translate, LoadedModel?.Id.Contains("turbo") ?? false,
                                         LoadedModel?.CanTranslate ?? true);
            if (_sherpa is { } recognizer)
            {
                var model = LoadedModel!;
                return await Task.Run(() =>
                {
                    using var stream = recognizer.CreateStream();
                    // Parakeet détecte la langue lui-même et ne traduit pas : langue et traduction sont ignorées.
                    // Cohere et Canary ne la détectent pas : on impose celle du réglage, ou à défaut celle du système.
                    if (model.ExplicitLanguages is { } supported)
                    {
                        var source = ExplicitLanguage.Resolve(plan.Language, supported, ExplicitLanguage.System);
                        if (model.Engine == ModelEngine.Cohere)
                        {
                            stream.SetOption("language", source);
                        }
                        else
                        {
                            stream.SetOption("src_lang", source);
                            stream.SetOption("tgt_lang", plan.TranslateTask ? "en" : source);
                        }
                    }
                    stream.AcceptWaveform(AudioFormat.SampleRate, samples);
                    recognizer.Decode(stream);
                    return stream.Result.Text;
                }, cancellationToken);
            }
            var factory = _factory ?? throw new InvalidOperationException("The model is not loaded yet.");
            var builder = factory.CreateBuilder();
            builder = plan.Language is null ? builder.WithLanguageDetection() : builder.WithLanguage(plan.Language);
            if (plan.TranslateTask) builder = builder.WithTranslate();
            if (prompt is not null) builder = builder.WithPrompt(prompt);
            using var guarded = _guard?.Enter();
            await using var processor = builder.Build();
            var parts = new List<string>();
            await foreach (var segment in processor.ProcessAsync(samples, cancellationToken))
                parts.Add(segment.Text);
            return string.Join(" ", parts);
        }
        finally
        {
            _gate.Release();
        }
    }

    private void Release()
    {
        _factory?.Dispose();
        _factory = null;
        _sherpa?.Dispose();
        _sherpa = null;
        LoadedModel = null;
    }

    internal static OfflineRecognizerConfig SherpaConfig(WhisperModel model, string folder)
    {
        var config = new OfflineRecognizerConfig();
        switch (model.Engine)
        {
            case ModelEngine.Parakeet:
                config.ModelConfig.Transducer.Encoder = Path.Combine(folder, "encoder.int8.onnx");
                config.ModelConfig.Transducer.Decoder = Path.Combine(folder, "decoder.int8.onnx");
                config.ModelConfig.Transducer.Joiner = Path.Combine(folder, "joiner.int8.onnx");
                config.ModelConfig.ModelType = "nemo_transducer";
                break;
            case ModelEngine.Cohere:
                config.ModelConfig.CohereTranscribe.Encoder = Path.Combine(folder, "encoder.onnx");
                config.ModelConfig.CohereTranscribe.Decoder = Path.Combine(folder, "decoder.onnx");
                // Langue par défaut, remplacée à chaque dictée (option « language » du flux).
                // UseItn : mode « clean », sans hésitations ni répétitions, comme sur macOS.
                config.ModelConfig.CohereTranscribe.Language = "en";
                config.ModelConfig.CohereTranscribe.UseItn = 1;
                break;
            case ModelEngine.Canary:
                config.ModelConfig.Canary.Encoder = Path.Combine(folder, "encoder.int8.onnx");
                config.ModelConfig.Canary.Decoder = Path.Combine(folder, "decoder.int8.onnx");
                break;
            default:
                throw new ArgumentException($"{model.Id} is not a sherpa-onnx model.", nameof(model));
        }
        config.ModelConfig.Tokens = Path.Combine(folder, "tokens.txt");
        config.ModelConfig.NumThreads = Math.Clamp(Environment.ProcessorCount / 2, 1, 8);
        config.ModelConfig.Provider = "cpu";
        config.DecodingMethod = "greedy_search";
        return config;
    }

    public void Dispose()
    {
        Release();
        _gate.Dispose();
    }
}
