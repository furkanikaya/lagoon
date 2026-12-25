using System;
using System.Collections.Generic;
using System.Linq;

namespace Lagoon.Core;

/// <summary>Declared in island order: a question first, then running work, finished sessions at the bottom.</summary>
public enum SessionStatus
{
    /// <summary>A question is on screen, Claude can't go on without you.</summary>
    Asking,
    Working,
    /// <summary>Mid-turn but quiet: a long command or a pending approval.</summary>
    Stalled,
    Done,
    Idle,
}

public enum EventKind { None, Prompt, ToolUse, ToolResult, Text, End }

public sealed record PlanItem(string Content, string Status)
{
    public bool IsDone => Status == "completed";
    public bool IsActive => Status == "in_progress";
    public bool IsPending => Status == "pending";
}

public sealed class Session
{
    public required string Id { get; init; }
    public DateTime FileTime { get; set; }
    public string Cwd { get; set; } = "";
    /// <summary>Folder the session started in.</summary>
    public string RootCwd { get; set; } = "";
    public string Title { get; set; } = "";
    public string Model { get; set; } = "";
    public string Source { get; set; } = "";
    public string LastPrompt { get; set; } = "";
    public long ContextTokens { get; set; }
    public int PromptCount { get; set; }
    public DateTimeOffset? TurnStart { get; set; }
    public DateTimeOffset? LastEventAt { get; set; }
    public List<PlanItem> Plan { get; set; } = new();
    /// <summary>The prompt that last touched the plan.</summary>
    public int PlanPrompt { get; set; }
    public string Verb { get; set; } = "";
    public string Detail { get; set; } = "";
    public bool Interrupted { get; set; }
    public bool Asking { get; set; }
    public EventKind LastKind { get; set; }
    public SessionStatus Status { get; set; } = SessionStatus.Idle;

    public string Folder => RootCwd.Length > 0 ? RootCwd : Cwd;

    public string Project
    {
        get
        {
            var name = Folder.Split('/', '\\').LastOrDefault(p => p.Length > 0);
            return name ?? "Claude";
        }
    }

    public string DisplayName => Title.Length > 0 ? Title : LastPrompt.Length > 0 ? LastPrompt : Project;

    /// <summary>The task list of the current prompt; a leftover list from an earlier prompt doesn't count.</summary>
    public IReadOnlyList<PlanItem> Tasks => PlanPrompt == PromptCount ? Plan : Array.Empty<PlanItem>();

    public int CompletedTasks => Tasks.Count(t => t.IsDone);

    /// <summary>The task in progress, or the next one up.</summary>
    public string? CurrentTask =>
        (Tasks.FirstOrDefault(t => t.IsActive) ?? Tasks.FirstOrDefault(t => t.IsPending))?.Content;

    /// <summary>Last real event. The file date isn't enough: Claude also touches transcripts of old chats.</summary>
    public DateTimeOffset ActiveAt => LastEventAt ?? new DateTimeOffset(FileTime.ToUniversalTime(), TimeSpan.Zero);

    /// <summary>The one sentence the island shows for this session.</summary>
    public string Headline(DateTimeOffset now)
    {
        switch (Status)
        {
            case SessionStatus.Asking:
                return Detail.Length > 0 ? Detail : "Has a question for you";
            case SessionStatus.Stalled:
                return $"Quiet for {Format.Short(now - ActiveAt)}, may need you";
            case SessionStatus.Working:
                if (!string.IsNullOrEmpty(CurrentTask)) return CurrentTask;
                var activity = $"{Verb} {Detail}".Trim();
                return activity.Length > 0 ? activity : "Working";
            default:
                if (Interrupted) return "Stopped";
                if (LastKind != EventKind.End) return "Idle";
                return TurnStart is { } start && LastEventAt is { } end && end >= start
                    ? $"Done in {Format.Short(end - start)}"
                    : "Done";
        }
    }

    /// <summary>Working: time on this prompt. Otherwise: how long ago something last happened.</summary>
    public string TimeLabel(DateTimeOffset now)
    {
        if (Status == SessionStatus.Working) return TurnStart is { } start ? Format.Short(now - start) : "";
        var age = now - ActiveAt;
        return age < TimeSpan.FromMinutes(1) ? "just now" : Format.Short(age) + " ago";
    }

    public SessionStatus ComputeStatus(DateTimeOffset now)
    {
        var age = now - ActiveAt;
        if (LastKind == EventKind.End) return age.TotalMinutes < 30 ? SessionStatus.Done : SessionStatus.Idle;
        if (Asking && LastKind == EventKind.ToolUse) return SessionStatus.Asking;
        if (age.TotalSeconds < 90) return SessionStatus.Working;
        return age.TotalMinutes < 30 ? SessionStatus.Stalled : SessionStatus.Idle;
    }
}

public static class Format
{
    /// <summary>Calm, minute-level durations: "&lt;1m", "7m", "2h", "3d".</summary>
    public static string Short(TimeSpan t)
    {
        var m = (long)Math.Max(0, t.TotalMinutes);
        if (m < 1) return "<1m";
        if (m < 60) return $"{m}m";
        return m < 1440 ? $"{m / 60}h" : $"{m / 1440}d";
    }

    /// <summary>"16:00", or "Mon 16:00" on another day.</summary>
    public static string Clock(DateTimeOffset d, DateTimeOffset now)
    {
        var local = d.ToLocalTime();
        var format = local.Date == now.ToLocalTime().Date ? "HH:mm" : "ddd HH:mm";
        return local.ToString(format, System.Globalization.CultureInfo.InvariantCulture);
    }
}
