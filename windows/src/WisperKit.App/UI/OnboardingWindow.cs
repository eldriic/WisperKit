using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using WisperKit.App.Platform;
using WisperKit.Core;
using static WisperKit.Core.Localizer;

namespace WisperKit.App.UI;

/// <summary>Étapes de l'accueil (macOS a en plus l'étape Accessibilité).</summary>
internal enum OnboardingStep { Welcome, Microphone, Model, TryIt }

/// <summary>Fenêtre d'accueil du premier lancement : présentation, micro, choix du modèle, premier essai
/// (équivalent d'OnboardingView.swift).</summary>
internal sealed class OnboardingWindow : Window
{
    /// <summary>Modèles proposés à l'accueil ; les autres restent dans Réglages › Modèle.</summary>
    private static readonly WhisperModel[] Choices = [WhisperModel.Parakeet, WhisperModel.Turbo];

    private readonly AppController _app;
    private OnboardingStep _step;
    private WhisperModel _choice;
    private readonly ContentControl _content = new();
    private readonly DispatcherTimer _timer;
    /// <summary>Zone d'essai : conservée entre deux reconstructions pour ne pas perdre le texte ni le focus.</summary>
    private readonly TextBox _trial;
    private readonly TextBlock _placeholder;
    private int _baseline;
    private bool _recording;

    public OnboardingWindow(AppController app, OnboardingStep step = OnboardingStep.Welcome)
    {
        _app = app;
        _step = step;
        _choice = Choices.Contains(app.ActiveModel) ? app.ActiveModel : WhisperModel.Default;
        _baseline = app.Deliveries;
        Title = L("Welcome to WisperKit");
        Width = 560;
        Height = 530;
        ResizeMode = ResizeMode.NoResize;
        Background = Theme.Background;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Icon = new System.Windows.Media.Imaging.BitmapImage(new Uri("pack://application:,,,/Assets/icon-256.png"));
        SourceInitialized += (_, _) => NativeMethods.UseDarkTitleBar(new WindowInteropHelper(this).Handle);
        Content = _content;

        _trial = new TextBox
        {
            Height = 96,
            AcceptsReturn = true,
            TextWrapping = TextWrapping.Wrap,
            Background = Brushes.Transparent,
            Foreground = Theme.Text,
            CaretBrush = Theme.Text,
            BorderThickness = new Thickness(0),
            FontFamily = Theme.Font,
            FontSize = 13,
            Padding = new Thickness(8),
        };
        _placeholder = new TextBlock
        {
            Foreground = Theme.Secondary, FontFamily = Theme.Font, FontSize = 13,
            Margin = new Thickness(11, 9, 0, 0), IsHitTestVisible = false,
        };
        _trial.TextChanged += (_, _) => UpdatePlaceholder();

        // Le micro peut être autorisé dans les paramètres Windows pendant que la fenêtre est ouverte.
        _timer = new DispatcherTimer(TimeSpan.FromSeconds(1), DispatcherPriority.Background,
                                     (_, _) => { if (_step == OnboardingStep.Microphone) Rebuild(); }, Dispatcher);
        _timer.Start();
        app.Changed += Refresh;
        LanguageChanged += Refresh;
        Closed += (_, _) =>
        {
            _timer.Stop();
            app.Changed -= Refresh;
            LanguageChanged -= Refresh;
            if (_recording) app.CancelShortcutRecording();
            // Fermer la fenêtre vaut fin de l'accueil.
            app.FinishOnboarding();
        };
        Rebuild();
    }

    private void Refresh() => Dispatcher.BeginInvoke(Rebuild);

    public void Rebuild()
    {
        if (_recording) return; // garder « appuie sur le nouveau raccourci »
        Title = L("Welcome to WisperKit");
        var root = new DockPanel { Margin = new Thickness(40, 32, 40, 24), LastChildFill = true };
        var footer = Footer();
        DockPanel.SetDock(footer, Dock.Bottom);
        root.Children.Add(footer);
        var body = new StackPanel();
        switch (_step)
        {
            case OnboardingStep.Welcome: Welcome(body); break;
            case OnboardingStep.Microphone: Microphone(body); break;
            case OnboardingStep.Model: Model(body); break;
            case OnboardingStep.TryIt: TryIt(body); break;
        }
        root.Children.Add(body);
        _content.Content = root;
        if (_step == OnboardingStep.TryIt) Dispatcher.BeginInvoke(() => _trial.Focus(), DispatcherPriority.Input);
    }

    // ---- Étapes ----

    private void Welcome(StackPanel body)
    {
        Header(body, L("Dictate anywhere"),
            L("Press a shortcut, speak, and the text appears at your cursor. Transcription runs entirely on this PC: no account, no cloud, no audio saved."));
        body.Children.Add(Theme.Card(
            Theme.Row(L("100% local"), L("Your voice never leaves your PC."), new Border()),
            Theme.Row(L("Works in every app"), L("Mail, Teams, your editor, the browser…"), new Border()),
            Theme.Row(L("Interface language"), L("You can change it later in Settings."),
                Theme.PillMenu(_app.Settings.InterfaceLanguage, Localizer.Languages.Select(l => (l.Id, l.NativeName)).ToList(),
                    v => _app.Update(x => x.InterfaceLanguage = v)))));
    }

