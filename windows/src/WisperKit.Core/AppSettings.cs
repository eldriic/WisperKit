using System.Text.Json;
using System.Text.Json.Serialization;

namespace WisperKit.Core;

public enum TriggerMode { Toggle, Hold }

/// <summary>Réglages persistés dans %APPDATA%\WisperKit\settings.json (mêmes que la version macOS).</summary>
public sealed class AppSettings
{
    public string ModelId { get; set; } = WhisperModel.Default.Id;
    /// <summary>"auto" par défaut : le texte sort dans la langue parlée.</summary>
    public string DictationLanguage { get; set; } = "auto";
    public bool TranslateToEnglish { get; set; }
    public string InterfaceLanguage { get; set; } = "en";
    public bool AutoInsert { get; set; } = true;
    public bool NeverUseClipboard { get; set; }
    public bool RestoreClipboard { get; set; } = true;
    public bool Sounds { get; set; } = true;
    public bool ShowIndicator { get; set; } = true;
    public TriggerMode Mode { get; set; } = TriggerMode.Toggle;
    public bool EscapeCancels { get; set; } = true;
    /// <summary>Vocabulaire personnel, une entrée par ligne (voir <see cref="Core.Vocabulary"/>).</summary>
    public string Vocabulary { get; set; } = "";
    public bool VoiceCommands { get; set; } = true;
    public bool LivePreview { get; set; } = true;
    /// <summary>Réglages par app (nom de processus).</summary>
    public List<AppProfile> Profiles { get; set; } = [];
    /// <summary>Nom du micro (WaveIn) ; null = micro par défaut de Windows.</summary>
    public string? Microphone { get; set; }
    /// <summary>Raccourci au format « Ctrl+Alt+D ».</summary>
    public string Shortcut { get; set; } = "Ctrl+Alt+D";
    public bool Onboarded { get; set; }
    /// <summary>Carte graphique via Vulkan (Windows). Coupé automatiquement après un plantage du pilote.</summary>
    public bool UseGpu { get; set; } = true;
    /// <summary>Vérification quotidienne des mises à jour (seule requête réseau hors modèles).</summary>
    public bool CheckForUpdates { get; set; } = true;
    public DateTimeOffset? LastUpdateCheck { get; set; }
    /// <summary>Dernière version signalée par une notification (une seule par version).</summary>
    public string? NotifiedUpdateVersion { get; set; }

    private static readonly JsonSerializerOptions Json = new()
    {
        WriteIndented = true,
        Converters = { new JsonStringEnumConverter() },
    };

    public static string DefaultPath { get; } = Path.Combine(AppPaths.RoamingData, "settings.json");

    public static AppSettings Load(string? path = null)
    {
        path ??= DefaultPath;
        try
        {
            if (File.Exists(path))
                return JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(path), Json) ?? new AppSettings();
        }
        catch (Exception e)
        {
            DiagnosticLog.Write($"réglages illisibles, valeurs par défaut : {e.Message}");
        }
        return new AppSettings();
    }

    public void Save(string? path = null)
    {
        path ??= DefaultPath;
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var tmp = path + ".tmp";
        File.WriteAllText(tmp, JsonSerializer.Serialize(this, Json));
        File.Move(tmp, path, overwrite: true);
    }
}
