using System.Windows;
using System.Windows.Threading;
using WisperKit.App.Platform;
using WisperKit.App.UI;
using WisperKit.Core;
using static WisperKit.Core.Localizer;

namespace WisperKit.App;

internal enum ModelStatus { Missing, Downloading, Loading, Ready, Failed }

/// <summary>État global de l'app : réglages, modèle, dictée, raccourci (équivalent d'AppModel.swift).</summary>
internal sealed class AppController : IDisposable
{
    private readonly Dispatcher _ui = Dispatcher.CurrentDispatcher;
    private readonly Transcriber _transcriber;
    private readonly AudioRecorder _recorder = new();
    private readonly GlobalHotkey _hotkey;
    private readonly RecordingHud _hud;
    private bool _askedAboutMic;
    private readonly UpdateChecker _updates = new();
    private DispatcherTimer? _updateTimer;

    public AppSettings Settings { get; }
    public DictationController Dictation { get; }
    public ModelStore Store { get; } = ModelStore.Default;
    public bool IsFirstLaunch { get; }
    /// <summary>Nombre de dictées livrées et résultat de la dernière (étape d'essai de l'accueil).</summary>
    public int Deliveries { get; private set; }
    public DeliveryResult? LastDelivery { get; private set; }
    /// <summary>Le GPU a planté lors du lancement précédent : le processeur a pris le relais.</summary>
    public bool GpuCrashed { get; }

    public ModelStatus ModelStatus { get; private set; } = ModelStatus.Missing;
    public double ModelProgress { get; private set; }
    public string? ModelError { get; private set; }
    /// <summary>Téléchargements lancés depuis la page Modèle (hors modèle actif).</summary>
    public Dictionary<string, double> Downloads { get; } = [];

    /// <summary>Tout changement visible (rafraîchit icône, menu et réglages).</summary>
    public event Action? Changed;

    public AppController(bool renderOnly = false)
    {
        Settings = AppSettings.Load();
        IsFirstLaunch = !Settings.Onboarded;
        SetLanguage(Settings.InterfaceLanguage);
        Sounds.Enabled = Settings.Sounds;

        if (!renderOnly && GpuGuard.Default.ConsumeCrash() && Settings.UseGpu)
        {
            GpuCrashed = true;
            Settings.UseGpu = false;
            Save();
            DiagnosticLog.Write("plantage pendant l'usage du GPU au lancement précédent : passage au processeur");
        }
        _transcriber = new Transcriber(Settings.UseGpu, GpuGuard.Default);

        Dictation = new DictationController(_recorder, _transcriber, new TextInserter());
        ApplySettings();
        Dictation.ProfileProvider = () =>
        {
            var name = TextInserter.ForegroundProcessName();
            return Settings.Profiles.FirstOrDefault(p => string.Equals(p.Id, name, StringComparison.OrdinalIgnoreCase));
        };
        Dictation.StateChanged += () => Changed?.Invoke();
        Dictation.EventRaised += Handle;
        _hud = new RecordingHud(Dictation);

        _hotkey = renderOnly ? null! : new GlobalHotkey();
        if (!renderOnly)
        {
            _hotkey.Shortcut = Shortcut.Parse(Settings.Shortcut) ?? Shortcut.Default;
            _hotkey.EscapeActive = () => Settings.EscapeCancels && Dictation.IsRecording;
            _hotkey.Pressed += () => _ui.BeginInvoke(OnShortcutDown);
            _hotkey.Released += () => _ui.BeginInvoke(OnShortcutUp);
            _hotkey.EscapePressed += () => _ui.BeginInvoke(Dictation.Cancel);
            // `Onboarded` n'est posé qu'à la fin de l'accueil (FinishOnboarding) : quitter en cours de route le rouvre.
            // Premier lancement sans modèle : le téléchargement attend le choix fait à l'accueil.
            // Après app.Run() : les suites des await reviennent ainsi sur le thread de l'interface
            // (avant Run il n'y a pas encore de SynchronizationContext).
            if (!(IsFirstLaunch && !Store.IsInstalled(ActiveModel)))
                _ui.BeginInvoke(() => _ = LoadActiveModelAsync());
            // Première vérification une minute après le lancement, puis contrôle toutes les heures
            // (une requête au plus par 24 h).
            _updateTimer = new DispatcherTimer(TimeSpan.FromHours(1), DispatcherPriority.Background,
                                               (_, _) => _ = CheckForUpdatesAsync(manual: false), _ui);
            _ui.BeginInvoke(async () =>
            {
                await Task.Delay(TimeSpan.FromMinutes(1));
                _ = CheckForUpdatesAsync(manual: false);
                _updateTimer.Start();
            });
        }
        DiagnosticLog.Write($"démarrage {Environment.ProcessPath} micro={(MicrophonePrivacy.HasDevice ? "ok" : "absent")} bloqué={MicrophonePrivacy.IsBlocked}");
    }

