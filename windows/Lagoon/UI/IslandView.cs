using System;
using System.Diagnostics;
using System.Windows;
using System.Windows.Media;
using Lagoon.Core;

namespace Lagoon.UI;

/// <summary>Draws the island. It hangs from the top edge, centered in this element.</summary>
public sealed class IslandView : FrameworkElement
{
    private const string Wordmark = "Lagoon";
    private const double CompactAt = 0.6;
    private const double NoticeSeconds = 2.8, ToastSeconds = 3.2;

    private readonly SessionStore _store;
    private readonly long? _window;
    private readonly Stopwatch _clock = Stopwatch.StartNew();
    private readonly Spring _width = new(Layout.ClosedWidth), _height = new(Layout.ClosedHeight);
    private readonly Spring _open = new(0), _focus = new(0), _progress = new(0);
    private double _openedAt;
    private Notice? _notice;
    private double _noticeAt;
    private string? _toast;
    private double _toastAt;

    /// <param name="store">What to show.</param>
    /// <param name="window">Fixed context window for the demo; otherwise the user's setting counts.</param>
    public IslandView(SessionStore store, long? window)
    {
        _store = store;
        _window = window;
        store.Changed += OnStoreChanged;
        store.Noticed += n =>
        {
            if (IsOpen) return;
            _notice = n;
            _noticeAt = Now;
            Resize();
            if (n.Celebrate && !Still) _height.Kick(170); // a drop of jelly
        };
    }

    public bool IsOpen { get; private set; }

    /// <summary>The row that is open, or about to be.</summary>
    public int FocusedRow => (int)_focus.Target;

    public bool Moving => _width.Moving || _height.Moving || _open.Moving || _focus.Moving || _progress.Moving;

    /// <summary>Something on screen changes all the time.</summary>
    public bool Alive => IsOpen || _notice is not null || _toast is not null
                         || (!Still && _store.Lead?.Status is SessionStatus.Working or SessionStatus.Asking);

    private double Now => _clock.Elapsed.TotalSeconds;
    private static bool Still => !SystemParameters.ClientAreaAnimation;
    private double Dpi => VisualTreeHelper.GetDpi(this).PixelsPerDip;

    /// <summary>The area that counts as the island for the pointer: the size it is heading for.</summary>
    public Rect HoverArea => new(ActualWidth / 2 - _width.Target / 2, 0, _width.Target, _height.Target);

    public void Open()
    {
        if (IsOpen) return;
        IsOpen = true;
        _notice = null;
        _openedAt = Now;
        _focus.Jump(0); // the list is sorted, so the first row matters most
        _store.KeepOrder = true;
        _open.To(1, 0.36, 0.86);
        Resize();
    }

    public void Close()
    {
        if (!IsOpen) return;
        IsOpen = false;
        _store.KeepOrder = false;
        _open.To(0, 0.24, 1);
        Resize();
    }

    public void FocusRow(int row)
    {
        if (row >= 0 && row < _store.Sessions.Count && row != FocusedRow) _focus.To(row, 0.34, 0.8);
    }

    public void ShowToast(string text)
    {
        _toast = text;
        _toastAt = Now;
    }

    /// <summary>Row under a point, or -1.</summary>
    public int RowAt(Point p) =>
        IsOpen && HoverArea.Contains(p) ? Layout.RowAt(p.Y, FocusedRow, _store.Sessions.Count) : -1;

    public bool IsOnCompact(Point p) =>
        RowAt(p) == FocusedRow && Use(_store.Sessions[FocusedRow]) >= CompactAt && CompactButton(RowTop(FocusedRow)).Contains(p);

    public void Step(double seconds)
    {
        if (_notice is not null && Now - _noticeAt > NoticeSeconds)
        {
            _notice = null;
            Resize();
        }
        if (_toast is not null && Now - _toastAt > ToastSeconds) _toast = null;
        foreach (var s in new[] { _width, _height, _open, _focus, _progress }) s.Step(seconds);
    }

    private void OnStoreChanged()
    {
        var last = Math.Max(0, _store.Sessions.Count - 1);
        if (FocusedRow > last) _focus.To(last, 0.34, 0.9);
        var lead = _store.Lead;
        _progress.To(lead is null || lead.Tasks.Count == 0 ? 0 : (double)lead.CompletedTasks / lead.Tasks.Count, 0.7, 0.9);
        Resize();
        InvalidateVisual();
    }

