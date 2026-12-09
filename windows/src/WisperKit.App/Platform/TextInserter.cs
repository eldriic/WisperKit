using System.Runtime.InteropServices;
using System.Windows.Interop;
using WisperKit.Core;
using static WisperKit.App.Platform.NativeMethods;

namespace WisperKit.App.Platform;

/// <summary>Écrit le texte dans l'application active : collage (Ctrl+V) ou frappe Unicode.
/// Aucune autorisation n'est nécessaire sous Windows, sauf pour écrire dans une app lancée en administrateur.</summary>
internal sealed class TextInserter : ITextOutput
{
    private static readonly uint ExcludeFromMonitor = RegisterClipboardFormatW("ExcludeClipboardContentFromMonitorProcessing");
    private static readonly uint CanIncludeInHistory = RegisterClipboardFormatW("CanIncludeInClipboardHistory");
    private static readonly uint CanUploadToCloud = RegisterClipboardFormatW("CanUploadToCloudClipboard");

    public DeliveryResult Deliver(string text, bool autoInsert, InsertionMethod method, bool restoreClipboard, SubmitKey? submit)
    {
        var front = ForegroundProcessName();
        DiagnosticLog.Write($"livraison {text.Length} car. → app={front} méthode={method} auto={autoInsert}");

        if (method == InsertionMethod.Type)
        {
            if (!autoInsert) return DeliveryResult.NotInserted;
            _ = TypeAsync(text, front, submit);
            return DeliveryResult.Typed;
        }

        if (!autoInsert || !restoreClipboard)
        {
            // Pas de restauration : la dictée reste dans le presse-papiers, écrite normalement.
            if (!SetClipboardText(text, transient: false))
            {
                DiagnosticLog.Write("presse-papiers indisponible");
                return DeliveryResult.NotInserted;
            }
            if (!autoInsert) return DeliveryResult.ClipboardOnly;
            _ = PasteOnlyAsync(front, submit);
            return DeliveryResult.Pasted;
        }

        // Le rendu différé exige une fenêtre propriétaire sur un fil qui traite les messages : celui de l'UI.
        var ui = System.Windows.Application.Current?.Dispatcher;
        if (ui is null || ui.CheckAccess()) return PasteWithReceipt(text, front, submit);
        return ui.Invoke(() => PasteWithReceipt(text, front, submit));
    }

    private static DeliveryResult PasteWithReceipt(string text, string front, SubmitKey? submit)
    {
        var saved = ClipboardSnapshot.Take();
        var promise = new ClipboardPromise(text);
        if (!promise.Publish(ExcludeFromMonitor, CanIncludeInHistory, CanUploadToCloud))
        {
            promise.Dispose();
            DiagnosticLog.Write("presse-papiers indisponible");
            return DeliveryResult.NotInserted;
        }
        _ = PasteAsync(promise, saved, front, submit);
        return DeliveryResult.Pasted;
    }

    private static async Task PasteOnlyAsync(string front, SubmitKey? submit)
    {
        await WaitForModifiersReleasedAsync();
        var sent = SendPaste();
        DiagnosticLog.Write(sent ? $"Ctrl+V envoyé à {front}" : $"Ctrl+V bloqué ({front} lancé en administrateur ?)");
        if (sent) await PressAsync(submit, 150);
    }

    /// <summary>Colle, attend que l'app cible ait lu la dictée (accusé de lecture), puis remet l'ancien contenu,
    /// sauf si l'utilisateur a copié autre chose entre-temps.</summary>
    private static async Task PasteAsync(ClipboardPromise promise, ClipboardSnapshot? saved, string front, SubmitKey? submit)
    {
        try
        {
            await WaitForModifiersReleasedAsync();
            var sent = SendPaste();
            promise.Receipt.Injected(ClipboardPromise.Now, sent);
            DiagnosticLog.Write(sent ? $"Ctrl+V envoyé à {front}" : $"Ctrl+V bloqué ({front} lancé en administrateur ?)");
            bool? restore;
            while ((restore = promise.Receipt.Evaluate(ClipboardPromise.Now)) is null) await Task.Delay(25);
            var waited = (int)((ClipboardPromise.Now - promise.Receipt.PublishedAt) * 1000);
            DiagnosticLog.Write(promise.Receipt.WasRead
                ? $"dictée lue par l'app cible, presse-papiers restauré après {waited} ms"
                : restore == true ? $"aucune lecture de la dictée, presse-papiers restauré après {waited} ms"
                                  : "presse-papiers modifié entre-temps, pas de restauration");
            // Valider seulement si l'app a bien lu (collé) la dictée.
            if (promise.Receipt.WasRead) await PressAsync(submit, 0);
            if (restore == true) promise.Restore(saved);
        }
        finally
        {
            promise.Dispose();
        }
    }

