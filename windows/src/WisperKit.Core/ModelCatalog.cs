namespace WisperKit.Core;

/// <summary>Moteur d'inférence d'un modèle.</summary>
public enum ModelEngine
{
    /// <summary>whisper.cpp (Whisper.net), un fichier ggml.</summary>
    Whisper,
    /// <summary>sherpa-onnx : Parakeet TDT, un dossier de fichiers ONNX.</summary>
    Parakeet,
    /// <summary>sherpa-onnx : Cohere Transcribe 2.0 Nano, un dossier de fichiers ONNX.</summary>
    Cohere,
    /// <summary>sherpa-onnx : NVIDIA Canary 180M Flash, un dossier de fichiers ONNX.</summary>
    Canary,
}

/// <summary>Fichier d'un modèle en plusieurs parties, avec sa taille (pour la progression).</summary>
public sealed record ModelFile(string Name, long Bytes);

/// <summary>Modèles proposés dans les réglages.</summary>
/// <param name="FileName">Fichier ggml (Whisper) ou nom du dossier local (modèles sherpa-onnx).</param>
public sealed record WhisperModel(string Id, string Title, string Detail, string Size, string FileName)
{
    private const string Base = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/";

    public ModelEngine Engine { get; init; } = ModelEngine.Whisper;

    /// <summary>Fichiers à télécharger dans le dossier du modèle (sherpa-onnx) ; vide pour Whisper.</summary>
    public IReadOnlyList<ModelFile> Files { get; init; } = [];

    /// <summary>Adresse des <see cref="Files"/>, à une révision figée du dépôt : les fichiers téléchargés
    /// sont toujours ceux qui ont été testés.</summary>
    public string FilesBase { get; init; } = "";

    /// <summary>Whisper et Canary savent traduire vers l'anglais ; Parakeet et Cohere transcrivent toujours
    /// dans la langue parlée.</summary>
    public bool CanTranslate => Engine is ModelEngine.Whisper or ModelEngine.Canary;

    /// <summary>Langues d'un modèle qui ne détecte pas la langue parlée (Canary, et Cohere dans sherpa-onnx) :
    /// il faut lui en imposer une, voir <see cref="ExplicitLanguage"/>. Null = le modèle détecte la langue.</summary>
    public IReadOnlyList<string>? ExplicitLanguages { get; init; }

    public Uri Url => new(Base + FileName);

    public Uri UrlFor(ModelFile file) => new(FilesBase + file.Name);

    // Les textes « Detail » reprennent ceux de la version macOS (traductions partagées).
    public static readonly WhisperModel Turbo = new("large-v3-turbo-q5_0", "large-v3-turbo",
        "Best accuracy / speed trade-off", "550 MB", "ggml-large-v3-turbo-q5_0.bin");
    public static readonly WhisperModel Large = new("large-v3-q5_0", "large-v3",
        "Most accurate, slower", "1.1 GB", "ggml-large-v3-q5_0.bin");
    public static readonly WhisperModel Small = new("small", "small",
        "Fast, less accurate on jargon", "470 MB", "ggml-small.bin");
    public static readonly WhisperModel BaseModel = new("base", "base",
        "Very fast, for testing", "140 MB", "ggml-base.bin");
    /// <summary>NVIDIA Parakeet TDT 0.6B v3 (int8, export sherpa-onnx), 25 langues européennes, pas de traduction.
    /// macOS utilise Parakeet Ultra (même architecture réentraînée), qui n'existe pas en export ONNX officiel.</summary>
    public static readonly WhisperModel Parakeet = new("parakeet-v3-int8", "Parakeet",
        "Fastest, 25 European languages, no translation", "670 MB", "parakeet-tdt-0.6b-v3-int8")
    {
        Engine = ModelEngine.Parakeet,
        FilesBase = "https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-v3-int8/resolve/ed5d745623472f97cfc2e6c2916ee248798fc5a8/",
        Files =
        [
            new("encoder.int8.onnx", 652_282_294),
            new("decoder.int8.onnx", 11_845_274),
            new("joiner.int8.onnx", 6_355_277),
            new("tokens.txt", 93_939),
        ],
    };

