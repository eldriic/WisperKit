using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using WisperKit.App.Platform;
using WisperKit.Core;
using static WisperKit.Core.Localizer;

namespace WisperKit.App.UI;

internal enum SettingsPage { General, Vocabulary, Apps, Model, Keyboard, About }

/// <summary>Fenêtre Réglages : barre latérale + pages (même DA que la version macOS).</summary>
internal sealed class SettingsWindow : Window
{
    private readonly AppController _app;
    private SettingsPage _page;
    private readonly StackPanel _sidebar = new();
    private readonly ContentControl _content = new();
    private bool _recording;
    /// <summary>Ouvre la fenêtre de mise à jour (fournie par Program).</summary>
    public Action<AvailableUpdate>? OpenUpdate { get; set; }
    /// <summary>Ouvre la fenêtre d'accueil (fournie par Program).</summary>
    public Action? OpenOnboarding { get; set; }

    public SettingsWindow(AppController app, SettingsPage page = SettingsPage.General)
    {
        _app = app;
        _page = page;
        Title = "WisperKit · " + L("Settings");
        Width = 780;
        Height = 580;
        MinWidth = 640;
        MinHeight = 420;
        Background = Theme.Background;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Icon = new System.Windows.Media.Imaging.BitmapImage(new Uri("pack://application:,,,/Assets/icon-256.png"));
        SourceInitialized += (_, _) => NativeMethods.UseDarkTitleBar(new WindowInteropHelper(this).Handle);

        var root = new Grid();
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(200) });
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1) });
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _sidebar.Margin = new Thickness(8, 16, 8, 14);
        root.Children.Add(_sidebar);
        var divider = new Border { Background = new SolidColorBrush(Color.FromRgb(0x1C, 0x1C, 0x1C)) };
        Grid.SetColumn(divider, 1);
        root.Children.Add(divider);
        var scroll = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Content = _content };
        Grid.SetColumn(scroll, 2);
        root.Children.Add(scroll);
        Content = root;

        app.Changed += Refresh;
        LanguageChanged += Refresh;
        Closed += (_, _) =>
        {
            app.Changed -= Refresh;
            LanguageChanged -= Refresh;
            // Fenêtre fermée pendant la capture : ne pas confisquer la prochaine combinaison tapée ailleurs.
            if (_recording) app.CancelShortcutRecording();
        };
        Rebuild();
    }

    private void Refresh() => Dispatcher.BeginInvoke(Rebuild);

    public void Rebuild()
    {
        if (_recording) return; // ne pas effacer le message « appuie sur le nouveau raccourci »
        Title = "WisperKit · " + L("Settings");
        _sidebar.Children.Clear();
        _sidebar.Children.Add(WithMargin(Theme.Label(L("Settings"), 11, Theme.Secondary), new Thickness(10, 0, 0, 6)));
        foreach (var (page, glyph, title) in new[]
                 {
                     (SettingsPage.General, "", L("General")),
                     (SettingsPage.Vocabulary, "", L("Vocabulary")),
                     (SettingsPage.Apps, "", L("Apps")),
                     (SettingsPage.Model, "", L("Model")),
                     (SettingsPage.Keyboard, "", L("Keyboard")),
                     (SettingsPage.About, "", L("About")),
                 })
            _sidebar.Children.Add(SidebarItem(page, glyph, title));

        var body = new StackPanel { Margin = new Thickness(28, 24, 28, 28) };
        body.Children.Add(WithMargin(Theme.Label(PageTitle(_page), 24), new Thickness(0, 0, 0, 18)));
        switch (_page)
        {
            case SettingsPage.General: General(body); break;
            case SettingsPage.Vocabulary: Vocabulary(body); break;
            case SettingsPage.Apps: Apps(body); break;
            case SettingsPage.Model: Model(body); break;
            case SettingsPage.Keyboard: Keyboard(body); break;
            case SettingsPage.About: About(body); break;
        }
        _content.Content = body;
    }

    private static string PageTitle(SettingsPage p) => p switch
    {
        SettingsPage.General => L("General"),
        SettingsPage.Vocabulary => L("Vocabulary"),
        SettingsPage.Apps => L("Apps"),
        SettingsPage.Model => L("Model"),
        SettingsPage.Keyboard => L("Keyboard"),
        _ => L("About"),
    };

    private Border SidebarItem(SettingsPage page, string glyph, string title)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        var icon = Theme.Icon(glyph, 14);
        icon.Width = 22;
        row.Children.Add(icon);
        row.Children.Add(Theme.Label(title));
        var item = new Border
        {
            Child = row,
            Padding = new Thickness(10, 7, 10, 7),
            CornerRadius = new CornerRadius(8),
            Background = page == _page ? Theme.Selection : Brushes.Transparent,
            Cursor = Cursors.Hand,
            Margin = new Thickness(0, 1, 0, 1),
        };
        item.MouseLeftButtonUp += (_, _) => { _page = page; Rebuild(); };
        return item;
    }

    // ---- Général ----

    private void General(StackPanel body)
    {
        var s = _app.Settings;
        body.Children.Add(Theme.SectionTitle("WisperKit"));
        body.Children.Add(Theme.Card(
            Theme.Row(L("Interface language"), L("Language of WisperKit's menus and settings."),
                Theme.PillMenu(s.InterfaceLanguage, Localizer.Languages.Select(l => (l.Id, l.NativeName)).ToList(),
                    v => _app.Update(x => x.InterfaceLanguage = v)))));

        body.Children.Add(Theme.SectionTitle(L("Dictation")));
        // Micro par défaut, puis les micros branchés ; un micro choisi mais débranché reste affiché.
        var microphones = new List<(string, string)> { ("", L("System default")) };
        microphones.AddRange(AudioRecorder.InputNames().Select(n => (n, n)));
        if (s.Microphone is { } chosen && microphones.All(m => m.Item1 != chosen))
            microphones.Add((chosen, L("Disconnected microphone")));
        body.Children.Add(Theme.Card(
            Theme.Row(L("Microphone"), L("Pick a built-in mic to keep Bluetooth headphones in high quality."),
                Theme.PillMenu(s.Microphone ?? "", microphones,
                    v => _app.Update(x => x.Microphone = v.Length == 0 ? null : v))),
            Theme.Row(L("Insert automatically"), L("Writes the text into the frontmost app as soon as it is transcribed."),
                new Switch(s.AutoInsert, v => _app.Update(x => x.AutoInsert = v))),
            Theme.Row(L("Never use the clipboard"), L("Types the text key by key instead of pasting it. A bit slower; your clipboard is never touched."),
                new Switch(s.NeverUseClipboard, v => _app.Update(x => x.NeverUseClipboard = v))),
            s.NeverUseClipboard ? null : Theme.Row(L("Restore clipboard"), L("Puts back what you had copied before dictating."),
                new Switch(s.RestoreClipboard, v => _app.Update(x => x.RestoreClipboard = v))),
            Theme.Row(L("Dictation language"), L("Auto-detect works for most people; forcing a language avoids detection mistakes."),
                Theme.PillMenu(s.DictationLanguage, [("auto", L("Auto-detect")), ("en", L("English")), ("fr", L("French"))],
                    v => _app.Update(x => x.DictationLanguage = v))),
            // Parakeet ne traduit pas : le réglage est gardé mais grisé.
            _app.ActiveModel.CanTranslate
                ? Theme.Row(L("Translate to English"), L("Speak any language, get English text. Works best with large-v3."),
                    new Switch(s.TranslateToEnglish, v => _app.Update(x => x.TranslateToEnglish = v)))
                : Theme.Row(L("Translate to English"), L("Not available with Parakeet. Choose a Whisper model to translate."),
                    new Switch(false, _ => { }) { IsEnabled = false, Opacity = 0.4 }),
            Theme.Row(L("Voice commands"), L("Say “new line”, “comma”, “question mark”, or “delete that” to erase the last dictation."),
                new Switch(s.VoiceCommands, v => _app.Update(x => x.VoiceCommands = v))),
            Theme.Row(L("Live preview"), L("Shows the text in the indicator while you speak. Uses more processor."),
                new Switch(s.LivePreview, v => _app.Update(x => x.LivePreview = v))),
            Theme.Row(L("Sounds"), L("A chime when listening starts and ends."),
                new Switch(s.Sounds, v => _app.Update(x => x.Sounds = v))),
            Theme.Row(L("On-screen indicator"), L("Small waves in the middle of the screen while listening and transcribing."),
                new Switch(s.ShowIndicator, v => _app.Update(x => x.ShowIndicator = v)))));

        body.Children.Add(Theme.SectionTitle(L("Startup")));
        body.Children.Add(Theme.Card(
            Theme.Row(L("Start with Windows"), L("WisperKit opens when you sign in."),
                new Switch(_app.StartWithWindows, v => _app.StartWithWindows = v))));
    }

    // ---- Apps ----

    private void Apps(StackPanel body)
    {
        body.Children.Add(WithMargin(Theme.Label(L("Different settings for some apps, used when the dictation starts in them."), 12.5, Theme.Secondary),
                                     new Thickness(0, 0, 0, 16)));
        var header = new Grid();
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.Children.Add(Theme.SectionTitle(L("Your apps")));
        var candidates = _app.ProfileCandidates();
        var add = candidates.Count == 0
            ? Theme.PillButton(L("No other open app"), () => { }, Theme.Secondary)
            : Theme.PillMenu<AppProfile?>(null, [(null, L("Add an open app")), .. candidates.Select(c => ((AppProfile?)c, c.Name))],
                p => { if (p is not null) _app.UpdateProfile(p); });
        add.VerticalAlignment = VerticalAlignment.Top;
        Grid.SetColumn(add, 1);
        header.Children.Add(add);
        body.Children.Add(header);

        if (_app.Settings.Profiles.Count == 0)
        {
            body.Children.Add(Theme.Card(Theme.Row(L("No app yet"), L("Example: French in Slack, English and typing in Terminal."), new Border())));
            return;
        }
        body.Children.Add(Theme.Card(_app.Settings.Profiles.Select(p => (UIElement?)ProfileRow(p)).ToArray()));
    }

    private Grid ProfileRow(AppProfile p)
    {
        var controls = new StackPanel { Orientation = Orientation.Horizontal };
        void Add(UIElement e) { if (e is FrameworkElement f) f.Margin = new Thickness(0, 0, 6, 0); controls.Children.Add(e); }
        Add(Theme.PillMenu(p.Language ?? "", [("", L("Language")), ("auto", L("Auto-detect")), ("en", L("English")), ("fr", L("French"))],
            v => _app.UpdateProfile(p with { Language = v.Length == 0 ? null : v })));
        Add(Theme.PillMenu(p.Insertion, [(null, L("Insert as")), ((InsertionMethod?)InsertionMethod.Paste, L("Paste")), (InsertionMethod.Type, L("Type"))],
            v => _app.UpdateProfile(p with { Insertion = v })));
        Add(Theme.PillMenu(p.Translate, [(null, L("Translation")), ((bool?)true, L("Translate")), (false, L("Don't translate"))],
            v => _app.UpdateProfile(p with { Translate = v })));
        controls.Children.Add(Theme.PillButton(L("Remove"), () => _app.RemoveProfile(p.Id), Theme.Secondary, glyph: ""));
        return Theme.Row(p.Name, null, controls);
    }

    // ---- Vocabulaire ----

    private void Vocabulary(StackPanel body)
    {
        body.Children.Add(WithMargin(Theme.Label(L("Names, acronyms and jargon WisperKit should get right. One per line."), 12.5, Theme.Secondary),
                                     new Thickness(0, 0, 0, 16)));
        body.Children.Add(Theme.SectionTitle(L("Your words")));
        var editor = new TextBox
        {
            Text = _app.Settings.Vocabulary,
            AcceptsReturn = true,
            TextWrapping = TextWrapping.NoWrap,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            Height = 190,
            FontFamily = new FontFamily("Cascadia Mono, Consolas"),
            FontSize = 13,
            Foreground = Theme.Text,
            Background = Brushes.Transparent,
            CaretBrush = Theme.Text,
            BorderThickness = new Thickness(0),
            SpellCheck = { IsEnabled = false },
        };
        var placeholder = Theme.Label("KQL\nSentinel\ncool elle -> KQL\nedr -> EDR", 13, Theme.Secondary);
        placeholder.FontFamily = editor.FontFamily;
        placeholder.Opacity = 0.6;
        placeholder.IsHitTestVisible = false;
        placeholder.Margin = new Thickness(2, 1, 0, 0);
        placeholder.Visibility = editor.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        editor.TextChanged += (_, _) =>
        {
            placeholder.Visibility = editor.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
            _app.SetVocabulary(editor.Text);
        };
        var layered = new Grid();
        layered.Children.Add(placeholder);
        layered.Children.Add(editor);
        body.Children.Add(new Border
        {
            BorderBrush = Theme.Stroke,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(14),
            Padding = new Thickness(12),
            Child = layered,
            Margin = new Thickness(0, 0, 0, 18),
        });

        body.Children.Add(Theme.SectionTitle(L("How it works")));
        TextBlock Example(string text)
        {
            var label = Theme.Label(text, 12);
            label.FontFamily = editor.FontFamily;
            return label;
        }
        body.Children.Add(Theme.Card(
            Theme.Row(L("A word"), L("Written with exactly this spelling and capitalization. Whisper models also listen for it."),
                Example("KQL")),
            Theme.Row(L("A replacement"), L("What the model writes, an arrow, then what you want. Leave the right side empty to delete a word."),
                Example("edr -> EDR"))));
    }

    // ---- Modèle ----

    private void Model(StackPanel body)
    {
        body.Children.Add(Theme.SectionTitle(L("Installed and available models")));
        body.Children.Add(Theme.Card(WhisperModel.All.Select(m => (UIElement?)Theme.Row(m.Title, $"{L(m.Detail)} · {L(m.Size)}", ModelTrailing(m),
            m.Id == _app.Settings.ModelId ? L("active") : null)).ToArray()));

        body.Children.Add(Theme.SectionTitle(L("Performance")));
        var gpuDetail = _app.GpuCrashed && !_app.Settings.UseGpu
            ? L("WisperKit crashed while using the graphics card: it now uses the processor.")
            : L("Faster on most PCs. Turn it off if WisperKit crashes or transcribes nonsense.");
        if (_app.GpuRestartPending) gpuDetail += " " + L("Restart WisperKit to apply.");
        else if (_app.Runtime is { } runtime) gpuDetail += " " + L("In use: %@", runtime);
        body.Children.Add(Theme.Card(Theme.Row(L("Use the graphics card (Vulkan)"), gpuDetail,
            new Switch(_app.Settings.UseGpu, v => _app.Update(x => x.UseGpu = v)))));

        body.Children.Add(Theme.SectionTitle(L("Storage")));
        var usage = _app.Store.DiskUsage() / (1024.0 * 1024 * 1024);
        body.Children.Add(Theme.Card(Theme.Row(L("Models folder"), $"{_app.Store.Directory} · {L("%@ GB", usage.ToString("0.00", System.Globalization.CultureInfo.GetCultureInfo(Localizer.Language)))}",
            Theme.PillButton(L("Show"), () =>
            {
                System.IO.Directory.CreateDirectory(_app.Store.Directory);
                Process.Start(new ProcessStartInfo("explorer.exe", $"\"{_app.Store.Directory}\"") { UseShellExecute = true });
            }))));
    }

    private UIElement ModelTrailing(WhisperModel m)
    {
        if (m.Id == _app.Settings.ModelId)
        {
            return _app.ModelStatus switch
            {
                ModelStatus.Downloading => Progress(_app.ModelProgress),
                ModelStatus.Loading => Theme.Label(L("Loading model…"), 12, Theme.Secondary),
                ModelStatus.Ready => Theme.Icon("", 14),
                ModelStatus.Failed => Theme.PillButton(L("Retry"), () => _ = _app.LoadActiveModelAsync()),
                _ => Theme.PillButton(L("Download"), () => _ = _app.LoadActiveModelAsync(), glyph: ""),
            };
        }
        if (_app.Downloads.TryGetValue(m.Id, out var f)) return Progress(f);
        if (_app.Store.IsInstalled(m))
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal };
            var delete = Theme.PillButton(L("Delete model"), () => _app.Delete(m), Theme.Secondary, glyph: "");
            delete.Margin = new Thickness(0, 0, 8, 0);
            row.Children.Add(delete);
            row.Children.Add(Theme.PillButton(L("Use"), () => _app.Use(m)));
            return row;
        }
        return Theme.PillButton(L("Download"), () => _app.Download(m), glyph: "");
    }

    private static UIElement Progress(double fraction)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(new ProgressBar
        {
            Width = 90, Height = 4, Minimum = 0, Maximum = 1, Value = fraction,
            Foreground = Theme.Blue, Background = Theme.Pill, BorderThickness = new Thickness(0),
            VerticalAlignment = VerticalAlignment.Center,
        });
        row.Children.Add(WithMargin(Theme.Label($"{(int)(fraction * 100)} %", 11, Theme.Secondary), new Thickness(8, 0, 0, 0)));
        return row;
    }

    // ---- Clavier ----

    private void Keyboard(StackPanel body)
    {
        var s = _app.Settings;
        var shortcutButton = Theme.PillButton(_app.ShortcutLabel, () => { });
        var hint = WithMargin(Theme.Label(L("Use Ctrl, Alt or Win with a key, or a function key. Esc cancels."), 11.5, Theme.Secondary),
                              new Thickness(4, 0, 0, 14));
        hint.Visibility = Visibility.Collapsed;
        shortcutButton.Click += (_, _) =>
        {
            if (_recording) return;
            _recording = true;
            ((StackPanel)shortcutButton.Content).Children.Clear();
            ((StackPanel)shortcutButton.Content).Children.Add(Theme.Label(L("Press the new shortcut…"), 12, Theme.Blue));
            hint.Visibility = Visibility.Visible;
            _app.RecordShortcut(_ => { _recording = false; Rebuild(); });
        };
        body.Children.Add(Theme.SectionTitle(L("Shortcut")));
        body.Children.Add(Theme.Card(
            Theme.Row(L("Start / stop dictation"), L("Works from any app."), shortcutButton),
            Theme.Row(L("Mode"), s.Mode == TriggerMode.Toggle ? L("Press once to start, press again to stop.")
                                                              : L("Speak while holding the shortcut, release to transcribe."),
                Theme.PillMenu(s.Mode, [(TriggerMode.Toggle, L("Toggle")), (TriggerMode.Hold, L("Hold"))],
                    v => _app.Update(x => x.Mode = v))),
            Theme.Row(L("Cancel with Esc"), L("Pressing Esc while listening discards the recording."),
                new Switch(s.EscapeCancels, v => _app.Update(x => x.EscapeCancels = v)))));
        body.Children.Add(hint);
    }

    // ---- À propos ----

    private void About(StackPanel body)
    {
        var version = AppController.CurrentVersion.ToString(3);
        body.Children.Add(Theme.SectionTitle(L("Updates")));
        var status = _app.CheckingForUpdates ? L("Checking…")
                   : _app.UpdateError ?? (_app.AvailableUpdate is { } u ? L("WisperKit %@ is available.", u.DisplayVersion)
                   : _app.Settings.LastUpdateCheck is { } last
                       ? L("Up to date · checked %@", last.LocalDateTime.ToString("g", System.Globalization.CultureInfo.GetCultureInfo(Localizer.Language)))
                       : L("Not checked yet."));
        body.Children.Add(Theme.Card(
            Theme.Row(L("Check for updates automatically"), L("Once a day, WisperKit asks GitHub for the latest version. Nothing else is sent."),
                new Switch(_app.Settings.CheckForUpdates, v => _app.Update(x => x.CheckForUpdates = v))),
            Theme.Row(L("Version %@", version), status, _app.AvailableUpdate is { } available
                ? Theme.PillButton(L("Install"), () => OpenUpdate?.Invoke(available), fill: Theme.Blue)
                : Theme.PillButton(L("Check now"), () => _ = _app.CheckForUpdatesAsync(manual: true)))));

        body.Children.Add(Theme.SectionTitle("WisperKit"));
        body.Children.Add(Theme.Card(
            Theme.Row("GitHub", "github.com/eldriic/WisperKit", Theme.PillButton(L("Open"), () => Open("https://github.com/eldriic/WisperKit"))),
            Theme.Row(L("Diagnostic log"), DiagnosticLog.FilePath, Theme.PillButton(L("Open"), () =>
            {
                if (System.IO.File.Exists(DiagnosticLog.FilePath)) Open(DiagnosticLog.FilePath);
            })),
            Theme.Row(L("Privacy"), L("Audio is transcribed on your PC and never leaves it. The only download is the model."),
                new Border()),
            Theme.Row(L("Setup guide"), L("Microphone, model choice and a first test dictation, step by step."),
                Theme.PillButton(L("Open"), () => OpenOnboarding?.Invoke()))));
        body.Children.Add(WithMargin(Theme.Label(L("WisperKit is vibe-coded: built through conversation with an AI coding assistant. MIT license — Whisper by OpenAI, whisper.cpp, Whisper.net, NAudio, H.NotifyIcon."),
                                             11.5, Theme.Secondary), new Thickness(0, 0, 0, 0)));
    }

    private static void Open(string target) =>
        Process.Start(new ProcessStartInfo(target) { UseShellExecute = true });

    private static T WithMargin<T>(T element, Thickness margin) where T : FrameworkElement
    {
        element.Margin = margin;
        return element;
    }
}
