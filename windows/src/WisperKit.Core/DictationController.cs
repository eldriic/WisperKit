namespace WisperKit.Core;

/// <summary>Machine à états de la dictée : repos → écoute → transcription → repos.
/// Portage de DictationController.swift ; à utiliser depuis le thread de l'interface.</summary>
public sealed class DictationController
{
    public enum DictationState { Idle, Recording, Transcribing, Failed }

    public abstract record Event
    {
        public sealed record Started : Event;
        public sealed record Stopped : Event;
        public sealed record Delivered(DeliveryResult Result) : Event;
        public sealed record Cancelled : Event;
        public sealed record Failed(string Message) : Event;
        /// <summary>« Supprime ça » : la dictée précédente a été effacée.</summary>
        public sealed record Erased : Event;
    }

    public const int HistoryLimit = 5;

    private readonly IAudioRecorder _recorder;
    private readonly ITranscriber _transcriber;
    private readonly ITextOutput _output;
    private readonly List<string> _history = [];
    private CancellationTokenSource? _cts;
    private Task? _task;
    private CancellationTokenSource? _preview;
    /// <summary>Dernière insertion (caractères, instant), pour « supprime ça ».</summary>
    private (int Count, DateTime At)? _lastInsertion;

    public DictationController(IAudioRecorder recorder, ITranscriber transcriber, ITextOutput output)
    {
        _recorder = recorder;
        _transcriber = transcriber;
        _output = output;
    }

    public DictationState State { get; private set; } = DictationState.Idle;
    public string? ErrorMessage { get; private set; }
    /// <summary>Dernières dictées livrées, la plus récente d'abord. En mémoire seulement : jamais écrites sur disque.</summary>
    public IReadOnlyList<string> History => _history;
    public string? LastText => _history.Count > 0 ? _history[0] : null;
    /// <summary>Aperçu de la transcription pendant l'écoute (vide hors écoute).</summary>
    public string LiveText { get; private set; } = "";
    /// <summary>Profil de l'app au premier plan au début de la dictée.</summary>
    public AppProfile? ActiveProfile { get; private set; }

    // Réglages appliqués à chaque dictée.
    public string Language { get; set; } = "auto";
    /// <summary>Produit du texte anglais quelle que soit la langue parlée.</summary>
    public bool TranslateToEnglish { get; set; }
    public bool AutoInsert { get; set; } = true;
    public InsertionMethod InsertionMethod { get; set; } = InsertionMethod.Paste;
    public bool RestoreClipboard { get; set; } = true;
    /// <summary>Dictées plus courtes ignorées (appui accidentel).</summary>
    public double MinimumDuration { get; set; } = 0.3;
    /// <summary>Mots et remplacements personnels.</summary>
    public Vocabulary Vocabulary { get; set; } = new();
    /// <summary>« nouvelle ligne », « virgule », « supprime ça »…</summary>
    public bool VoiceCommands { get; set; } = true;
    /// <summary>Transcrit pendant l'écoute pour afficher un aperçu.</summary>
    public bool LivePreview { get; set; } = true;
    public TimeSpan PreviewInterval { get; set; } = TimeSpan.FromMilliseconds(1200);
    /// <summary>Fournit le profil de l'app au premier plan (null : réglages généraux).</summary>
    public Func<AppProfile?>? ProfileProvider { get; set; }
    /// <summary>Délai pendant lequel « supprime ça » peut encore effacer la dictée précédente.</summary>
    public TimeSpan UndoWindow { get; set; } = TimeSpan.FromSeconds(120);

    /// <summary>Notifié à chaque transition (sons, indicateur, icône…).</summary>
    public event Action<Event>? EventRaised;
    /// <summary>Notifié à chaque changement d'état (rafraîchissement de l'interface).</summary>
    public event Action? StateChanged;

    public bool IsRecording => State == DictationState.Recording;
    public float AudioLevel => State == DictationState.Recording ? _recorder.Level : 0;

    // Réglages effectifs : le profil de l'app l'emporte sur les réglages généraux.
    internal string EffectiveLanguage => ActiveProfile?.Language ?? Language;
    internal bool EffectiveTranslate => ActiveProfile?.Translate ?? TranslateToEnglish;
    internal InsertionMethod EffectiveMethod => ActiveProfile?.Insertion ?? InsertionMethod;

