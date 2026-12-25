using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Linq;
using Lagoon.Core;

namespace Lagoon.UI;

/// <summary>Finds Claude among the running programs and brings the right one forward.</summary>
internal static class ClaudeApp
{
    private static readonly string[] Editors = { "Code", "Cursor", "Windsurf" };
    private static readonly string[] Terminals =
        { "WindowsTerminal", "wezterm-gui", "alacritty", "pwsh", "powershell", "cmd" };

    /// <summary>The desktop app and the native CLI are both called claude.exe.</summary>
    public static bool IsRunning()
    {
        var processes = Process.GetProcessesByName("claude");
        foreach (var p in processes) p.Dispose();
        return processes.Length > 0;
    }

    public static void Open(Session s)
    {
        if (s.Source.Contains("desktop"))
        {
            if (!BringForward("claude")) Launch("claude://");
        }
        else if (s.Source.Contains("vscode"))
        {
            BringForward(Editors);
        }
        else
        {
            BringForward(Terminals.Concat(Editors).ToArray());
        }
    }

    public static void ShowInExplorer(string folder)
    {
        if (System.IO.Directory.Exists(folder)) Launch(folder);
    }

    private static bool BringForward(params string[] names)
    {
        foreach (var name in names)
        {
            var window = IntPtr.Zero;
            foreach (var p in Process.GetProcessesByName(name))
            {
                using (p)
                {
                    try
                    {
                        if (window == IntPtr.Zero) window = p.MainWindowHandle;
                    }
                    catch (InvalidOperationException)
                    {
                        // It quit in the meantime
                    }
                }
            }
            if (window == IntPtr.Zero) continue;
            Native.BringForward(window);
            return true;
        }
        return false;
    }

    private static void Launch(string target)
    {
        try
        {
            Process.Start(new ProcessStartInfo(target) { UseShellExecute = true })?.Dispose();
        }
        catch (Win32Exception)
        {
            // Nothing is registered to open it
        }
    }
}