    /// <summary>Touche de validation après l'insertion.</summary>
    private static async Task PressAsync(SubmitKey? submit, int delayMs)
    {
        if (submit is not { } key) return;
        if (delayMs > 0) await Task.Delay(delayMs);
        var sent = key == SubmitKey.Enter
            ? Send(Key(VK_RETURN, false), Key(VK_RETURN, true))
            : Send(Key(VK_CONTROL, false), Key(VK_RETURN, false), Key(VK_RETURN, true), Key(VK_CONTROL, true));
        DiagnosticLog.Write(sent > 0 ? $"touche de validation envoyée ({key})" : "touche de validation bloquée");
    }

    private static bool SendPaste() =>
        Send(Key(VK_CONTROL, false), Key(VK_V, false), Key(VK_V, true), Key(VK_CONTROL, true)) == 4;

    private static async Task TypeAsync(string text, string front, SubmitKey? submit)
    {
        await WaitForModifiersReleasedAsync();
        var normalized = text.Replace("\r\n", "\n");
        var inputs = new List<INPUT>();
        foreach (var c in normalized)
        {
            if (c == '\n') { inputs.Add(Key(VK_RETURN, false)); inputs.Add(Key(VK_RETURN, true)); }
            else { inputs.Add(Unicode(c, false)); inputs.Add(Unicode(c, true)); }
        }
        uint sent = 0;
        foreach (var batch in inputs.Chunk(64))
        {
            sent += Send(batch);
            await Task.Delay(8);
        }
        DiagnosticLog.Write(sent == inputs.Count ? $"texte tapé dans {front}" : $"frappe bloquée ({front} lancé en administrateur ?)");
        if (sent == inputs.Count) await PressAsync(submit, 50);
    }

    /// <summary>En mode « maintenir », Ctrl/Alt peuvent encore être enfoncés : on attend (1,5 s max)
    /// pour que Ctrl+V ne devienne pas Ctrl+Alt+V.</summary>
    private static async Task WaitForModifiersReleasedAsync()
    {
        for (var i = 0; i < 75 && (IsDown(VK_MENU) || IsDown(VK_SHIFT) || IsDown(VK_LWIN) || IsDown(VK_RWIN) || IsDown(VK_CONTROL)); i++)
            await Task.Delay(20);
    }

    /// <summary>Retour arrière répété (« supprime ça ») : un appui par caractère, un retour à la ligne compte pour un.</summary>
    public void Erase(int characters)
    {
        if (characters <= 0) return;
        _ = Task.Run(async () =>
        {
            await WaitForModifiersReleasedAsync();
            var inputs = Enumerable.Range(0, characters).SelectMany(_ => new[] { Key(VK_BACK, false), Key(VK_BACK, true) }).ToArray();
            foreach (var batch in inputs.Chunk(64))
            {
                Send(batch);
                await Task.Delay(8);
            }
        });
    }

    internal static string ForegroundProcessName()
    {
        try
        {
            GetWindowThreadProcessId(GetForegroundWindow(), out var pid);
            return System.Diagnostics.Process.GetProcessById((int)pid).ProcessName;
        }
        catch { return "?"; }
    }

    internal static bool SetClipboardText(string text, bool transient)
    {
        if (!OpenClipboardWithRetry()) return false;
        try
        {
            EmptyClipboard();
            SetData(CF_UNICODETEXT, System.Text.Encoding.Unicode.GetBytes(text + "\0"));
            if (transient)
            {
                SetData(ExcludeFromMonitor, []);
                SetData(CanIncludeInHistory, BitConverter.GetBytes(0));
                SetData(CanUploadToCloud, BitConverter.GetBytes(0));
            }
            return true;
        }
        finally
        {
            CloseClipboard();
        }
    }

    internal static bool OpenClipboardWithRetry(IntPtr owner = default)
    {
        for (var i = 0; i < 10; i++)
        {
            if (OpenClipboard(owner)) return true;
            Thread.Sleep(20);
        }
        return false;
    }

    internal static void SetData(uint format, byte[] bytes)
    {
        var handle = GlobalAlloc(GMEM_MOVEABLE, (nuint)Math.Max(bytes.Length, 1));
        if (handle == IntPtr.Zero) return;
        var ptr = GlobalLock(handle);
        if (ptr == IntPtr.Zero) { GlobalFree(handle); return; }
        if (bytes.Length > 0) Marshal.Copy(bytes, 0, ptr, bytes.Length);
        GlobalUnlock(handle);
        if (SetClipboardData(format, handle) == IntPtr.Zero) GlobalFree(handle);
    }