    /// <summary>Mode bascule : démarre, ou arrête et transcrit.</summary>
    public void Toggle()
    {
        if (State == DictationState.Recording) Stop(); else Start();
    }

    public void Start()
    {
        if (State is DictationState.Recording or DictationState.Transcribing) return;
        try
        {
            ActiveProfile = ProfileProvider?.Invoke();
            _recorder.Start();
            LiveText = "";
            SetState(DictationState.Recording);
            EventRaised?.Invoke(new Event.Started());
            if (LivePreview) StartPreview();
        }
        catch (Exception e)
        {
            Fail(e.Message);
        }
    }

    /// <summary>Arrête l'écoute et lance la transcription.</summary>
    public void Stop()
    {
        if (State != DictationState.Recording) return;
        StopPreview();
        var samples = _recorder.Stop();
        EventRaised?.Invoke(new Event.Stopped());

        if (samples.Length / (double)AudioFormat.SampleRate < MinimumDuration)
        {
            SetState(DictationState.Idle);
            EventRaised?.Invoke(new Event.Cancelled());
            return;
        }
        var seconds = samples.Length / (double)AudioFormat.SampleRate;
        var speech = SpeechTrimmer.Trim(samples);
        if (speech is null)
        {
            DiagnosticLog.Write($"aucune voix détectée ({seconds:0.0} s) : rien à transcrire");
            SetState(DictationState.Idle);
            EventRaised?.Invoke(new Event.Cancelled());
            return;
        }
        if (speech.Length < samples.Length)
            DiagnosticLog.Write($"silences retirés : {seconds:0.0} s → {speech.Length / (double)AudioFormat.SampleRate:0.0} s");
        SetState(DictationState.Transcribing);
        _cts = new CancellationTokenSource();
        _task = RunAsync(speech, EffectiveLanguage, EffectiveTranslate, Vocabulary.Prompt, _cts.Token);
    }

    private async Task RunAsync(float[] samples, string language, bool translate, string? prompt, CancellationToken token)
    {
        // Toujours asynchrone : Stop() rend la main en état « transcription » (comme la version macOS).
        await Task.Yield();
        try
        {
            var raw = await _transcriber.TranscribeAsync(samples, language, translate, prompt, token);
            if (token.IsCancellationRequested) return;
            Finish(raw);
        }
        catch (OperationCanceledException)
        {
            // Annulé (Échap) : déjà revenu au repos.
        }
        catch (Exception e)
        {
            if (!token.IsCancellationRequested) Fail(e.Message);
        }
    }

    /// <summary>Abandonne l'écoute ou la transcription sans rien insérer.</summary>
    public void Cancel()
    {
        switch (State)
        {
            case DictationState.Recording:
                StopPreview();
                _recorder.Stop();
                break;
            case DictationState.Transcribing:
                _cts?.Cancel();
                break;
            default:
                return;
        }
        _task = null;
        SetState(DictationState.Idle);
        EventRaised?.Invoke(new Event.Cancelled());
    }

    public void DismissError()
    {
        if (State == DictationState.Failed) SetState(DictationState.Idle);
    }

    /// <summary>Attend la fin de la transcription en cours (tests).</summary>
    public Task WaitForCompletionAsync() => _task ?? Task.CompletedTask;

    /// <summary>Réinsère une dictée de l'historique au curseur.</summary>
    public DeliveryResult Reinsert(string text)
    {
        var result = _output.Deliver(text, true, InsertionMethod, RestoreClipboard, null);
        Remember(text, result);
        StateChanged?.Invoke();
        return result;
    }

    public void ClearHistory()
    {
        _history.Clear();
        _lastInsertion = null;
        StateChanged?.Invoke();
    }