    private void Microphone(StackPanel body)
    {
        Header(body, L("Check the microphone"),
            L("WisperKit only listens while you use the shortcut. Audio stays in memory and is discarded after transcription."));
        var (status, trailing) = !MicrophonePrivacy.HasDevice
            ? (L("No microphone found. Plug one in, it will be detected."), (UIElement)new Border())
            : MicrophonePrivacy.IsBlocked
                ? (L("Windows blocks the microphone for desktop apps: allow it in the privacy settings."),
                   Theme.PillButton(L("Open Settings"), MicrophonePrivacy.OpenSettings, Brushes.White, Theme.Blue))
                : (L("Your microphone is ready. Windows may ask for permission the first time."), Granted());
        body.Children.Add(Theme.Card(Theme.Row(L("Microphone"), status, trailing)));
    }

    private void Model(StackPanel body)
    {
        // Pendant un téléchargement, on ne change plus de modèle (deux chargements en parallèle).
        var busy = _app.ModelStatus is ModelStatus.Downloading or ModelStatus.Loading;
        Header(body, L("Choose a model"),
            L("Downloaded once from Hugging Face, then everything works offline. You can change it later."));
        body.Children.Add(Theme.Card(Choices.Select(m =>
        {
            var row = Theme.Row($"{m.Title} · {L(m.Size)}", L(m.Detail),
                m == _app.ActiveModel ? ModelStatusView() : new Border(),
                m == WhisperModel.Default ? L("recommended") : null);
            var line = new DockPanel { Cursor = busy ? null : Cursors.Hand, Background = Brushes.Transparent, Opacity = busy && m != _choice ? 0.5 : 1 };
            var radio = new Ellipse
            {
                Width = 15, Height = 15, Margin = new Thickness(0, 0, 12, 0), VerticalAlignment = VerticalAlignment.Center,
                Stroke = m == _choice ? Theme.Blue : new SolidColorBrush(Color.FromRgb(0x55, 0x55, 0x55)),
                StrokeThickness = m == _choice ? 4.5 : 1.5,
            };
            line.Children.Add(radio);
            line.Children.Add(row);
            if (!busy) line.MouseLeftButtonUp += (_, _) => { _choice = m; Rebuild(); };
            return (UIElement?)line;
        }).ToArray()));
        body.Children.Add(WithMargin(Theme.Label(L("large-v3, small and base are in Settings › Model."), 11.5, Theme.Secondary),
                                     new Thickness(0, -8, 0, 0)));
    }

    private UIElement ModelStatusView() => _app.ModelStatus switch
    {
        ModelStatus.Downloading => Theme.Label($"{(int)(_app.ModelProgress * 100)} %", 11.5, Theme.Secondary),
        ModelStatus.Loading => Theme.Label(L("Loading model…"), 11.5, Theme.Secondary),
        ModelStatus.Ready => Theme.Icon("", 14, Theme.Green),
        ModelStatus.Failed => Theme.Label(L("Failed"), 11.5, Theme.Danger),
        _ => new Border(),
    };

