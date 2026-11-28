using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Shapes;

namespace WisperKit.App.UI;

/// <summary>Palette et composants partagés (mêmes valeurs que la version macOS).</summary>
internal static class Theme
{
    public static readonly Color BackgroundColor = Colors.Black;
    public static readonly SolidColorBrush Background = Freeze(new SolidColorBrush(BackgroundColor));
    public static readonly SolidColorBrush Selection = Brush(0x21, 0x21, 0x21);
    public static readonly SolidColorBrush Stroke = Brush(0x2A, 0x2A, 0x2A);
    public static readonly SolidColorBrush Pill = Brush(0x2A, 0x2A, 0x2A);
    public static readonly SolidColorBrush Popover = Brush(0x2B, 0x2B, 0x2B);
    public static readonly SolidColorBrush PopoverStroke = Brush(0x3A, 0x3A, 0x3A);
    public static readonly SolidColorBrush Text = Brush(0xEC, 0xEC, 0xEC);
    public static readonly SolidColorBrush Secondary = Brush(0x9B, 0x9B, 0x9B);
    public static readonly Color BlueColor = Color.FromRgb(0x2F, 0x7C, 0xF6);
    public static readonly SolidColorBrush Blue = Freeze(new SolidColorBrush(BlueColor));
    public static readonly SolidColorBrush Green = Brush(0x4C, 0xD9, 0x64);
    public static readonly SolidColorBrush Danger = Brush(0xFF, 0x6B, 0x6B);
    public static readonly SolidColorBrush DangerFill = Brush(0x3A, 0x17, 0x17);
    public static readonly SolidColorBrush Red = Brush(0xFF, 0x45, 0x3A);
    public static readonly FontFamily Font = new("Segoe UI Variable Text, Segoe UI");
    public static readonly FontFamily Icons = new("Segoe Fluent Icons, Segoe MDL2 Assets");

    // Boutons et menus : fond noir translucide + contour blanc (plus de pilule grise).
    public static readonly SolidColorBrush ButtonFill = Argb(0x8C, 0x00, 0x00, 0x00);
    public static readonly SolidColorBrush ButtonStroke = Argb(0xD9, 0xFF, 0xFF, 0xFF);
    public static readonly SolidColorBrush ButtonStrokeHover = Argb(0xFF, 0xFF, 0xFF, 0xFF);
    public static readonly SolidColorBrush ButtonHover = Argb(0x1A, 0xFF, 0xFF, 0xFF);
    public static readonly SolidColorBrush ButtonPressed = Argb(0x2E, 0xFF, 0xFF, 0xFF);
    public static readonly SolidColorBrush MenuFill = Argb(0xEB, 0x0A, 0x0A, 0x0A);
    public static readonly SolidColorBrush MenuStroke = Argb(0x8C, 0xFF, 0xFF, 0xFF);
    public static readonly SolidColorBrush MenuHover = Argb(0x1F, 0xFF, 0xFF, 0xFF);
    public static readonly SolidColorBrush MenuSeparator = Argb(0x26, 0xFF, 0xFF, 0xFF);

    private static SolidColorBrush Brush(byte r, byte g, byte b) => Freeze(new SolidColorBrush(Color.FromRgb(r, g, b)));
    private static SolidColorBrush Argb(byte a, byte r, byte g, byte b) => Freeze(new SolidColorBrush(Color.FromArgb(a, r, g, b)));
    private static T Freeze<T>(T f) where T : Freezable { f.Freeze(); return f; }

    public static TextBlock Label(string text, double size = 13, Brush? color = null, FontWeight? weight = null) => new()
    {
        Text = text,
        FontSize = size,
        FontFamily = Font,
        Foreground = color ?? Text,
        FontWeight = weight ?? FontWeights.Normal,
        TextWrapping = TextWrapping.Wrap,
    };

    /// <summary>Glyphe Segoe Fluent Icons (ex. "" micro).</summary>
    public static TextBlock Icon(string glyph, double size = 15, Brush? color = null) => new()
    {
        Text = glyph,
        FontFamily = Icons,
        FontSize = size,
        Foreground = color ?? Text,
        VerticalAlignment = VerticalAlignment.Center,
    };

    public static TextBlock SectionTitle(string text)
    {
        var t = Label(text, 13, weight: FontWeights.SemiBold);
        t.Margin = new Thickness(0, 4, 0, 8);
        return t;
    }

    /// <summary>Carte à bord fin contenant des lignes séparées par un filet.</summary>
    public static Border Card(params UIElement?[] rows)
    {
        var stack = new StackPanel();
        var visible = rows.Where(r => r is not null).ToList();
        for (var i = 0; i < visible.Count; i++)
        {
            stack.Children.Add(visible[i]!);
            if (i < visible.Count - 1) stack.Children.Add(new Rectangle { Height = 1, Fill = Stroke });
        }
        return new Border
        {
            BorderBrush = Stroke,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(14),
            Padding = new Thickness(16, 0, 16, 0),
            Child = stack,
            Margin = new Thickness(0, 0, 0, 18),
        };
    }

