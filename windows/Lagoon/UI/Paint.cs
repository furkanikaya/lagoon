using System;
using System.Collections.Generic;
using System.Globalization;
using System.Windows;
using System.Windows.Media;
using Lagoon.Core;

namespace Lagoon.UI;

/// <summary>Colors, text and the small drawn symbols.</summary>
internal static class Paint
{
    public static readonly Color Orange = Color.FromRgb(0xE5, 0x82, 0x5C);
    public static readonly Color Yellow = Color.FromRgb(0xFF, 0xC8, 0x42);
    public static readonly Color Green = Color.FromRgb(0x58, 0xDB, 0x7E);
    public static readonly Color Red = Color.FromRgb(0xFF, 0x6B, 0x62);
    public static readonly Color Pink = Color.FromRgb(0xFF, 0x3D, 0xA8);
    public static readonly Color Glint = Color.FromRgb(0xFF, 0xE0, 0xCC);

    private static readonly FontFamily Family = new("Segoe UI Variable Text, Segoe UI");
    private static readonly Dictionary<Color, SolidColorBrush> Brushes = new();

    public static Color White(double opacity) => Alpha(Colors.White, opacity);

    public static Color Alpha(Color c, double opacity) =>
        Color.FromArgb((byte)Math.Round(255 * Math.Clamp(opacity, 0, 1)), c.R, c.G, c.B);

    public static Color Mix(Color a, Color b, double t)
    {
        t = Math.Clamp(t, 0, 1);
        byte Channel(byte x, byte y) => (byte)Math.Round(x + (y - x) * t);
        return Color.FromArgb(Channel(a.A, b.A), Channel(a.R, b.R), Channel(a.G, b.G), Channel(a.B, b.B));
    }

    public static SolidColorBrush Fill(Color c)
    {
        if (Brushes.TryGetValue(c, out var known)) return known;
        if (Brushes.Count > 500) Brushes.Clear(); // animated colors would pile up
        var brush = new SolidColorBrush(c);
        brush.Freeze();
        return Brushes[c] = brush;
    }

    public static Pen Line(Brush brush, double width, bool round = true)
    {
        var cap = round ? PenLineCap.Round : PenLineCap.Flat;
        var pen = new Pen(brush, width) { StartLineCap = cap, EndLineCap = cap, LineJoin = PenLineJoin.Round };
        pen.Freeze();
        return pen;
    }

    /// <summary>Left-to-right gradient between two x positions.</summary>
    public static LinearGradientBrush Across(double from, double to, params (Color Color, double At)[] stops)
    {
        var brush = new LinearGradientBrush
        {
            MappingMode = BrushMappingMode.Absolute,
            StartPoint = new Point(from, 0),
            EndPoint = new Point(to, 0),
        };
        foreach (var (color, at) in stops) brush.GradientStops.Add(new GradientStop(color, at));
        brush.Freeze();
        return brush;
    }

    public static FormattedText Text(string text, double size, FontWeight weight, Color color, double dpi,
        double maxWidth = double.PositiveInfinity, bool italic = false)
    {
        var face = new Typeface(Family, italic ? FontStyles.Italic : FontStyles.Normal, weight, FontStretches.Normal);
        var ft = new FormattedText(text.ReplaceLineEndings(" "), CultureInfo.InvariantCulture, FlowDirection.LeftToRight,
            face, size, Fill(color), dpi);
        if (!double.IsPositiveInfinity(maxWidth))
        {
            ft.MaxTextWidth = Math.Max(1, maxWidth);
            ft.MaxLineCount = 1;
            ft.Trimming = TextTrimming.CharacterEllipsis;
        }
        return ft;
    }

    /// <summary>Draws text centered on a line at <paramref name="y"/>.</summary>
    public static void TextAt(DrawingContext dc, FormattedText text, double x, double y) =>
        dc.DrawText(text, new Point(x, y - text.Height / 2));

    public static void TextRight(DrawingContext dc, FormattedText text, double right, double y) =>
        TextAt(dc, text, right - text.WidthIncludingTrailingWhitespace, y);

