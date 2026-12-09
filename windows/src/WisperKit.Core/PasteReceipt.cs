namespace WisperKit.Core;

/// <summary>Collage « avec accusé de lecture » : la dictée est publiée dans le presse-papiers en rendu différé,
/// fournie seulement quand une app la lit (WM_RENDERFORMAT). Cette lecture prouve que l'app cible a collé ;
/// l'ancien contenu n'est restauré qu'ensuite, au lieu d'après un délai fixe qui peut être trop court sur une app
/// chargée. Ce type ne contient que la décision (pure, testée). Même règle que PasteReceipt.swift.</summary>
public sealed class PasteReceipt(double publishedAt)
{
    /// <summary>Délai de calme après la dernière lecture (certaines apps lisent plusieurs fois).</summary>
    public const double QuietPeriod = 0.2;
    /// <summary>Au-delà, on restaure quoi qu'il arrive (aucune app n'a lu).</summary>
    public const double Timeout = 8;
    /// <summary>Raccourci de collage non envoyé : aucune lecture légitime ne viendra.</summary>
    public const double FailedInjectionTimeout = 0.5;

    public double PublishedAt { get; } = publishedAt;
    public double? InjectedAt { get; private set; }
    public bool InjectionFailed { get; private set; }
    public double? LastReceipt { get; private set; }
    /// <summary>Quelqu'un d'autre a écrit dans le presse-papiers : sa copie l'emporte, on ne restaure pas.</summary>
    public bool OwnershipLost { get; private set; }
    public bool WasRead => LastReceipt is not null;

    public void Injected(double at, bool succeeded = true)
    {
        InjectedAt = at;
        InjectionFailed = !succeeded;
    }

    /// <summary>Une app a lu la dictée. Les lectures d'avant le raccourci ne comptent pas : c'est un
    /// gestionnaire de presse-papiers qui réagit au changement, pas l'app cible.</summary>
    public void Received(double at)
    {
        if (InjectedAt is { } injected && at >= injected) LastReceipt = at;
    }

    public void LostOwnership() => OwnershipLost = true;

    /// <summary>null = continuer d'attendre ; sinon fin de l'attente, true = restaurer l'ancien contenu.</summary>
    public bool? Evaluate(double now)
    {
        if (OwnershipLost) return false;
        if (InjectionFailed && now - (InjectedAt ?? PublishedAt) >= FailedInjectionTimeout) return true;
        if (LastReceipt is { } last && now - last >= QuietPeriod) return true;
        if (now - PublishedAt >= Timeout) return true;
        return null;
    }
}