    private void Resize()
    {
        var (w, h) = IsOpen ? (Layout.OpenWidth, Layout.OpenHeight(_store.Sessions.Count))
            : (_notice is null ? Layout.ClosedWidth : Layout.NoticeWidth, Layout.ClosedHeight);
        var (response, damping) = IsOpen ? (0.38, 0.78) : _notice is not null ? (0.42, 0.68) : (0.26, 0.95);
        _width.To(w, response, damping);
        _height.To(h, response, damping);
    }

    private double Use(Session s) => _window is { } w ? Settings.ContextUse(s, w) : Settings.ContextUse(s);

    // MARK: Geometry

    private double Left => ActualWidth / 2 - Layout.OpenWidth / 2;

    private double GlidingFocus => Math.Clamp(_focus.Value, 0, Math.Max(0, _store.Sessions.Count - 1));

    private double RowHeight(int i) => Layout.Row + (Layout.OpenRow - Layout.Row) * Layout.Openness(i, GlidingFocus);

    private double RowTop(int row)
    {
        var y = Layout.Top;
        for (var i = 0; i < row; i++) y += RowHeight(i);
        return y;
    }

    private Rect CompactButton(double rowTop) => new(Left + Layout.OpenWidth - 24 - 70, rowTop + 64, 70, 21);

    /// <summary>Flat at the top, rounded at the bottom.</summary>
    private static Geometry Shape(double left, double width, double height, double radius)
    {
        radius = Math.Max(0, Math.Min(radius, Math.Min(height, width / 2)));
        var right = left + width;
        var shape = new StreamGeometry();
        using (var g = shape.Open())
        {
            g.BeginFigure(new Point(left, 0), true, true);
            g.LineTo(new Point(right, 0), true, false);
            g.LineTo(new Point(right, height - radius), true, false);
            g.QuadraticBezierTo(new Point(right, height), new Point(right - radius, height), true, false);
            g.LineTo(new Point(left + radius, height), true, false);
            g.QuadraticBezierTo(new Point(left, height), new Point(left, height - radius), true, false);
        }
        shape.Freeze();
        return shape;
    }

    // MARK: Drawing

    protected override void OnRender(DrawingContext dc)
    {
        var open = Math.Clamp(_open.Value, 0, 1);
        var width = Math.Max(1, _width.Value);
        var height = Math.Max(1, _height.Value);
        var left = ActualWidth / 2 - width / 2;
        var shape = Shape(left, width, height, 12 + 16 * open);

        dc.DrawGeometry(Brushes.Black, Paint.Line(Paint.Fill(Paint.White(0.12)), 1), shape);
        dc.PushClip(shape);
        var closed = Math.Clamp(1 - open * 3, 0, 1);
        if (closed > 0)
        {
            dc.PushOpacity(closed);
            DrawClosed(dc, left, width, height);
            dc.Pop();
        }
        var shown = Math.Clamp((open - 0.35) / 0.65, 0, 1);
        if (shown > 0)
        {
            dc.PushOpacity(shown);
            DrawOpen(dc);
            dc.Pop();
        }
        dc.Pop();
        if (_toast is not null) DrawToast(dc, _toast, height + 12);
    }