    /// <summary>Cohere Transcribe 2.0 Nano (int4), même modèle que macOS. Il n'y a pas d'export sherpa-onnx
    /// officiel : celui-ci vient de la communauté (choppli, Apache 2.0), corrigé pour l'ONNX Runtime 1.28
    /// de sherpa-onnx 2.0.x. Dans sherpa-onnx la langue est obligatoire.</summary>
    public static readonly WhisperModel Cohere = new("cohere-transcribe-2.0-nano-int4", "Cohere Transcribe",
        "Very accurate, 14 languages, no translation", "690 MB", "cohere-transcribe-2.0-nano-int4")
    {
        Engine = ModelEngine.Cohere,
        FilesBase = "https://huggingface.co/choppli/choppli-cohere-transcribe-2-nano-sherpa/resolve/9a7bd0840fd99dc24dd6191544b72938b94448f1/",
        Files =
        [
            new("encoder.onnx", 378_953),
            new("encoder.onnx.data", 375_134_208),
            new("decoder.onnx", 362_820),
            new("decoder.onnx.data", 311_586_816),
            new("tokens.txt", 207_432),
        ],
        ExplicitLanguages = ["en", "fr", "de", "es", "it", "pt", "nl", "pl", "el", "ar", "ja", "zh", "vi", "ko"],
    };

    /// <summary>NVIDIA Canary 180M Flash (int8, export sherpa-onnx), traduit vers l'anglais.
    /// macOS utilise Canary 1B v2 (25 langues), qui n'existe pas en export sherpa-onnx.</summary>
    public static readonly WhisperModel Canary = new("canary-180m-flash-int8", "Canary",
        "English, Spanish, German, French; translates to English", "210 MB", "canary-180m-flash-int8")
    {
        Engine = ModelEngine.Canary,
        FilesBase = "https://huggingface.co/csukuangfj/sherpa-onnx-nemo-canary-180m-flash-en-es-de-fr-int8/resolve/9077164e0d3dd1d5353743e89ceaa1d3a770838c/",
        Files =
        [
            new("encoder.int8.onnx", 132_678_643),
            new("decoder.int8.onnx", 74_437_848),
            new("tokens.txt", 53_555),
        ],
        ExplicitLanguages = ["en", "es", "de", "fr"],
    };

    public static IReadOnlyList<WhisperModel> All { get; } = [Parakeet, Cohere, Canary, Turbo, Large, Small, BaseModel];
    public static WhisperModel Default => Parakeet;

    public static WhisperModel Named(string? id) => All.FirstOrDefault(m => m.Id == id) ?? Default;
}

/// <summary>Stockage local des modèles : %LOCALAPPDATA%\WisperKit\Models.</summary>
public sealed class ModelStore(string directory, HttpClient? http = null)
{
    public static ModelStore Default { get; } = new(Path.Combine(AppPaths.LocalData, "Models"));

    private static readonly HttpClient SharedHttp = CreateClient();
    private readonly HttpClient? _http = http;
    // Résolu à l'usage, pas à la construction : Default est initialisé avant SharedHttp
    // (ordre du fichier), il recevait donc un client null et aucun téléchargement n'aboutissait.
    internal HttpClient Http => _http ?? SharedHttp;
    private readonly object _lock = new();
    /// <summary>Téléchargements en cours, partagés : la page Modèle et le chargement du modèle actif
    /// peuvent demander le même fichier en même temps sans se disputer le .part.</summary>
    private readonly Dictionary<string, Download> _inflight = [];

    public string Directory { get; } = directory;

    /// <summary>Fichier ggml (Whisper) ou dossier (Parakeet) du modèle.</summary>
    public string PathFor(WhisperModel model) => Path.Combine(Directory, model.FileName);

    /// <summary>Le fichier ou dossier final n'existe qu'une fois le téléchargement terminé
    /// (écriture dans un .part puis renommage) : un téléchargement interrompu n'est jamais pris pour un modèle installé.</summary>
    public bool IsInstalled(WhisperModel model) =>
        model.Engine == ModelEngine.Whisper ? File.Exists(PathFor(model)) : System.IO.Directory.Exists(PathFor(model));

    public void Remove(WhisperModel model)
    {
        var path = PathFor(model);
        if (File.Exists(path)) File.Delete(path);
        if (System.IO.Directory.Exists(path)) System.IO.Directory.Delete(path, recursive: true);
    }

    public long DiskUsage() =>
        System.IO.Directory.Exists(Directory)
            ? new DirectoryInfo(Directory).EnumerateFiles("*", SearchOption.AllDirectories).Sum(f => f.Length)
            : 0;

