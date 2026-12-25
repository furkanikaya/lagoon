using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;

namespace Lagoon.Core;

/// <summary>
/// When Claude's plan limits reset, worked out from local transcripts only. A limit that was hit leaves an
/// exact time in the transcript. Otherwise the 5-hour window is estimated from local activity.
/// </summary>
public sealed record LimitResets(DateTimeOffset? FiveHour, bool FiveHourHit, DateTimeOffset? Weekly)
{
    public static readonly LimitResets None = new(null, false, null);

    /// <summary>When Claude can work again, if a limit was hit.</summary>
    public DateTimeOffset? BlockedUntil
    {
        get
        {
            var five = FiveHourHit ? FiveHour : null;
            if (five is null) return Weekly;
            return Weekly is null || five > Weekly ? five : Weekly;
        }
    }
}

/// <summary>Not thread-safe: the store only runs one scan at a time.</summary>
public sealed class LimitScanner
{
    private const int TailBytes = 1_500_000;
    private static readonly Regex Hit = new(@"""resetsAt"":(\d{9,11})[^{}]*?""rateLimitType"":""([a-z_]+)""");
    private static readonly Regex Stamp = new(@"""timestamp"":""(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z)""");

    private sealed record Parsed(DateTime FileTime, List<(string Type, DateTimeOffset Time)> Hits, List<DateTimeOffset> Stamps);

    private readonly Dictionary<string, Parsed> _cache = new();

    public LimitResets Scan(IEnumerable<FileInfo> files, DateTimeOffset now)
    {
        DateTimeOffset? five = null, weekly = null;
        var stamps = new List<DateTimeOffset>();
        foreach (var f in files.Where(f => now.UtcDateTime - f.LastWriteTimeUtc < TimeSpan.FromDays(8)))
        {
            var p = Parse(f);
            foreach (var (type, time) in p.Hits.Where(h => h.Time > now))
            {
                if (type == "five_hour") five = five is null || time > five ? time : five;
                else if (type.StartsWith("seven_day", StringComparison.Ordinal)) weekly = weekly is null || time > weekly ? time : weekly;
            }
            stamps.AddRange(p.Stamps.Where(t => now - t < TimeSpan.FromDays(1)));
        }
        return five is not null
            ? new LimitResets(five, true, weekly)
            : new LimitResets(EstimateWindowEnd(stamps, now), false, weekly);
    }

    /// <summary>Chains 5-hour windows through the day's activity; returns the end of the open one, if any.</summary>
    public static DateTimeOffset? EstimateWindowEnd(IEnumerable<DateTimeOffset> stamps, DateTimeOffset now)
    {
        DateTimeOffset? end = null;
        foreach (var t in stamps.OrderBy(t => t))
        {
            if (end is not null && t < end) continue;
            var utc = t.UtcDateTime;
            end = new DateTimeOffset(utc.Year, utc.Month, utc.Day, utc.Hour, 0, 0, TimeSpan.Zero).AddHours(5);
        }
        return end > now ? end : null;
    }

    private Parsed Parse(FileInfo f)
    {
        if (_cache.TryGetValue(f.FullName, out var cached) && cached.FileTime == f.LastWriteTimeUtc) return cached;
        var p = new Parsed(f.LastWriteTimeUtc, new(), new());
        try
        {
            using var fs = new FileStream(f.FullName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var text = TranscriptParser.ReadText(fs, Math.Max(0, fs.Length - TailBytes), TailBytes);
            foreach (Match m in Hit.Matches(text))
                p.Hits.Add((m.Groups[2].Value, DateTimeOffset.FromUnixTimeSeconds(long.Parse(m.Groups[1].Value))));
            foreach (Match m in Stamp.Matches(text))
                if (TranscriptParser.TryTime(m.Groups[1].Value, out var t)) p.Stamps.Add(t);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            // Unreadable right now: treat as empty, the next change brings it back
        }
        _cache[f.FullName] = p;
        return p;
    }
}