    /// <summary>Copie des formats mémoire du presse-papiers (texte, RTF, HTML, images DIB…)
    /// pour les restaurer après le collage.</summary>
    internal sealed class ClipboardSnapshot
    {
        // Formats à base de handles GDI : non copiables tels quels, ignorés.
        private static readonly HashSet<uint> Skipped = [2 /*BITMAP*/, 3 /*METAFILEPICT*/, 9 /*PALETTE*/, 14 /*ENHMETAFILE*/, 15 /*HDROP*/];
        private readonly List<(uint Format, byte[] Data)> _items = [];

        public static ClipboardSnapshot? Take()
        {
            if (!OpenClipboardWithRetry()) return null;
            var snapshot = new ClipboardSnapshot();
            try
            {
                uint format = 0;
                while ((format = EnumClipboardFormats(format)) != 0)
                {
                    if (Skipped.Contains(format)) continue;
                    var handle = GetClipboardData(format);
                    if (handle == IntPtr.Zero) continue;
                    var size = (int)GlobalSize(handle);
                    var ptr = GlobalLock(handle);
                    if (ptr == IntPtr.Zero) continue;
                    var data = new byte[size];
                    Marshal.Copy(ptr, data, 0, size);
                    GlobalUnlock(handle);
                    snapshot._items.Add((format, data));
                }
            }
            finally
            {
                CloseClipboard();
            }
            return snapshot;
        }

        public void Restore(IntPtr owner = default)
        {
            if (!OpenClipboardWithRetry(owner)) return;
            try
            {
                EmptyClipboard();
                foreach (var (format, data) in _items) SetData(format, data);
            }
            finally
            {
                CloseClipboard();
            }
        }
    }

    /// <summary>Fenêtre invisible (message-only) propriétaire du presse-papiers pendant un collage :
    /// le texte est annoncé en rendu différé et fourni à la première lecture (WM_RENDERFORMAT),
    /// qui sert d'accusé de lecture à <see cref="PasteReceipt"/>.</summary>
    private sealed class ClipboardPromise : IDisposable
    {
        private readonly HwndSource _window;
        private readonly byte[] _text;
        private bool _restoring;

        public PasteReceipt Receipt { get; } = new(Now);
        public static double Now => Environment.TickCount64 / 1000.0;

        public ClipboardPromise(string text)
        {
            _text = System.Text.Encoding.Unicode.GetBytes(text + "\0");
            _window = new HwndSource(new HwndSourceParameters("WisperKitClipboard") { ParentWindow = HWND_MESSAGE, WindowStyle = 0 });
            _window.AddHook(WndProc);
        }

        /// <summary>EmptyClipboard fait de notre fenêtre la propriétaire ; SetClipboardData(…, NULL) = rendu différé.
        /// Les marqueurs Win+V / gestionnaires sont des données réelles : ils les lisent sans toucher à la dictée.</summary>
        public bool Publish(uint excludeFromMonitor, uint canIncludeInHistory, uint canUploadToCloud)
        {
            if (!OpenClipboardWithRetry(_window.Handle)) return false;
            try
            {
                EmptyClipboard();
                SetClipboardData(CF_UNICODETEXT, IntPtr.Zero);
                SetData(excludeFromMonitor, []);
                SetData(canIncludeInHistory, BitConverter.GetBytes(0));
                SetData(canUploadToCloud, BitConverter.GetBytes(0));
                return true;
            }
            finally
            {
                CloseClipboard();
            }
        }

        public void Restore(ClipboardSnapshot? saved)
        {
            // Sans copie de l'ancien contenu, la dictée reste : Dispose la fournit (WM_RENDERALLFORMATS).
            if (saved is null) return;
            _restoring = true; // notre propre EmptyClipboard envoie WM_DESTROYCLIPBOARD
            saved.Restore(_window.Handle);
        }

        private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
        {
            switch (msg)
            {
                case WM_RENDERFORMAT when (uint)wParam == CF_UNICODETEXT:
                    // Le système a déjà ouvert le presse-papiers pour le demandeur.
                    SetData(CF_UNICODETEXT, _text);
                    Receipt.Received(Now);
                    handled = true;
                    break;
                case WM_RENDERALLFORMATS:
                    // Fenêtre détruite alors qu'elle possède encore le presse-papiers : on fournit le texte.
                    if (OpenClipboard(hwnd))
                    {
                        if (GetClipboardOwner() == hwnd) SetData(CF_UNICODETEXT, _text);
                        CloseClipboard();
                    }
                    handled = true;
                    break;
                case WM_DESTROYCLIPBOARD:
                    if (!_restoring) Receipt.LostOwnership();
                    handled = true;
                    break;
            }
            return IntPtr.Zero;
        }

        public void Dispose() => _window.Dispose();
    }
}