    /// <summary>Texte final : nettoyage, commandes vocales, vocabulaire.</summary>
    internal (string Text, bool Undo) Process(string raw)
    {
        var cleaned = TextCleaner.Clean(raw);
        if (Vocabulary.IsPromptEcho(cleaned)) return ("", false);
        var text = cleaned;
        var undo = false;
        if (VoiceCommands)
        {
            var result = Core.VoiceCommands.Apply(text);
            text = result.Text;
            undo = result.UndoPrevious;
        }
        return (Vocabulary.Apply(text), undo);
    }

    private void Finish(string raw)
    {
        if (State != DictationState.Transcribing) return;
        var (text, undo) = Process(raw);
        _task = null;
        if (undo)
        {
            SetState(DictationState.Idle);
            EraseLastInsertion();
            return;
        }
        if (text.Length == 0)
        {
            SetState(DictationState.Idle);
            EventRaised?.Invoke(new Event.Cancelled());
            return;
        }
        var result = _output.Deliver(text, AutoInsert, EffectiveMethod, RestoreClipboard, ActiveProfile?.Submit);
        Remember(text, result);
        SetState(DictationState.Idle);
        EventRaised?.Invoke(new Event.Delivered(result));
    }

    private void Remember(string text, DeliveryResult result)
    {
        _history.Remove(text);
        _history.Insert(0, text);
        if (_history.Count > HistoryLimit) _history.RemoveRange(HistoryLimit, _history.Count - HistoryLimit);
        _lastInsertion = result is DeliveryResult.Pasted or DeliveryResult.Typed
            ? (text.Replace("\r\n", "\n").Length, DateTime.UtcNow) : null;
    }

    /// <summary>« Supprime ça » : efface la dernière insertion si elle est récente.</summary>
    private void EraseLastInsertion()
    {
        if (_lastInsertion is not { } last || DateTime.UtcNow - last.At > UndoWindow)
        {
            DiagnosticLog.Write("« supprime ça » : rien de récent à effacer");
            EventRaised?.Invoke(new Event.Cancelled());
            return;
        }
        _output.Erase(last.Count);
        _lastInsertion = null;
        if (_history.Count > 0) _history.RemoveAt(0);
        DiagnosticLog.Write($"« supprime ça » : {last.Count} car. effacés");
        EventRaised?.Invoke(new Event.Erased());
    }

    // ---- Aperçu en direct ----

    /// <summary>Transcrit périodiquement les 20 dernières secondes ; un seul aperçu à la fois.</summary>
    private async void StartPreview()
    {
        _preview?.Cancel();
        var cts = new CancellationTokenSource();
        _preview = cts;
        try
        {
            while (!cts.IsCancellationRequested)
            {
                await Task.Delay(PreviewInterval, cts.Token);
                if (State != DictationState.Recording) return;
                var samples = _recorder.RecentSamples(20);
                if (samples.Length < AudioFormat.SampleRate || SpeechTrimmer.Trim(samples) is not { } speech) continue;
                string raw;
                try
                {
                    raw = await _transcriber.TranscribeAsync(speech, EffectiveLanguage, EffectiveTranslate, Vocabulary.Prompt, cts.Token);
                }
                catch (Exception e) when (e is not OperationCanceledException)
                {
                    continue;
                }
                if (cts.IsCancellationRequested || State != DictationState.Recording) return;
                LiveText = Process(raw).Text;
            }
        }
        catch (OperationCanceledException)
        {
            // Écoute terminée.
        }
    }

    private void StopPreview()
    {
        _preview?.Cancel();
        _preview = null;
        LiveText = "";
    }

    private void Fail(string message)
    {
        StopPreview();
        ErrorMessage = message;
        _task = null;
        SetState(DictationState.Failed);
        EventRaised?.Invoke(new Event.Failed(message));
    }

    private void SetState(DictationState state)
    {
        State = state;
        StateChanged?.Invoke();
    }
}

/// <summary>Réglages propres à une app (nom de processus) ; null = réglage général. Même rôle que AppProfile (macOS).</summary>
public sealed record AppProfile(string Id, string Name)
{
    public string? Language { get; init; }
    public bool? Translate { get; init; }
    public InsertionMethod? Insertion { get; init; }
    /// <summary>Touche après l'insertion (null : aucune ; pas de réglage général, trop risqué partout).</summary>
    public SubmitKey? Submit { get; init; }
}