    private void DrawClosed(DrawingContext dc, double left, double width, double height)
    {
        var status = _store.Lead?.Status ?? SessionStatus.Idle;
        const double middle = Layout.ClosedHeight / 2 - 1;
        if (_notice is { } n)
        {
            var color = n.Glyph == SessionStatus.Done ? Paint.Green : Paint.Yellow;
            var age = Now - _noticeAt;
            DrawEdge(dc, left, width, height, Paint.Fill(Paint.Alpha(color, 0.9)), color, 0.9);
            Paint.Status(dc, n.Glyph, new Point(left + 23, middle), 16, Now, Still, Dpi);
            Paint.TextAt(dc, Paint.Text(n.Left, 12.5, FontWeights.SemiBold, Colors.White, Dpi), left + 38, middle);
            Paint.TextRight(dc, Paint.Text(n.Right, 12.5, FontWeights.SemiBold, Colors.White, Dpi, 190), left + width - 16, middle);
            if (n.Celebrate && !Still && age < 1.1)
            {
                // A glint sweeping across the glass
                var x = left + (width + 160) * (age / 1.1) - 80;
                var sheen = Paint.Across(x - 60, x + 60, (Paint.White(0), 0), (Paint.White(0.4), 0.5), (Paint.White(0), 1));
                dc.DrawRectangle(sheen, null, new Rect(left, 0, width, height));
            }
            return;
        }

        if (status == SessionStatus.Working)
        {
            DrawEdge(dc, left, width, height, Paint.Fill(Paint.White(0.12)), Colors.White, 0);
            if (_progress.Value > 0.01)
            {
                var end = left + width * Math.Min(1, _progress.Value);
                Brush filled = _progress.Value >= 0.99 ? Paint.Fill(Paint.Orange)
                    : Paint.Across(left, end, (Paint.Orange, 0), (Paint.Orange, 0.93), (Paint.Alpha(Paint.Orange, 0), 1));
                DrawEdge(dc, left, width, height, filled, null, 0);
            }
            if (!Still)
            {
                // Comet: brightens towards its head and fades out at both ends of the trip
                var p = Now % 2.4 / 2.4;
                var fade = Math.Clamp(Math.Min(p * 5, (1 - p) * 4), 0, 1);
                var head = left + width * (-0.05 + 1.35 * p);
                var clear = Paint.Alpha(Paint.Glint, 0);
                DrawEdge(dc, left, width, height, Paint.Across(head - width * 0.3, head, (clear, 0),
                    (Paint.Alpha(Paint.Glint, 0.35 * fade), 0.6), (Paint.Alpha(Paint.Glint, fade), 0.95), (clear, 1)), null, 0);
            }
        }
        else if (status == SessionStatus.Asking)
        {
            var breath = Still ? 1 : 0.35 + 0.65 * (Math.Sin(Now * 2.6) + 1) / 2;
            DrawEdge(dc, left, width, height, Paint.Fill(Paint.Alpha(Paint.Yellow, breath)), Paint.Yellow, breath);
        }

        var turn = status == SessionStatus.Working && !Still ? Now * 40 % 360 : 0;
        Paint.ClaudeMark(dc, new Point(left + 23, middle), 15, status == SessionStatus.Idle, turn);
        Paint.Status(dc, status, new Point(left + width - 23, middle), 15, Now, Still, Dpi);
    }

    /// <summary>The line of light along the bottom edge, melting away where it climbs the corners.</summary>
    private static void DrawEdge(DrawingContext dc, double left, double width, double height, Brush brush, Color? glow, double strength)
    {
        const double inset = 1.5, corner = 11;
        double l = left + inset, r = left + width - inset, b = height - inset;
        var edge = new StreamGeometry();
        using (var g = edge.Open())
        {
            g.BeginFigure(new Point(l, b - corner), false, false);
            g.QuadraticBezierTo(new Point(l, b), new Point(l + corner, b), true, false);
            g.LineTo(new Point(r - corner, b), true, false);
            g.QuadraticBezierTo(new Point(r, b), new Point(r, b - corner), true, false);
        }
        edge.Freeze();

        var tips = new LinearGradientBrush(Colors.Transparent, Colors.Black, new Point(0, b - corner), new Point(0, b - 1))
        {
            MappingMode = BrushMappingMode.Absolute,
        };
        tips.Freeze();
        dc.PushOpacityMask(tips);
        if (glow is { } color && strength > 0)
        {
            dc.DrawGeometry(null, Paint.Line(Paint.Fill(Paint.Alpha(color, 0.12 * strength)), 11, round: false), edge);
            dc.DrawGeometry(null, Paint.Line(Paint.Fill(Paint.Alpha(color, 0.22 * strength)), 6, round: false), edge);
        }
        dc.DrawGeometry(null, Paint.Line(brush, 2, round: false), edge);
        dc.Pop();
    }