    private void TryIt(StackPanel body)
    {
        Header(body, L("Try it now"), _app.Settings.Mode == TriggerMode.Toggle
            ? L("Press the shortcut, say a sentence, then press it again.")
            : L("Hold the shortcut, say a sentence, then release it."));

        var shortcut = Theme.PillButton(_app.ShortcutLabel, () => { });
        shortcut.Click += (_, _) =>
        {
            if (_recording) return;
            _recording = true;
            ((StackPanel)shortcut.Content).Children.Clear();
            ((StackPanel)shortcut.Content).Children.Add(Theme.Label(L("Press the new shortcut…"), 12, Theme.Blue));
            _app.RecordShortcut(_ => { _recording = false; Rebuild(); });
        };
        var keys = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 0, 0, 16) };
        keys.Children.Add(shortcut);
        keys.Children.Add(WithMargin(Theme.Label(L("Click to change"), 11.5, Theme.Secondary), new Thickness(10, 0, 0, 0)));
        ((FrameworkElement)keys.Children[1]).VerticalAlignment = VerticalAlignment.Center;
        body.Children.Add(keys);

        var delivered = _app.Deliveries > _baseline;
        var succeeded = delivered && _app.LastDelivery is DeliveryResult.Pasted or DeliveryResult.Typed;
        _placeholder.Text = Placeholder();
        UpdatePlaceholder();
        if (_trial.Parent is Grid old) old.Children.Clear();
        var box = new Grid();
        box.Children.Add(_trial);
        box.Children.Add(_placeholder);
        body.Children.Add(new Border
        {
            Child = box,
            CornerRadius = new CornerRadius(10),
            BorderThickness = new Thickness(1),
            BorderBrush = succeeded ? Theme.Green : Theme.PopoverStroke,
        });

        var result = succeeded
            ? Theme.Label(" " + L("It works. WisperKit lives in the notification area."), 12, Theme.Green)
            : delivered
                ? Theme.Label(L("Transcribed and copied, but not inserted: press Ctrl+V, then check Settings › General."), 12, Theme.Danger)
                : Theme.Label(L("WisperKit lives in the notification area, next to the clock."), 12, Theme.Secondary);
        body.Children.Add(WithMargin(result, new Thickness(0, 10, 0, 0)));
    }

    private void UpdatePlaceholder() =>
        _placeholder.Visibility = string.IsNullOrEmpty(_trial.Text) ? Visibility.Visible : Visibility.Collapsed;

    private string Placeholder() => (_app.ModelStatus, _app.Dictation.State) switch
    {
        (ModelStatus.Downloading, _) => L("Model downloading… %d%%", (int)(_app.ModelProgress * 100)),
        (ModelStatus.Loading, _) => L("Loading model…"),
        (ModelStatus.Failed or ModelStatus.Missing, _) => L("The model is not ready: check Settings › Model."),
        (_, DictationController.DictationState.Recording) => L("Listening…"),
        (_, DictationController.DictationState.Transcribing) => L("Transcribing…"),
        _ => L("Your text will appear here."),
    };

    // ---- Navigation ----

    private UIElement Footer()
    {
        var grid = new Grid { Margin = new Thickness(0, 14, 0, 0) };
        if (_step != OnboardingStep.Welcome)
        {
            var back = Theme.PillButton(L("Back"), () => Move(-1), Theme.Secondary, Brushes.Transparent);
            back.HorizontalAlignment = HorizontalAlignment.Left;
            grid.Children.Add(back);
        }
        var micOk = MicrophonePrivacy.HasDevice && !MicrophonePrivacy.IsBlocked;
        var next = _step switch
        {
            OnboardingStep.Welcome => Primary(L("Get started"), () => Move(1)),
            OnboardingStep.Microphone => micOk ? Primary(L("Continue"), () => Move(1)) : Theme.PillButton(L("Skip for now"), () => Move(1)),
            OnboardingStep.Model => Primary(L("Continue"), () => { _app.ChooseModel(_choice); Move(1); }),
            _ => Primary(L("Done"), Close),
        };
        next.HorizontalAlignment = HorizontalAlignment.Right;
        grid.Children.Add(next);
        return grid;
    }

    private void Move(int delta)
    {
        var next = (int)_step + delta;
        if (!Enum.IsDefined(typeof(OnboardingStep), next)) return;
        _step = (OnboardingStep)next;
        if (_step == OnboardingStep.TryIt) _baseline = _app.Deliveries;
        Rebuild();
    }

    // ---- Composants ----

    private static Button Primary(string text, Action onClick) =>
        Theme.PillButton(text, onClick, Brushes.White, Theme.Blue);

    /// <summary>Bleu, violet, rose : les trois premières couleurs de la vague (WaveRenderer côté macOS).</summary>
    private static readonly LinearGradientBrush Accent = Freeze(new LinearGradientBrush(
        [new GradientStop(Color.FromRgb(0x40, 0x8C, 0xFF), 0), new GradientStop(Color.FromRgb(0x82, 0x59, 0xFF), 0.5),
         new GradientStop(Color.FromRgb(0xFF, 0x4F, 0xD1), 1)], 0));

    private static T Freeze<T>(T brush) where T : Freezable { brush.Freeze(); return brush; }

    /// <summary>En-tête commun des étapes : repère « Étape n sur N », titre, filet aux couleurs de la vague, texte
    /// (équivalent d'OnboardingHeader côté macOS ; remplace les pictogrammes).</summary>
    private void Header(StackPanel body, string title, string subtitle)
    {
        var eyebrow = Theme.Label(L("Step %d of %d", (int)_step + 1, Enum.GetValues<OnboardingStep>().Length)
            .ToUpper(System.Globalization.CultureInfo.CurrentUICulture), 10.5, Theme.Blue, FontWeights.SemiBold);
        eyebrow.Margin = new Thickness(0, 0, 0, 10);
        body.Children.Add(eyebrow);
        body.Children.Add(WithMargin(Theme.Label(title, 22, weight: FontWeights.SemiBold), new Thickness(0, 0, 0, 12)));
        body.Children.Add(new Border
        {
            Width = 40, Height = 2.5, CornerRadius = new CornerRadius(1.25), Background = Accent,
            HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 0, 0, 12),
        });
        var text = Theme.Label(subtitle, 12.5, Theme.Secondary);
        text.MaxWidth = 440;
        text.HorizontalAlignment = HorizontalAlignment.Left;
        text.Margin = new Thickness(0, 0, 0, 20);
        body.Children.Add(text);
    }

    private static UIElement Granted()
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(Theme.Icon("", 12, Theme.Green));
        row.Children.Add(WithMargin(Theme.Label(L("Ready"), 12, Theme.Green), new Thickness(6, 0, 0, 0)));
        return row;
    }

    private static T WithMargin<T>(T element, Thickness margin, bool center = false) where T : FrameworkElement
    {
        element.Margin = margin;
        if (center)
        {
            element.HorizontalAlignment = HorizontalAlignment.Center;
            if (element is TextBlock t) t.TextAlignment = TextAlignment.Center;
        }
        return element;
    }
}