    public WhisperModel ActiveModel => WhisperModel.Named(Settings.ModelId);
    public bool CanDictate => ModelStatus == ModelStatus.Ready;

    // ---- Réglages ----

    public void Update(Action<AppSettings> change)
    {
        change(Settings);
        ApplySettings();
        Save();
        Changed?.Invoke();
    }

    private void ApplySettings()
    {
        Dictation.Language = Settings.DictationLanguage;
        Dictation.TranslateToEnglish = Settings.TranslateToEnglish;
        Dictation.AutoInsert = Settings.AutoInsert;
        Dictation.InsertionMethod = Settings.NeverUseClipboard ? InsertionMethod.Type : InsertionMethod.Paste;
        Dictation.RestoreClipboard = Settings.RestoreClipboard;
        Dictation.Vocabulary = new Vocabulary(Settings.Vocabulary);
        Dictation.VoiceCommands = Settings.VoiceCommands;
        Dictation.LivePreview = Settings.LivePreview;
        _recorder.DeviceName = Settings.Microphone;
        Sounds.Enabled = Settings.Sounds;
        if (Language != Settings.InterfaceLanguage) SetLanguage(Settings.InterfaceLanguage);
    }

    private void Save()
    {
        try { Settings.Save(); } catch (Exception e) { DiagnosticLog.Write($"enregistrement des réglages impossible : {e.Message}"); }
    }

    // ---- Profils par app ----