    private void DrawOpen(DrawingContext dc)
    {
        var sessions = _store.Sessions;
        var now = DateTimeOffset.Now;
        if (sessions.Count == 0)
        {
            var empty = Paint.Text("No Claude Code sessions yet", 13, FontWeights.Medium, Paint.White(0.6), Dpi);
            Paint.TextAt(dc, empty, ActualWidth / 2 - empty.Width / 2, Layout.Top + Layout.OpenRow / 2);
        }
        else
        {
            // One highlight that glides from row to row
            var first = (int)Math.Floor(GlidingFocus);
            var y = RowTop(first);
            if (first + 1 < sessions.Count) y += RowHeight(first) * (GlidingFocus - first);
            var glass = new Rect(Left + Layout.Inset, y, Layout.OpenWidth - Layout.Inset * 2, Layout.OpenRow);
            var shine = new LinearGradientBrush(Paint.White(0.13), Paint.White(0.07), 90);
            shine.Freeze();
            dc.DrawRoundedRectangle(shine, Paint.Line(Paint.Fill(Paint.White(0.14)), 1), glass, 20, 20);
            for (var i = 0; i < sessions.Count; i++) DrawRow(dc, sessions[i], i, now);
        }
        DrawFooter(dc, now);
    }

    private void DrawRow(DrawingContext dc, Session s, int index, DateTimeOffset now)
    {
        var top = RowTop(index);
        var openness = Layout.Openness(index, GlidingFocus);
        double left = Left + 52, right = Left + Layout.OpenWidth - 24, line = top + Layout.Row / 2;

        Paint.Status(dc, s.Status, new Point(Left + 33, line), 16, Now, Still, Dpi);
        var time = Paint.Text(s.TimeLabel(now), 12, FontWeights.Medium, Paint.White(0.55), Dpi);
        Paint.TextRight(dc, time, right, line);
        var name = Paint.Text(s.Project, 14, FontWeights.SemiBold, Colors.White, Dpi, 190);
        Paint.TextAt(dc, name, left, line);

        var headline = s.Headline(now);
        var folded = Math.Clamp(1 - openness * 2.5, 0, 1);
        if (folded > 0)
        {
            var from = left + name.Width + 11;
            Paint.TextAt(dc, Paint.Text(headline, 12.5, FontWeights.Normal, Paint.White(0.55 * folded), Dpi,
                right - time.Width - 14 - from), from, line);
        }

        var unfolded = Math.Clamp((openness - 0.45) / 0.55, 0, 1);
        if (unfolded <= 0) return;
        dc.PushOpacity(unfolded);
        Paint.TextAt(dc, Paint.Text(headline, 13, FontWeights.SemiBold, Paint.White(0.92), Dpi, right - left), left, top + 47);
        DrawDetails(dc, s, left, right, top);
        dc.Pop();
    }

    /// <summary>Bottom line of the open row: tasks on the left, context use on the right.</summary>
    private void DrawDetails(DrawingContext dc, Session s, double left, double right, double top)
    {
        var y = top + 75;
        var use = Use(s);
        var end = right;
        if (use >= CompactAt)
        {
            var button = CompactButton(top);
            dc.DrawRoundedRectangle(Paint.Fill(Paint.Yellow), null, button, button.Height / 2, button.Height / 2);
            var label = Paint.Text("Compact", 12, FontWeights.SemiBold, Colors.Black, Dpi);
            Paint.TextAt(dc, label, button.X + (button.Width - label.Width) / 2, y);
            end = button.X - 8;
        }
        if (s.ContextTokens > 0)
        {
            var color = use >= 0.85 ? Paint.Red : use >= CompactAt ? Paint.Yellow : Paint.Green;
            var label = Paint.Text($"{Math.Round(use * 100)}% context", 12, FontWeights.Medium, Paint.White(0.7), Dpi);
            Paint.TextRight(dc, label, end, y);
            var ring = end - label.Width - 12;
            Paint.Ring(dc, new Point(ring, y), 5.5, use, color);
            end = ring - 18;
        }

        if (s.Tasks.Count == 0)
        {
            if (s.DisplayName != s.Project)
                Paint.TextAt(dc, Paint.Text(s.DisplayName, 12, FontWeights.Normal, Paint.White(0.5), Dpi, end - left), left, y);
            return;
        }
        const double barWidth = 130;
        var count = s.Tasks.Count;
        var gap = count > 10 ? 2.0 : 4.0;
        var step = Math.Max(1, (barWidth - gap * (count - 1)) / count);
        var arrival = Still ? 1 : Math.Clamp((Now - _openedAt - 0.1) / 0.5, 0, 1);
        for (var i = 0; i < count; i++)
        {
            var bar = new Rect(left + i * (step + gap), y - 2.5, step, 5);
            dc.DrawRoundedRectangle(Paint.Fill(Paint.White(0.16)), null, bar, 2.5, 2.5);
            var filled = Math.Clamp(arrival * count - i, 0, 1); // the bar fills up from the left
            if (filled <= 0) continue;
            var pulse = Still ? 0.8 : 0.55 + 0.35 * (Math.Sin(Now * 4) + 1) / 2;
            Color? color = s.Tasks[i].IsDone ? Paint.Green : s.Tasks[i].IsActive ? Paint.Alpha(Paint.Orange, pulse) : null;
            if (color is { } c)
                dc.DrawRoundedRectangle(Paint.Fill(c), null, new Rect(bar.X, bar.Y, bar.Width * filled, bar.Height), 2.5, 2.5);
        }
        var of = Paint.Text($"{s.CompletedTasks} of {count}", 12, FontWeights.Medium, Paint.White(0.7), Dpi);
        Paint.TextAt(dc, of, left + barWidth + 8, y);
    }

