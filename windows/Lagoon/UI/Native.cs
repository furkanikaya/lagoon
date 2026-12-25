using System;
using System.Runtime.InteropServices;

namespace Lagoon.UI;

/// <summary>The few Win32 calls WPF has no equivalent for.</summary>
internal static class Native
{
    private const int GwlExStyle = -20;
    private const int WsExToolWindow = 0x00000080, WsExNoActivate = 0x08000000;
    private const uint SwpNoSize = 0x0001, SwpNoMove = 0x0002, SwpNoActivate = 0x0010;
    private const int SwRestore = 9;
    private static readonly IntPtr HwndTopmost = new(-1);

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint
    {
        public int X;
        public int Y;
    }

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out NativePoint point);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
    private static extern int GetWindowLong(IntPtr window, int index);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")]
    private static extern int SetWindowLong(IntPtr window, int index, int value);

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr window);

    [DllImport("user32.dll")]
    private static extern bool IsIconic(IntPtr window);

    [DllImport("user32.dll")]
    private static extern bool ShowWindow(IntPtr window, int command);

    [DllImport("shell32.dll")]
    private static extern int SHQueryUserNotificationState(out int state);

    /// <summary>Pointer position in physical screen pixels.</summary>
    public static System.Windows.Point? Cursor() =>
        GetCursorPos(out var p) ? new System.Windows.Point(p.X, p.Y) : null;

    /// <summary>Keeps the window out of Alt+Tab and stops it from taking keyboard focus.</summary>
    public static void MakeOverlay(IntPtr window) =>
        SetWindowLong(window, GwlExStyle, GetWindowLong(window, GwlExStyle) | WsExToolWindow | WsExNoActivate);

    public static void KeepOnTop(IntPtr window) =>
        SetWindowPos(window, HwndTopmost, 0, 0, 0, 0, SwpNoSize | SwpNoMove | SwpNoActivate);

    public static void BringForward(IntPtr window)
    {
        if (IsIconic(window)) ShowWindow(window, SwRestore);
        SetForegroundWindow(window);
    }

    /// <summary>A full-screen video, game or presentation is in front.</summary>
    public static bool FullScreenAppRunning() =>
        SHQueryUserNotificationState(out var state) == 0 && state is (2 or 3 or 4);
}