    /// <summary>Ligne « titre + description grise » avec un contrôle aligné à droite.</summary>
    public static Grid Row(string title, string? description, UIElement trailing, string? badge = null)
    {
        var grid = new Grid { Margin = new Thickness(0, 12, 0, 12) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var texts = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 16, 0) };
        var titleLine = new StackPanel { Orientation = Orientation.Horizontal };
        titleLine.Children.Add(Label(title));
        if (badge is not null)
        {
            var b = Label(badge, 11, Blue);
            b.Margin = new Thickness(6, 1, 0, 0);
            titleLine.Children.Add(b);
        }
        texts.Children.Add(titleLine);
        if (description is not null)
        {
            var d = Label(description, 11.5, Secondary);
            d.Margin = new Thickness(0, 3, 0, 0);
            texts.Children.Add(d);
        }
        grid.Children.Add(texts);
        if (trailing is FrameworkElement fe) fe.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(trailing, 1);
        grid.Children.Add(trailing);
        return grid;
    }

    /// <summary>Bouton en pilule : contour blanc sur fond noir translucide.
    /// <paramref name="fill"/> sert de couleur d'accent (contour + teinte), ex. Theme.Blue pour l'action principale.</summary>
    public static Button PillButton(string text, Action onClick, Brush? foreground = null, Brush? fill = null, string? glyph = null)
    {
        var content = new StackPanel { Orientation = Orientation.Horizontal };
        if (glyph is not null)
        {
            var g = Icon(glyph, 11, foreground ?? Text);
            g.Margin = new Thickness(0, 0, 7, 0);
            content.Children.Add(g);
        }
        content.Children.Add(PillLabel(text, foreground ?? Text));
        var button = new Button { Content = content, Cursor = Cursors.Hand, Template = PillTemplate(fill) };
        button.Click += (_, _) => onClick();
        return button;
    }

    /// <summary>Menu déroulant en pilule (libellé + chevron), avec coche à droite de l'option choisie.</summary>
    public static Button PillMenu<T>(T selection, IReadOnlyList<(T Value, string Label)> options, Action<T> onSelect)
    {
        var current = options.FirstOrDefault(o => Equals(o.Value, selection)).Label ?? "";
        var content = new StackPanel { Orientation = Orientation.Horizontal };
        content.Children.Add(PillLabel(current, Text));
        var chevron = Icon("", 10, Text);
        chevron.Margin = new Thickness(9, 2, 0, 0);
        content.Children.Add(chevron);
        var button = new Button { Content = content, Cursor = Cursors.Hand, Template = PillTemplate(null) };
        var menu = DropdownMenu(selection, options, onSelect);
        menu.PlacementTarget = button;
        button.Click += (_, _) =>
        {
            // Largeur fixe + bord droit aligné sur le bouton : le menu s'ouvre vers la gauche, dans la fenêtre.
            // (8 px = marge de l'ombre dans MenuTemplate.)
            // Largeur = celle du texte le plus long (au moins celle du bouton) : pas de grand vide avant la coche.
            menu.ApplyTemplate();
            menu.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            menu.Width = Math.Max(menu.DesiredSize.Width, button.ActualWidth + 16);
            menu.HorizontalOffset = button.ActualWidth - menu.Width + 8;
            menu.IsOpen = true;
        };
        return button;
    }

    /// <summary>Liste déroulante (contour blanc, fond noir translucide, coche à droite).</summary>
    public static ContextMenu DropdownMenu<T>(T selection, IReadOnlyList<(T Value, string Label)> options, Action<T> onSelect)
    {
        var menu = new ContextMenu
        {
            Template = MenuTemplate,
            FontFamily = Font,
            Placement = PlacementMode.Bottom,
            VerticalOffset = 2,
            HasDropShadow = false,
        };
        foreach (var (value, label) in options)
        {
            var item = new MenuItem { Header = label, IsChecked = Equals(value, selection), Template = MenuItemTemplate };
            item.Click += (_, _) => onSelect(value);
            menu.Items.Add(item);
        }
        return menu;
    }

    private static TextBlock PillLabel(string text, Brush color)
    {
        var t = Label(text, 13, color, FontWeights.Medium);
        t.TextWrapping = TextWrapping.NoWrap;
        return t;
    }

    private static string Hex(Brush b) => ((SolidColorBrush)b).Color.ToString();

    private static ControlTemplate PillTemplate(Brush? accent)
    {
        // Variante accent : contour de la couleur d'accent + légère teinte du fond.
        var stroke = accent is null ? Hex(ButtonStroke) : Hex(accent);
        var strokeHover = accent is null ? Hex(ButtonStrokeHover) : Hex(accent);
        var fill = Hex(ButtonFill);
        var hover = Hex(ButtonHover);
        var pressed = Hex(ButtonPressed);
        if (accent is SolidColorBrush a)
        {
            fill = Color.FromArgb(0x33, a.Color.R, a.Color.G, a.Color.B).ToString();
            hover = Color.FromArgb(0x4D, a.Color.R, a.Color.G, a.Color.B).ToString();
            pressed = Color.FromArgb(0x66, a.Color.R, a.Color.G, a.Color.B).ToString();
        }
        return (ControlTemplate)XamlReader.Parse($$"""
            <ControlTemplate TargetType="Button"
                xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
                xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
              <Border x:Name="bd" Background="{{fill}}" BorderBrush="{{stroke}}" BorderThickness="1"
                      Height="34" CornerRadius="17" Padding="15,0,15,0" SnapsToDevicePixels="True">
                <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Border>
              <ControlTemplate.Triggers>
                <Trigger Property="IsMouseOver" Value="True">
                  <Setter TargetName="bd" Property="Background" Value="{{hover}}"/>
                  <Setter TargetName="bd" Property="BorderBrush" Value="{{strokeHover}}"/>
                </Trigger>
                <Trigger Property="IsPressed" Value="True">
                  <Setter TargetName="bd" Property="Background" Value="{{pressed}}"/>
                </Trigger>
                <Trigger Property="IsKeyboardFocused" Value="True">
                  <Setter TargetName="bd" Property="BorderBrush" Value="{{strokeHover}}"/>
                </Trigger>
                <Trigger Property="IsEnabled" Value="False">
                  <Setter TargetName="bd" Property="Opacity" Value="0.4"/>
                </Trigger>
              </ControlTemplate.Triggers>
            </ControlTemplate>
            """);
    }

    private static readonly ControlTemplate MenuTemplate = (ControlTemplate)XamlReader.Parse($$"""
        <ControlTemplate TargetType="ContextMenu"
            xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
            xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
          <Border Margin="8,6,8,14" Background="{{Hex(MenuFill)}}" BorderBrush="{{Hex(MenuStroke)}}" BorderThickness="1"
                  CornerRadius="16" Padding="6" SnapsToDevicePixels="True">
            <Border.Effect>
              <DropShadowEffect BlurRadius="18" ShadowDepth="4" Direction="270" Opacity="0.55" Color="Black"/>
            </Border.Effect>
            <ItemsPresenter KeyboardNavigation.DirectionalNavigation="Cycle"/>
          </Border>
        </ControlTemplate>
        """);

    private static readonly ControlTemplate MenuItemTemplate = (ControlTemplate)XamlReader.Parse($$"""
        <ControlTemplate TargetType="MenuItem"
            xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
            xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml">
          <Border x:Name="bd" Background="Transparent" CornerRadius="10" Padding="14,9,12,9" Cursor="Hand">
            <Grid>
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="Auto"/>
              </Grid.ColumnDefinitions>
              <ContentPresenter ContentSource="Header" VerticalAlignment="Center"
                                TextElement.Foreground="{{Hex(Text)}}" TextElement.FontSize="13.5"/>
              <TextBlock x:Name="check" Grid.Column="1" Text="&#xE73E;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets"
                         FontSize="12" Foreground="{{Hex(Text)}}" Margin="16,0,0,0" VerticalAlignment="Center"
                         Visibility="Hidden"/>
            </Grid>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="check" Property="Visibility" Value="Visible"/>
            </Trigger>
            <Trigger Property="IsHighlighted" Value="True">
              <Setter TargetName="bd" Property="Background" Value="{{Hex(MenuHover)}}"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate>
        """);
}

/// <summary>Interrupteur bleu dessiné à la main (identique au style macOS des maquettes).</summary>
internal sealed class Switch : FrameworkElement
{
    private bool _isOn;
    public event Action<bool>? Toggled;

    public Switch(bool isOn, Action<bool> onToggle)
    {
        _isOn = isOn;
        Toggled += onToggle;
        Width = 36;
        Height = 20;
        Cursor = Cursors.Hand;
        Focusable = true;
    }

    public bool IsOn
    {
        get => _isOn;
        set { _isOn = value; InvalidateVisual(); }
    }

    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e)
    {
        IsOn = !IsOn;
        Toggled?.Invoke(IsOn);
        e.Handled = true;
    }

    protected override void OnRender(DrawingContext dc)
    {
        var track = _isOn ? Theme.Blue : new SolidColorBrush(Color.FromRgb(0x3A, 0x3A, 0x3A));
        dc.DrawRoundedRectangle(track, null, new Rect(0, 0, 36, 20), 10, 10);
        dc.DrawEllipse(Brushes.White, null, new Point(_isOn ? 26 : 10, 10), 8, 8);
    }
}
