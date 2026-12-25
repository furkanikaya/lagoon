using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;

namespace Lagoon.Core;

/// <summary>Short message in the closed island.</summary>
public sealed record Notice(SessionStatus Glyph, string Left, string Right, bool Celebrate = false);

/// <summary>Finds recent sessions on disk and keeps them in island order. Use from the UI thread.</summary>
public sealed class SessionStore
{
    public const int MaxRows = 5;
    private static readonly TimeSpan Recent = TimeSpan.FromMinutes(45);

    private readonly string _root;
    private readonly LimitScanner _limits = new();
    private Dictionary<string, Session> _cache = new();
    private readonly Dictionary<string, SessionStatus> _previous = new();
    private DateTimeOffset _limitsAt = DateTimeOffset.MinValue;
    private bool _scanning;

    public SessionStore(string? root = null) => _root = root ?? DefaultRoot();

    public IReadOnlyList<Session> Sessions { get; private set; } = Array.Empty<Session>();
    public LimitResets Resets { get; private set; } = LimitResets.None;
    /// <summary>While the island is open, rows keep their places.</summary>
    public bool KeepOrder { get; set; }

    public event Action? Changed;
    public event Action<Notice>? Noticed;

    /// <summary>The session the closed island speaks for.</summary>
    public Session? Lead => Sessions.MinBy(s => s.Status);

    private static string DefaultRoot()
    {
        var dir = Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR");
        if (string.IsNullOrEmpty(dir))
            dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".claude");
        return Path.Combine(dir, "projects");
    }

    public async Task RefreshAsync()
    {
        if (_scanning) return;
        _scanning = true;
        try
        {
            var now = DateTimeOffset.Now;
            var withLimits = now - _limitsAt > TimeSpan.FromMinutes(1);
            var (sessions, limits) = await Task.Run(() => Scan(now, withLimits));
            if (limits is not null)
            {
                Resets = limits;
                _limitsAt = now;
            }
            Apply(sessions, now);
        }
        finally
        {
            _scanning = false;
        }
    }

    /// <summary>Takes a new list: works out statuses, announces changes and sorts.</summary>
    public void Apply(IEnumerable<Session> scanned, DateTimeOffset now)
    {
        var list = scanned.ToList();
        foreach (var s in list)
        {
            s.Status = s.ComputeStatus(now);
            if (_previous.TryGetValue(s.Id, out var before) && before != s.Status)
            {
                if (s.Status == SessionStatus.Asking)
                    Noticed?.Invoke(new Notice(SessionStatus.Asking, "Question", s.Project));
                else if (s.Status == SessionStatus.Done && before != SessionStatus.Idle && !s.Interrupted)
                    Noticed?.Invoke(new Notice(SessionStatus.Done, "Done", s.Project, Celebrate: true));
            }
        }
        _previous.Clear();
        foreach (var s in list) _previous[s.Id] = s.Status;

        if (KeepOrder)
        {
            var place = Sessions.Select((s, i) => (s.Id, i)).ToDictionary(p => p.Id, p => p.i);
            list = list.OrderBy(s => place.GetValueOrDefault(s.Id, int.MaxValue)).ThenByDescending(s => s.ActiveAt).ToList();
        }
        else
        {
            list = Prioritized(list);
        }
        Sessions = list.Take(MaxRows).ToList();
        Changed?.Invoke();
    }

    public static List<Session> Prioritized(IEnumerable<Session> list) =>
        list.OrderBy(s => s.Status).ThenByDescending(s => s.ActiveAt).ToList();

    private (List<Session>, LimitResets?) Scan(DateTimeOffset now, bool withLimits)
    {
        var files = TranscriptFiles();
        var fresh = files.Where(f => now.UtcDateTime - f.LastWriteTimeUtc < Recent).Take(10).ToList();
        if (fresh.Count == 0) fresh = files.Take(1).ToList();

        var cache = new Dictionary<string, Session>();
        foreach (var f in fresh)
        {
            _cache.TryGetValue(f.FullName, out var known);
            var s = known is not null && known.FileTime == f.LastWriteTimeUtc
                ? known : TranscriptParser.Parse(f.FullName, f.LastWriteTimeUtc);
            if (s is null) continue;
            // Very long turns push their own start out of the part we read; remember it
            s.TurnStart ??= known?.TurnStart;
            cache[f.FullName] = s;
        }
        _cache = cache;

        // One line per project: a compacted or resumed chat continues in a new file
        var all = cache.Values
            .GroupBy(s => s.Folder.Length > 0 ? s.Folder : s.Id, StringComparer.OrdinalIgnoreCase)
            .Select(g => g.MaxBy(s => s.ActiveAt)!)
            .OrderByDescending(s => s.ActiveAt).ToList();
        var recent = all.Where(s => now - s.ActiveAt < Recent).ToList();
        // Nothing recent: keep the last session so the island is never blank
        return (recent.Count > 0 ? recent : all.Take(1).ToList(), withLimits ? _limits.Scan(files, now) : null);
    }

    /// <summary>Windows updates the dates in a folder listing late while a file is being written; ask the file itself.</summary>
    private static FileInfo Refreshed(FileInfo f)
    {
        if (DateTime.UtcNow - f.LastWriteTimeUtc < TimeSpan.FromDays(2)) f.Refresh();
        return f;
    }

    /// <summary>All transcripts, newest first.</summary>
    private List<FileInfo> TranscriptFiles()
    {
        try
        {
            var root = new DirectoryInfo(_root);
            if (!root.Exists) return new();
            return root.EnumerateDirectories()
                .SelectMany(d => d.EnumerateFiles("*.jsonl"))
                .Select(Refreshed)
                .OrderByDescending(f => f.LastWriteTimeUtc).ToList();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return new();
        }
    }
}