    private void DrawFooter(DrawingContext dc, DateTimeOffset now)
    {
        var y = Layout.OpenHeight(_store.Sessions.Count) - Layout.Footer / 2 - 1;
        DrawWordmark(dc, y);
        if (_store.Resets.BlockedUntil is { } until && until > now)
        {
            var label = Paint.Text($"Back {Format.Clock(until, now)}", 11, FontWeights.SemiBold, Paint.Red, Dpi);
            Paint.TextRight(dc, label, Left + Layout.OpenWidth - 24, y);
        }
    }

    /// <summary>Letters drop in one by one; then a wave runs through them and turns each one white.</summary>
    private void DrawWordmark(DrawingContext dc, double y)
    {
        const double spacing = 1.6;
        var letters = new FormattedText[Wordmark.Length];
        var width = spacing * (Wordmark.Length - 1);
        var age = Now - _openedAt;
        var waves = new double[Wordmark.Length];
        for (var i = 0; i < Wordmark.Length; i++)
        {
            var phase = age % 3.2 - 0.9 - i * 0.09;
            waves[i] = !Still && phase is > 0 and < 0.5 ? Math.Sin(phase / 0.5 * Math.PI) : 0;
            letters[i] = Paint.Text(Wordmark[i].ToString(), 13, FontWeights.Black, Paint.Mix(Paint.Pink, Colors.White, waves[i]),
                Dpi, italic: true);
            width += letters[i].WidthIncludingTrailingWhitespace;
        }
        var x = ActualWidth / 2 - width / 2;
        for (var i = 0; i < Wordmark.Length; i++)
        {
            var arrival = Still ? 1 : Math.Clamp((age - 0.12 - i * 0.05) / 0.3, 0, 1);
            var ease = 1 - Math.Pow(1 - arrival, 3);
            dc.PushOpacity(ease);
            Paint.TextAt(dc, letters[i], x + (1 - ease) * (i - 2.5) * 9, y + (1 - ease) * 10 - waves[i] * 3.5);
            dc.Pop();
            x += letters[i].WidthIncludingTrailingWhitespace + spacing;
        }
    }

    private void DrawToast(DrawingContext dc, string text, double y)
    {
        var age = Now - _toastAt;
        var shown = Still ? 1 : Math.Clamp(Math.Min(age / 0.2, (ToastSeconds - age) / 0.3), 0, 1);
        var label = Paint.Text(text, 12.5, FontWeights.SemiBold, Colors.White, Dpi);
        var pill = new Rect(ActualWidth / 2 - label.Width / 2 - 16, y - (1 - shown) * 8, label.Width + 32, 32);
        dc.PushOpacity(shown);
        dc.DrawRoundedRectangle(Paint.Fill(Color.FromArgb(0xF0, 0x1C, 0x1C, 0x1E)), Paint.Line(Paint.Fill(Paint.White(0.2)), 1), pill, 16, 16);
        Paint.TextAt(dc, label, pill.X + 16, pill.Y + 16);
        dc.Pop();
    }
}
