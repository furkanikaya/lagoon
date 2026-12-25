using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using Lagoon.Core;

// Plain checks without a test framework: dotnet run --project Tests
var failures = 0;
var now = DateTimeOffset.UtcNow;
var root = Path.Combine(Path.GetTempPath(), "lagoon-tests-" + Guid.NewGuid().ToString("N"));
Directory.CreateDirectory(root);

try
{
    Statuses();
    Plans();
    Parsing();
    Order();
    Notices();
    Limits();
    Rows();
    Store();
}
finally
{
    Directory.Delete(root, recursive: true);
}
Console.WriteLine(failures == 0 ? "All checks passed" : $"{failures} checks failed");
return failures == 0 ? 0 : 1;

void Check<T>(string what, T actual, T expected)
{
    if (EqualityComparer<T>.Default.Equals(actual, expected)) return;
    failures++;
    Console.WriteLine($"FAIL {what}: got \"{actual}\", expected \"{expected}\"");
}

// Transcript building blocks

string Line(double minutesAgo, string type, object message, bool meta = false) => JsonSerializer.Serialize(new
{
    type, message, isMeta = meta, cwd = @"C:\Code\acme-store", entrypoint = "claude-desktop",
    timestamp = now.AddMinutes(-minutesAgo).ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'"),
});

string Prompt(double ago, string text) => Line(ago, "user", new { content = text });

string Tool(double ago, string name, object input) => Line(ago, "assistant", new
{
    model = "claude", stop_reason = "tool_use",
    usage = new { input_tokens = 1000, cache_read_input_tokens = 99_000, cache_creation_input_tokens = 0 },
    content = new[] { new { type = "tool_use", name, input } },
});

string End(double ago) => Line(ago, "assistant", new
{
    stop_reason = "end_turn", content = new[] { new { type = "text", text = "All done" } },
});

Session Read(params string[] lines)
{
    var path = Path.Combine(root, Guid.NewGuid() + ".jsonl");
    File.WriteAllLines(path, lines);
    var s = TranscriptParser.Parse(path, File.GetLastWriteTimeUtc(path))!;
    File.Delete(path);
    s.Status = s.ComputeStatus(now);
    return s;
}

Session Make(string id, SessionStatus status, double ago)
{
    var s = new Session { Id = id, RootCwd = "/code/" + id, LastEventAt = now.AddMinutes(-ago) };
    s.LastKind = status is SessionStatus.Done or SessionStatus.Idle ? EventKind.End : EventKind.ToolUse;
    s.Asking = status == SessionStatus.Asking;
    s.Status = status;
    return s;
}

// Checks

void Statuses()
{
    var working = Read(Prompt(4, "Fix it"), Tool(0.2, "Edit", new { file_path = @"C:\Code\acme-store\src\Cart.tsx" }));
    Check("working", working.Status, SessionStatus.Working);
    Check("working headline", working.Headline(now), "Editing Cart.tsx");
    Check("working time", working.TimeLabel(now), "4m");

    var question = new { questions = new[] { new { question = "Which color?" } } };
    var asking = Read(Prompt(9, "Fix it"), Tool(8, "AskUserQuestion", question));
    Check("asking", asking.Status, SessionStatus.Asking);
    Check("asking headline", asking.Headline(now), "Which color?");

    var stalled = Read(Prompt(9, "Fix it"), Tool(5.5, "Bash", new { description = "Run tests" }));
    Check("stalled", stalled.Status, SessionStatus.Stalled);
    Check("stalled headline", stalled.Headline(now), "Quiet for 5m, may need you");

    var done = Read(Prompt(10.5, "Fix it"), End(3.2));
    Check("done", done.Status, SessionStatus.Done);
    Check("done headline", done.Headline(now), "Done in 7m");
    Check("done time", done.TimeLabel(now), "3m ago");
    Check("old done is idle", Read(Prompt(50, "Fix it"), End(40)).Status, SessionStatus.Idle);

    var stopped = Read(Prompt(4, "Fix it"), Line(1, "user", new { content = "[Request interrupted by user]" }));
    Check("stopped headline", stopped.Headline(now), "Stopped");
}

void Plans()
{
    var plan = new { items = new[] { new { content = "One", status = "in_progress" }, new { content = "Two", status = "pending" } } };
    var first = Read(Prompt(4, "Go"), Tool(3, "mcp__ccd_turn__update_plan", plan));
    Check("current task", first.CurrentTask, "One");

    var advanced = Read(Prompt(4, "Go"), Tool(3, "mcp__ccd_turn__update_plan", plan),
        Tool(0.1, "mcp__ccd_turn__update_plan", new { advance = true }));
    Check("advance completes", advanced.CompletedTasks, 1);
    Check("advance starts next", advanced.Headline(now), "Two");

    var stale = Read(Prompt(9, "Go"), Tool(8, "mcp__ccd_turn__update_plan", plan), Prompt(1, "Something else"),
        Tool(0.1, "Edit", new { file_path = "/a/y.ts" }));
    Check("old plan is ignored", stale.Headline(now), "Editing y.ts");

    var tasks = Read(Prompt(4, "Go"), Tool(3, "TaskCreate", new { subject = "A" }), Tool(2, "TaskCreate", new { subject = "B" }),
        Tool(0.1, "TaskUpdate", new { taskId = "1", status = "completed" }));
    Check("task tools", (tasks.Tasks.Count, tasks.CompletedTasks), (2, 1));
}