    /// <summary>Apps ouvertes avec une fenêtre (nom de processus), hors WisperKit et apps déjà réglées.</summary>
    public IReadOnlyList<AppProfile> ProfileCandidates()
    {
        var taken = Settings.Profiles.Select(p => p.Id).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var self = System.Diagnostics.Process.GetCurrentProcess().ProcessName;
        var list = new List<AppProfile>();
        foreach (var process in System.Diagnostics.Process.GetProcesses())
        {
            try
            {
                if (process.MainWindowHandle == IntPtr.Zero || process.ProcessName == self || taken.Contains(process.ProcessName)) continue;
                var title = process.MainModule?.FileVersionInfo.FileDescription;
                list.Add(new AppProfile(process.ProcessName, string.IsNullOrWhiteSpace(title) ? process.ProcessName : title));
                taken.Add(process.ProcessName);
            }
            catch { /* processus protégé ou terminé entre-temps */ }
            finally { process.Dispose(); }
        }
        return list.OrderBy(p => p.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
    }

    public void UpdateProfile(AppProfile profile) => Update(s =>
    {
        var i = s.Profiles.FindIndex(p => p.Id == profile.Id);
        if (i >= 0) s.Profiles[i] = profile; else s.Profiles.Add(profile);
    });

    public void RemoveProfile(string id) => Update(s => s.Profiles.RemoveAll(p => p.Id == id));

    /// <summary>Réinsère une dictée de l'historique dans l'app au premier plan (après fermeture du menu).</summary>
    public async void Reinsert(string text)
    {
        await Task.Delay(150);
        Dictation.Reinsert(text);
    }

    /// <summary>Saisie du vocabulaire : enregistré à chaque frappe, sans reconstruire la fenêtre (le champ garde le focus).</summary>
    public void SetVocabulary(string text)
    {
        Settings.Vocabulary = text;
        Dictation.Vocabulary = new Vocabulary(text);
        Save();
    }

    public void SetShortcut(Shortcut shortcut)
    {
        _hotkey.Shortcut = shortcut;
        Update(s => s.Shortcut = shortcut.ToString());
    }

    /// <summary>Capture la prochaine combinaison valide comme nouveau raccourci (null : annulée par Échap).</summary>
    public void RecordShortcut(Action<Shortcut?> done) =>
        _hotkey.Capture = s => _ui.BeginInvoke(() =>
        {
            if (s is { } shortcut) SetShortcut(shortcut);
            done(s);
        });

    public void CancelShortcutRecording() => _hotkey.Capture = null;

    public string ShortcutLabel => (Shortcut.Parse(Settings.Shortcut) ?? Shortcut.Default).ToString();

    /// <summary>Le réglage GPU ne s'applique qu'au prochain lancement.</summary>
    public bool GpuRestartPending => Settings.UseGpu != _transcriber.UsesGpu;

    /// <summary>Bibliothèque de calcul réellement utilisée (affichée dans la page Modèle).</summary>
    public string? Runtime => _transcriber.Runtime;

    public bool StartWithWindows
    {
        get => Startup.IsEnabled;
        set { try { Startup.IsEnabled = value; } catch (Exception e) { DiagnosticLog.Write($"démarrage auto : {e.Message}"); } Changed?.Invoke(); }
    }

    // ---- Dictée ----

    public void ToggleDictation()
    {
        if (CanDictate || Dictation.IsRecording) Dictation.Toggle();
    }

    private void OnShortcutDown()
    {
        DiagnosticLog.Write($"raccourci ↓ état={Dictation.State} modèle={ModelStatus}");
        if (!CanDictate) return;
        if (Settings.Mode == TriggerMode.Toggle) Dictation.Toggle(); else Dictation.Start();
    }

    private void OnShortcutUp()
    {
        if (Settings.Mode == TriggerMode.Hold) Dictation.Stop();
    }

    private void Handle(DictationController.Event e)
    {
        switch (e)
        {
            case DictationController.Event.Started:
                if (Settings.ShowIndicator) _hud.ShowRecording();
                Sounds.Start();
                if (!_askedAboutMic && MicrophonePrivacy.IsBlocked)
                {
                    _askedAboutMic = true;
                    _hud.Flash(L("Microphone blocked in Windows privacy settings"));
                }
                break;
            case DictationController.Event.Stopped:
                Sounds.Stop();
                break;
            case DictationController.Event.Delivered d:
                LastDelivery = d.Result;
                Deliveries++;
                if (d.Result == DeliveryResult.ClipboardOnly && Settings.AutoInsert) _hud.Flash(L("Copied · Ctrl+V to paste"));
                else _hud.HideHud();
                Sounds.Delivered();
                DiagnosticLog.Write($"texte livré, résultat={d.Result}");
                break;
            case DictationController.Event.Cancelled:
            case DictationController.Event.Erased:
                _hud.HideHud();
                break;
            case DictationController.Event.Failed f:
                _hud.HideHud();
                Sounds.Error();
                DiagnosticLog.Write($"échec : {f.Message}");
                break;
        }
        Changed?.Invoke();
    }

    // ---- Modèles ----

    public async Task LoadActiveModelAsync()
    {
        var model = ActiveModel;
        ModelStatus = Store.IsInstalled(model) ? ModelStatus.Loading : ModelStatus.Downloading;
        ModelProgress = 0;
        ModelError = null;
        Changed?.Invoke();
        var progress = new Progress<double>(f =>
        {
            if (ActiveModel != model) return;
            ModelProgress = f;
            ModelStatus = f >= 1 ? ModelStatus.Loading : ModelStatus.Downloading;
            Changed?.Invoke();
        });
        try
        {
            await _transcriber.LoadAsync(model, Store, progress);
            if (ActiveModel != model) return;
            ModelStatus = ModelStatus.Ready;
            DiagnosticLog.Write($"modèle prêt : {model.Id} runtime={_transcriber.Runtime ?? "?"}");
        }
        catch (Exception e)
        {
            if (ActiveModel != model) return;
            ModelStatus = ModelStatus.Failed;
            ModelError = e.Message;
            DiagnosticLog.Write($"échec du modèle {model.Id} : {e.Message}");
        }
        Changed?.Invoke();
    }

    public void Use(WhisperModel model)
    {
        if (model.Id == Settings.ModelId || Dictation.State is DictationController.DictationState.Recording or DictationController.DictationState.Transcribing) return;
        Update(s => s.ModelId = model.Id);
        _ = LoadActiveModelAsync();
    }

    /// <summary>Choix fait à l'accueil : active le modèle et lance son téléchargement s'il n'est pas prêt.</summary>
    public void ChooseModel(WhisperModel model)
    {
        if (model.Id != Settings.ModelId) Use(model);
        else if (ModelStatus is ModelStatus.Missing or ModelStatus.Failed) _ = LoadActiveModelAsync();
    }

    /// <summary>Fin (ou fermeture) de l'accueil.</summary>
    public void FinishOnboarding()
    {
        if (_hotkey is null) return; // mode captures
        if (!Settings.Onboarded) { Settings.Onboarded = true; Save(); }
        // Accueil fermé avant le choix du modèle : on télécharge celui par défaut.
        if (ModelStatus == ModelStatus.Missing) _ = LoadActiveModelAsync();
    }

    public async void Download(WhisperModel model)
    {
        if (Downloads.ContainsKey(model.Id)) return;
        Downloads[model.Id] = 0;
        Changed?.Invoke();
        try
        {
            await Store.EnsureAsync(model, new Progress<double>(f => { Downloads[model.Id] = f; Changed?.Invoke(); }));
        }
        catch (Exception e)
        {
            DiagnosticLog.Write($"échec du téléchargement de {model.Id} : {e.Message}");
        }
        Downloads.Remove(model.Id);
        Changed?.Invoke();
    }

    public void Delete(WhisperModel model)
    {
        if (model.Id == Settings.ModelId) return;
        try { Store.Remove(model); } catch (Exception e) { DiagnosticLog.Write($"suppression impossible : {e.Message}"); }
        Changed?.Invoke();
    }

    // ---- Mises à jour ----

    public static Version CurrentVersion { get; } =
        typeof(AppController).Assembly.GetName().Version is { } v ? new Version(v.Major, v.Minor, Math.Max(v.Build, 0)) : new Version(0, 0, 0);

    private static string Arch => System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture
        == System.Runtime.InteropServices.Architecture.Arm64 ? "arm64" : "x64";

    /// <summary>Version plus récente signée et disponible (ligne du menu, page À propos).</summary>
    public AvailableUpdate? AvailableUpdate { get; private set; }
    public bool CheckingForUpdates { get; private set; }
    /// <summary>Échec de la dernière vérification manuelle (affiché dans À propos).</summary>
    public string? UpdateError { get; private set; }
    /// <summary>Nouvelle version trouvée et jamais signalée : notification Windows.</summary>
    public event Action<AvailableUpdate>? UpdateFound;

    internal void ShowUpdateForSnapshots(AvailableUpdate? update) => AvailableUpdate = update;

    public async Task CheckForUpdatesAsync(bool manual)
    {
        if (CheckingForUpdates) return;
        if (!manual && (!Settings.CheckForUpdates
                        || Settings.LastUpdateCheck is { } last && DateTimeOffset.Now - last < TimeSpan.FromHours(24)))
            return;
        CheckingForUpdates = true;
        UpdateError = null;
        Changed?.Invoke();
        try
        {
            AvailableUpdate = await _updates.CheckAsync(CurrentVersion, Arch);
            Settings.LastUpdateCheck = DateTimeOffset.Now;
            DiagnosticLog.Write($"mises à jour : {(AvailableUpdate is { } u ? $"{u.DisplayVersion} disponible" : "à jour")}");
            if (AvailableUpdate is { } found && Settings.NotifiedUpdateVersion != found.DisplayVersion)
            {
                Settings.NotifiedUpdateVersion = found.DisplayVersion;
                UpdateFound?.Invoke(found);
            }
            Save();
        }
        catch (Exception e)
        {
            // Hors ligne, release sans manifeste, signature refusée… : silencieux sauf vérification manuelle.
            DiagnosticLog.Write($"vérification des mises à jour impossible : {e.Message}");
            if (manual) UpdateError = L("Couldn't check for updates. Try again later.");
        }
        CheckingForUpdates = false;
        Changed?.Invoke();
    }

    /// <summary>Télécharge et vérifie l'installeur (taille, SHA-256 signé), puis le lance en silencieux :
    /// il ferme WisperKit, installe par-dessus et le relance (/RELAUNCH=1, cf. WisperKit.iss).</summary>
    public async Task InstallUpdateAsync(AvailableUpdate update, IProgress<double> progress, CancellationToken ct)
    {
        var dir = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "WisperKit-update");
        var installer = await _updates.DownloadAsync(update, dir, progress, ct);
        DiagnosticLog.Write($"installation de la mise à jour {update.DisplayVersion}");
        System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(installer)
        {
            Arguments = "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /RELAUNCH=1",
            UseShellExecute = true,
        });
        Application.Current.Shutdown();
    }

    // ---- Libellés ----

    public string StatusLine => Dictation.State switch
    {
        DictationController.DictationState.Recording => L("Listening…"),
        DictationController.DictationState.Transcribing => L("Transcribing…"),
        DictationController.DictationState.Failed => L(Dictation.ErrorMessage ?? ""),
        _ => ModelStatus switch
        {
            ModelStatus.Missing => L("No model"),
            ModelStatus.Downloading => L("Downloading %d%%", (int)(ModelProgress * 100)),
            ModelStatus.Loading => L("Loading model…"),
            ModelStatus.Failed => L(ModelError ?? ""),
            _ => L("Ready · %@", ActiveModel.Title),
        },
    };

    public void Dispose()
    {
        _updateTimer?.Stop();
        if (_hotkey is not null) GpuGuard.Default.Clear(); // sortie propre (hors mode captures)
        _hotkey?.Dispose();
        _transcriber.Dispose();
        _hud.Close();
    }
}