    public static void ClaudeMark(DrawingContext dc, Point c, double size, bool dim, double degrees)
    {
        var pen = Line(Fill(dim ? White(0.35) : Orange), size * 0.19);
        for (var i = 0; i < 3; i++)
        {
            var angle = (90 + i * 60 + degrees) * Math.PI / 180;
            var arm = new Vector(Math.Cos(angle), Math.Sin(angle)) * size * 0.42;
            dc.DrawLine(pen, c - arm, c + arm);
        }
    }

    public static void Status(DrawingContext dc, SessionStatus status, Point c, double size, double time, bool still, double dpi)
    {
        var r = size / 2;
        switch (status)
        {
            case SessionStatus.Working:
                for (var i = 0; i < 3; i++)
                {
                    var beat = still ? 0.7 - 0.2 * Math.Abs(i - 1) : 0.35 + 0.65 * (Math.Sin(time * 5.2 + i * 1.3) + 1) / 2;
                    var h = size * 0.95 * beat;
                    var w = size * 0.2;
                    var x = c.X + (i - 1) * size * 0.34 - w / 2;
                    dc.DrawRoundedRectangle(Fill(Orange), null, new Rect(x, c.Y - h / 2, w, h), w / 2, w / 2);
                }
                break;
            case SessionStatus.Asking:
                dc.DrawEllipse(Fill(Yellow), null, c, r, r);
                var mark = Text("?", size * 0.76, FontWeights.Bold, Colors.Black, dpi);
                TextAt(dc, mark, c.X - mark.Width / 2, c.Y);
                break;
            case SessionStatus.Stalled:
                dc.DrawEllipse(Fill(Yellow), null, c, r, r);
                var bar = Line(Fill(Colors.Black), size * 0.14);
                dc.DrawLine(bar, new Point(c.X - size * 0.14, c.Y - size * 0.17), new Point(c.X - size * 0.14, c.Y + size * 0.17));
                dc.DrawLine(bar, new Point(c.X + size * 0.14, c.Y - size * 0.17), new Point(c.X + size * 0.14, c.Y + size * 0.17));
                break;
            case SessionStatus.Done:
                dc.DrawEllipse(Fill(Green), null, c, r, r);
                var tick = Line(Fill(Colors.Black), size * 0.12);
                var low = new Point(c.X - size * 0.05, c.Y + size * 0.18);
                dc.DrawLine(tick, new Point(c.X - size * 0.21, c.Y + size * 0.02), low);
                dc.DrawLine(tick, low, new Point(c.X + size * 0.21, c.Y - size * 0.17));
                break;
            default:
                var moon = new CombinedGeometry(GeometryCombineMode.Exclude,
                    new EllipseGeometry(c, r * 0.85, r * 0.85),
                    new EllipseGeometry(new Point(c.X + r * 0.45, c.Y - r * 0.35), r * 0.75, r * 0.75));
                dc.DrawGeometry(Fill(White(0.4)), null, moon);
                break;
        }
    }

    /// <summary>A small ring that fills clockwise from the top.</summary>
    public static void Ring(DrawingContext dc, Point c, double radius, double share, Color color)
    {
        dc.DrawEllipse(null, Line(Fill(White(0.18)), 3), c, radius, radius);
        if (share <= 0) return;
        var pen = Line(Fill(color), 3);
        if (share >= 0.999)
        {
            dc.DrawEllipse(null, pen, c, radius, radius);
            return;
        }
        var angle = share * 2 * Math.PI;
        var arc = new StreamGeometry();
        using (var g = arc.Open())
        {
            g.BeginFigure(new Point(c.X, c.Y - radius), false, false);
            g.ArcTo(new Point(c.X + radius * Math.Sin(angle), c.Y - radius * Math.Cos(angle)),
                new Size(radius, radius), 0, share > 0.5, SweepDirection.Clockwise, true, false);
        }
        arc.Freeze();
        dc.DrawGeometry(null, pen, arc);
    }
}