void Parsing()
{
    var s = Read("not json", "[]", """{"type":"custom-title","customTitle":"Checkout"}""", Prompt(4, "Fix it"),
        Line(3, "user", new { content = "<system>noise</system>" }), Line(3, "user", new { content = "hidden" }, meta: true),
        Tool(0.1, "Read", new { file_path = 42 }));
    Check("title", s.Title, "Checkout");
    Check("project", s.Project, "acme-store");
    Check("prompts", s.PromptCount, 1);
    Check("tokens", s.ContextTokens, 100_000L);
    Check("context use", Settings.ContextUse(s, 0), 0.5);
    Check("context use with a fixed window", Settings.ContextUse(s, 400_000), 0.25);
}

void Order()
{
    var sorted = SessionStore.Prioritized(new[]
    {
        Make("done", SessionStatus.Done, 1), Make("old-work", SessionStatus.Working, 1.2),
        Make("ask", SessionStatus.Asking, 9), Make("work", SessionStatus.Working, 0.1), Make("quiet", SessionStatus.Stalled, 5),
    });
    Check("order", string.Join(" ", sorted.Select(s => s.Id)), "ask work old-work quiet done");
}

void Notices()
{
    var store = new SessionStore(root);
    var seen = new List<string>();
    store.Noticed += n => seen.Add($"{n.Left} {n.Right}");
    store.Apply(new[] { Make("a", SessionStatus.Working, 0.1), Make("b", SessionStatus.Working, 0.2) }, now);
    Check("nothing to announce at first", seen.Count, 0);
    store.KeepOrder = true;
    store.Apply(new[] { Make("a", SessionStatus.Done, 0.1), Make("b", SessionStatus.Asking, 0.1) }, now);
    Check("notices", string.Join(", ", seen), "Done a, Question b");
    Check("rows stay put while open", string.Join(" ", store.Sessions.Select(s => s.Id)), "a b");
    Check("lead", store.Lead?.Id, "b");

    store.Apply(new[] { Make("a", SessionStatus.Working, 0.1) }, now);
    var stopped = Make("a", SessionStatus.Done, 0.1);
    stopped.Interrupted = true;
    store.Apply(new[] { stopped }, now);
    Check("no party when you stop it", seen.Count, 2);
}

void Limits()
{
    var day = new DateTimeOffset(2026, 1, 5, 0, 0, 0, TimeSpan.Zero);
    var stamps = new[] { day.AddHours(8.5), day.AddHours(12), day.AddHours(13.2) };
    Check("chained windows", LimitScanner.EstimateWindowEnd(stamps, day.AddHours(14)), day.AddHours(18));
    Check("no open window", LimitScanner.EstimateWindowEnd(stamps, day.AddHours(19)), null);

    var at = DateTimeOffset.FromUnixTimeSeconds(now.AddHours(2).ToUnixTimeSeconds());
    var path = Path.Combine(root, "limit.jsonl");
    File.WriteAllText(path, $$"""{"resetsAt":{{at.ToUnixTimeSeconds()}},"rateLimitType":"five_hour"}""");
    var resets = new LimitScanner().Scan(new[] { new FileInfo(path) }, now);
    Check("limit hit", resets.BlockedUntil, at);
    File.Delete(path);
}

void Rows()
{
    for (var count = 1; count <= SessionStore.MaxRows; count++)
    {
        for (var y = 0.0; y < Layout.OpenHeight(count); y += 0.5)
        {
            // Wherever the pointer rests, the open row must settle instead of flickering
            var focus = 0;
            for (var i = 0; i < 10; i++)
            {
                var row = Layout.RowAt(y, focus, count);
                if (row >= 0) focus = row;
            }
            var next = Layout.RowAt(y, focus, count);
            Check($"steady at {y} of {count}", next < 0 || next == focus, true);
        }
    }
}

void Store()
{
    var projects = Path.Combine(root, "projects");
    var folder = Directory.CreateDirectory(Path.Combine(projects, "acme")).FullName;
    File.WriteAllLines(Path.Combine(folder, "old.jsonl"), new[] { Prompt(20, "Old chat"), End(15) });
    File.WriteAllLines(Path.Combine(folder, "new.jsonl"), new[] { Prompt(4, "New chat"), Tool(0.1, "Grep", new { }) });
    var store = new SessionStore(projects);
    store.RefreshAsync().GetAwaiter().GetResult();
    Check("one line per project", store.Sessions.Count, 1);
    Check("the latest chat wins", store.Sessions.FirstOrDefault()?.Id, "new");
}
