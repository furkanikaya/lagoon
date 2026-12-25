using System;
using System.IO;

namespace Lagoon.Core;

/// <summary>The only setting: the context window size in tokens, 0 = work it out.</summary>
public static class Settings
{
    private static readonly string FilePath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Lagoon", "context-window.txt");

    public static long ContextWindow { get; private set; } = Load();

    private static long Load()
    {
        try { return long.TryParse(File.ReadAllText(FilePath), out var n) ? n : 0; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return 0; }
    }

    public static void SetContextWindow(long tokens)
    {
        ContextWindow = tokens;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
            File.WriteAllText(FilePath, tokens.ToString());
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            // Still applies until Lagoon quits
        }
    }

    /// <summary>How full a session's context window is, 0 to 1.</summary>
    public static double ContextUse(Session s) => ContextUse(s, ContextWindow);

    public static double ContextUse(Session s, long window)
    {
        if (window <= 0)
        {
            // Nothing on disk records the window size, so step up as usage passes each common size
            window = s.Model.Contains("[1m]") || s.ContextTokens > 400_000 ? 1_000_000
                : s.ContextTokens > 200_000 ? 400_000 : 200_000;
        }
        return Math.Min(1, (double)s.ContextTokens / window);
    }
}
