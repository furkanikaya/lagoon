using System;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Lagoon.Core;

namespace Lagoon.UI;

/// <summary>Transparent, always-on-top window at the top center of the main screen.</summary>
public sealed class IslandWindow : Window
{
    private static readonly TimeSpan Dwell = TimeSpan.FromMilliseconds(70);
    private const string CompactCommand = "/compact";

    private readonly bool _demo;
    private readonly SessionStore _store = new();
    private readonly IslandView _view;
    private readonly DispatcherTimer _tick = new(DispatcherPriority.Render) { Interval = TimeSpan.FromMilliseconds(33) };
    private readonly DispatcherTimer _refresh = new() { Interval = TimeSpan.FromSeconds(1.5) };
    private readonly Spring _presence = new(0);
    private readonly Stopwatch _frame = Stopwatch.StartNew();
    private TimeSpan _lastFrame;
    private TimeSpan? _pointerSince;
    private bool _everyFrame;
    private bool _menuOpen;
    private IntPtr _handle;

    public IslandWindow(bool demo)
    {
        _demo = demo;
        _view = new IslandView(_store, demo ? 200_000 : null);
        Content = _view;
        Title = "Lagoon";
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        Topmost = true;
        ShowInTaskbar = false;
        ShowActivated = false;
        Opacity = 0;
        Width = Layout.OpenWidth + 40;
        Height = Layout.OpenHeight(SessionStore.MaxRows) + 70; // room for the bounce and the toast
        MouseLeftButtonUp += OnClick;
        MouseRightButtonUp += OnRightClick;
        _tick.Tick += (_, _) => Frame();
        _refresh.Tick += (_, _) => Refresh();
    }

    public void Start()
    {
        Refresh();
        _refresh.Start();
        _tick.Start();
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        _handle = new WindowInteropHelper(this).Handle;
        Native.MakeOverlay(_handle);
    }

    private async void Refresh()
    {
        if (_demo) _store.Apply(Demo.Sessions(DateTimeOffset.Now), DateTimeOffset.Now);
        else await _store.RefreshAsync();

        // An npm-installed CLI runs as node.exe, so a session at work also counts as Claude being there
        var claudeIsHere = _demo || ClaudeApp.IsRunning()
                           || _store.Sessions.Any(s => s.Status is SessionStatus.Working or SessionStatus.Asking);
        var show = claudeIsHere && !Native.FullScreenAppRunning();
        _presence.To(show ? 1 : 0, 0.3, 1);
        if (show && !IsVisible)
        {
            Place();
            Show();
        }
        if (!IsVisible) return;
        Place();
        Native.KeepOnTop(_handle);
    }

    private void Place()
    {
        Left = (SystemParameters.PrimaryScreenWidth - Width) / 2;
        Top = 0;
    }

    // MARK: Frames

    private void OnRendering(object? sender, EventArgs e) => Frame();

    private void Frame()
    {
        var now = _frame.Elapsed;
        var seconds = Math.Min(0.05, (now - _lastFrame).TotalSeconds);
        if (!IsVisible || seconds < 0.004) return;
        _lastFrame = now;

        FollowPointer(now);
        var moving = _view.Moving || _presence.Moving;
        var redraw = moving || _view.Alive; // checked before stepping, so the last frame gets drawn too
        _view.Step(seconds);
        _presence.Step(seconds);
        Opacity = Math.Clamp(_presence.Value, 0, 1);
        if (redraw) _view.InvalidateVisual();

        // Full frame rate only while something moves
        if (moving != _everyFrame)
        {
            _everyFrame = moving;
            if (moving) CompositionTarget.Rendering += OnRendering;
            else CompositionTarget.Rendering -= OnRendering;
        }
        if (!moving && _presence.Target == 0)
        {
            _view.Close();
            Hide();
        }
    }

    private void FollowPointer(TimeSpan now)
    {
        if (_menuOpen || PresentationSource.FromVisual(_view) is null || Native.Cursor() is not { } screen) return;
        var p = _view.PointFromScreen(screen);
        if (_presence.Target == 0 || !_view.HoverArea.Contains(p))
        {
            _pointerSince = null;
            _view.Close();
            return;
        }
        _pointerSince ??= now;
        if (!_view.IsOpen)
        {
            if (now - _pointerSince >= Dwell) _view.Open();
            return;
        }
        _view.FocusRow(_view.RowAt(p));
    }

    // MARK: Clicks

    private void OnClick(object sender, MouseButtonEventArgs e)
    {
        var p = e.GetPosition(_view);
        var row = _view.RowAt(p);
        if (row < 0) return;
        var session = _store.Sessions[row];
        if (_view.IsOnCompact(p))
        {
            _view.ShowToast(Copy(CompactCommand) ? "/compact copied. Paste it and press Enter" : "Type /compact in Claude");
        }
        if (!_demo) ClaudeApp.Open(session);
    }

    private static bool Copy(string text)
    {
        try
        {
            Clipboard.SetDataObject(text, true);
            return true;
        }
        catch (ExternalException)
        {
            return false; // another program is holding the clipboard
        }
    }

    private void OnRightClick(object sender, MouseButtonEventArgs e)
    {
        var row = _view.RowAt(e.GetPosition(_view));
        var session = row >= 0 ? _store.Sessions[row] : _store.Lead;
        var now = DateTimeOffset.Now;
        var menu = new ContextMenu();

        if (session is not null)
            menu.Items.Add(Item($"Show {session.Project} in Explorer", () => ClaudeApp.ShowInExplorer(session.Folder)));
        if (_store.Resets.FiveHour is { } reset)
        {
            var about = _store.Resets.FiveHourHit ? "at" : "around";
            var info = Item($"5-hour limit resets {about} {Format.Clock(reset, now)}", () => { });
            info.IsEnabled = false;
            menu.Items.Add(info);
        }
        var sizes = Item("Context window", null);
        foreach (var (label, tokens) in new[] { ("Automatic", 0L), ("200K", 200_000L), ("400K", 400_000L), ("1M", 1_000_000L) })
        {
            var size = Item(label, () => Settings.SetContextWindow(tokens));
            size.IsChecked = Settings.ContextWindow == tokens;
            sizes.Items.Add(size);
        }
        menu.Items.Add(sizes);
        menu.Items.Add(new Separator());
        var login = Item("Start at login", () => Autostart.Enabled = !Autostart.Enabled);
        login.IsChecked = Autostart.Enabled;
        menu.Items.Add(login);
        menu.Items.Add(Item("Quit Lagoon", () => Application.Current.Shutdown()));

        _menuOpen = true;
        menu.Closed += (_, _) => _menuOpen = false;
        Native.BringForward(_handle); // otherwise a click elsewhere wouldn't close the menu
        menu.PlacementTarget = _view;
        menu.IsOpen = true;
        e.Handled = true;
    }

    private static MenuItem Item(string text, Action? action)
    {
        // A plain TextBlock, because menus treat "_" in project names as a shortcut key
        var item = new MenuItem { Header = new TextBlock { Text = text } };
        if (action is not null) item.Click += (_, _) => action();
        return item;
    }
}