    /// <summary>Télécharge le modèle si besoin (progression 0…1) et renvoie son chemin.
    /// Un appel pendant un téléchargement du même modèle s'y joint au lieu d'en lancer un second.
    /// L'annulation n'abandonne que l'attente de cet appelant.</summary>
    public async Task<string> EnsureAsync(WhisperModel model, IProgress<double>? progress = null,
                                          CancellationToken cancellationToken = default)
    {
        var target = PathFor(model);
        if (IsInstalled(model)) return target;
        Download download;
        lock (_lock)
        {
            if (!_inflight.TryGetValue(model.Id, out download!))
            {
                download = new Download();
                _inflight[model.Id] = download;
                download.Task = Task.Run(async () =>
                {
                    try { return await DownloadAsync(model, download.Report); }
                    finally { lock (_lock) _inflight.Remove(model.Id); }
                });
            }
        }
        Action<double>? handler = progress is null ? null : progress.Report;
        if (handler is not null) download.Progress += handler;
        try
        {
            return await download.Task.WaitAsync(cancellationToken);
        }
        finally
        {
            if (handler is not null) download.Progress -= handler;
        }
    }

    private sealed class Download
    {
        public Task<string> Task = null!;
        public event Action<double>? Progress;
        public void Report(double fraction) => Progress?.Invoke(fraction);
    }

    private async Task<string> DownloadAsync(WhisperModel model, Action<double> progress)
    {
        var target = PathFor(model);
        if (IsInstalled(model)) return target;
        System.IO.Directory.CreateDirectory(Directory);
        var part = target + ".part";

        if (model.Engine == ModelEngine.Whisper)
        {
            try
            {
                await DownloadFileAsync(model.Url, part, progress);
                File.Move(part, target, overwrite: true);
            }
            catch
            {
                try { File.Delete(part); } catch { }
                throw;
            }
        }
        else
        {
            // Plusieurs fichiers : tout va dans un dossier .part, renommé seulement quand tout est complet.
            try
            {
                if (System.IO.Directory.Exists(part)) System.IO.Directory.Delete(part, recursive: true);
                System.IO.Directory.CreateDirectory(part);
                double total = model.Files.Sum(f => f.Bytes), before = 0;
                foreach (var file in model.Files)
                {
                    var start = before;
                    await DownloadFileAsync(model.UrlFor(file), Path.Combine(part, file.Name),
                                            f => progress((start + f * file.Bytes) / total));
                    before += file.Bytes;
                }
                System.IO.Directory.Move(part, target);
            }
            catch
            {
                try { System.IO.Directory.Delete(part, recursive: true); } catch { }
                throw;
            }
        }
        progress(1);
        return target;
    }

    /// <summary>Télécharge une URL dans <paramref name="path"/> (progression 0…1 du fichier) ;
    /// lève une exception si le fichier est tronqué.</summary>
    private async Task DownloadFileAsync(Uri url, string path, Action<double> progress)
    {
        var cancellationToken = CancellationToken.None;
        using var response = await Http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, cancellationToken);
        response.EnsureSuccessStatusCode();
        var total = response.Content.Headers.ContentLength;
        long done = 0;
        await using (var source = await response.Content.ReadAsStreamAsync(cancellationToken))
        await using (var file = File.Create(path))
        {
            var buffer = new byte[1 << 16];
            int read;
            var lastReport = 0.0;
            while ((read = await source.ReadAsync(buffer, cancellationToken)) > 0)
            {
                await file.WriteAsync(buffer.AsMemory(0, read), cancellationToken);
                done += read;
                if (total is > 0)
                {
                    var fraction = (double)done / total.Value;
                    if (fraction - lastReport >= 0.005) { progress(fraction); lastReport = fraction; }
                }
            }
        }
        // Connexion coupée en cours de route : le flux se termine sans erreur mais le fichier est tronqué.
        // Il ne doit jamais devenir un modèle « installé » (illisible, et impossible à retélécharger).
        if (done == 0 || (total is > 0 && done != total.Value))
            throw new IOException($"Incomplete download ({done} of {total?.ToString() ?? "?"} bytes).");
    }

    private static HttpClient CreateClient()
    {
        var client = new HttpClient { Timeout = Timeout.InfiniteTimeSpan };
        client.DefaultRequestHeaders.UserAgent.ParseAdd("WisperKit");
        return client;
    }
}

public static class AppPaths
{
    /// <summary>%LOCALAPPDATA%\WisperKit (modèles, journaux).</summary>
    public static string LocalData { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "WisperKit");

    /// <summary>%APPDATA%\WisperKit (réglages).</summary>
    public static string RoamingData { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "WisperKit");
}
