using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;

namespace Lagoon.Core;

/// <summary>Reads the state of a session from the end of its JSONL transcript.</summary>
public static class TranscriptParser
{
    private const int TailBytes = 4_000_000;
    private const int HeadBytes = 200_000;

    public static Session? Parse(string path, DateTime fileTime)
    {
        try
        {
            // Claude keeps writing to the file while we read it
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var s = new Session { Id = Path.GetFileNameWithoutExtension(path), FileTime = fileTime };
            s.RootCwd = FirstCwd(ReadText(fs, 0, HeadBytes));

            var start = Math.Max(0, fs.Length - TailBytes);
            var lines = ReadText(fs, start, TailBytes).Split('\n', StringSplitOptions.RemoveEmptyEntries);
            var agentName = "";
            foreach (var line in start > 0 ? lines.Skip(1) : lines) // the first line is cut when we start mid-file
            {
                using var doc = TryParse(line);
                if (doc is null || doc.RootElement.ValueKind != JsonValueKind.Object) continue;
                var obj = doc.RootElement;
                switch (Str(obj, "type"))
                {
                    case "custom-title":
                        if (Str(obj, "customTitle") is { Length: > 0 } title) s.Title = title;
                        break;
                    case "agent-name":
                        agentName = Str(obj, "agentName");
                        break;
                    case "last-prompt":
                        if (Str(obj, "lastPrompt") is { Length: > 0 } prompt) s.LastPrompt = prompt;
                        break;
                    case "user":
                        HandleMessage(obj, s, isUser: true);
                        break;
                    case "assistant":
                        HandleMessage(obj, s, isUser: false);
                        break;
                }
            }
            if (s.Title.Length == 0) s.Title = agentName;
            return s;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    public static string ReadText(FileStream fs, long offset, int max)
    {
        fs.Seek(offset, SeekOrigin.Begin);
        var buffer = new byte[(int)Math.Min(max, Math.Max(0, fs.Length - offset))];
        var read = 0;
        while (read < buffer.Length)
        {
            var n = fs.Read(buffer, read, buffer.Length - read);
            if (n == 0) break;
            read += n;
        }
        return Encoding.UTF8.GetString(buffer, 0, read);
    }

    public static bool TryTime(string text, out DateTimeOffset time) =>
        DateTimeOffset.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out time);

    private static string FirstCwd(string head)
    {
        foreach (var line in head.Split('\n', StringSplitOptions.RemoveEmptyEntries))
        {
            using var doc = TryParse(line);
            if (doc is not null && Str(doc.RootElement, "cwd") is { Length: > 0 } cwd) return cwd;
        }
        return "";
    }

    private static JsonDocument? TryParse(string line)
    {
        try { return JsonDocument.Parse(line); }
        catch (JsonException) { return null; }
    }

    private static void HandleMessage(JsonElement obj, Session s, bool isUser)
    {
        if (Flag(obj, "isSidechain")) return;
        if (Str(obj, "cwd") is { Length: > 0 } cwd) s.Cwd = cwd;
        if (Str(obj, "entrypoint") is { Length: > 0 } entry) s.Source = entry;
        DateTimeOffset? time = TryTime(Str(obj, "timestamp"), out var parsed) ? parsed : null;
        if (time is not null) s.LastEventAt = time;
        if (!obj.TryGetProperty("message", out var msg) || msg.ValueKind != JsonValueKind.Object) return;
        if (isUser) HandleUser(obj, msg, time, s);
        else HandleAssistant(msg, s);
    }

    private static void HandleUser(JsonElement obj, JsonElement msg, DateTimeOffset? time, Session s)
    {
        if (Flag(obj, "isMeta") || Flag(obj, "isCompactSummary")) return;
        string? text = null;
        if (msg.TryGetProperty("content", out var content) && content.ValueKind == JsonValueKind.String)
        {
            text = content.GetString();
        }
        else
        {
            foreach (var part in Items(msg, "content"))
            {
                var type = Str(part, "type");
                if (type == "tool_result")
                {
                    s.LastKind = EventKind.ToolResult;
                    return;
                }
                if (type == "text") text ??= Str(part, "text");
            }
        }
        if (text is null) return;
        if (text.StartsWith("[Request interrupted", StringComparison.Ordinal))
        {
            s.LastKind = EventKind.End;
            s.Interrupted = true;
            return;
        }
        if (text.StartsWith('<')) return; // command or system output
        s.PromptCount++;
        s.Interrupted = false;
        s.Asking = false;
        s.TurnStart = time;
        s.LastKind = EventKind.Prompt;
        s.LastPrompt = text;
        SetActivity(s, "Reading your prompt");
    }

    private static void HandleAssistant(JsonElement msg, Session s)
    {
        if (Str(msg, "model") is { Length: > 0 } model && !model.StartsWith('<')) s.Model = model;
        if (msg.TryGetProperty("usage", out var usage) && usage.ValueKind == JsonValueKind.Object)
        {
            var total = Int(usage, "input_tokens") + Int(usage, "cache_creation_input_tokens")
                        + Int(usage, "cache_read_input_tokens");
            if (total > 0) s.ContextTokens = total;
        }

        var sawTool = false;
        var sawText = false;
        foreach (var part in Items(msg, "content"))
        {
            switch (Str(part, "type"))
            {
                case "tool_use":
                    sawTool = true;
                    var name = ShortName(Str(part, "name"));
                    part.TryGetProperty("input", out var input);
                    if (ApplyPlan(name, input, s)) s.PlanPrompt = s.PromptCount;
                    s.Asking = name is "AskUserQuestion" or "ExitPlanMode";
                    Describe(Str(part, "name"), name, input, s);
                    break;
                case "text":
                    sawText = true;
                    break;
            }
        }
        if (sawTool)
        {
            s.LastKind = EventKind.ToolUse;
        }
        else if (sawText)
        {
            s.LastKind = EventKind.Text;
            SetActivity(s, "Writing a reply");
        }
        if (Str(msg, "stop_reason") is "end_turn" or "stop_sequence")
        {
            s.LastKind = EventKind.End;
            s.Interrupted = false;
        }
    }

    private static string ShortName(string name) =>
        name.StartsWith("mcp__", StringComparison.Ordinal) ? name[(name.LastIndexOf("__", StringComparison.Ordinal) + 2)..] : name;

    private static void SetActivity(Session s, string verb, string detail = "")
    {
        s.Verb = verb;
        s.Detail = detail;
    }

    /// <summary>Turns a tool call into plain language.</summary>
    private static void Describe(string fullName, string name, JsonElement input, Session s)
    {
        switch (name)
        {
            case "update_plan" or "TodoWrite" or "TaskCreate" or "TaskUpdate" or "TaskList" or "TaskGet"
                or "mark_chapter" or "MarkChapter" or "ToolSearch":
                return; // bookkeeping, not work
            case "wrap_up": SetActivity(s, "Wrapping up"); return;
            case "Bash" or "PowerShell":
                SetActivity(s, Str(input, "description") is { Length: > 0 } d ? d : "Running a command");
                return;
            case "Read": SetActivity(s, "Reading", FileName(input)); return;
            case "Edit" or "MultiEdit" or "NotebookEdit": SetActivity(s, "Editing", FileName(input)); return;
            case "Write": SetActivity(s, "Writing", FileName(input)); return;
            case "Grep" or "Glob": SetActivity(s, "Searching the code"); return;
            case "WebSearch": SetActivity(s, "Searching the web"); return;
            case "WebFetch": SetActivity(s, "Reading a web page"); return;
            case "Agent" or "Task": SetActivity(s, "Running a subagent"); return;
            case "Skill": SetActivity(s, "Loading a skill"); return;
            case "ExitPlanMode": SetActivity(s, "Asking you", "Plan ready for your review"); return;
            case "AskUserQuestion":
                var question = Items(input, "questions").Select(q => Str(q, "question")).FirstOrDefault() ?? "";
                SetActivity(s, "Asking you", question);
                return;
        }
        if (fullName.Contains("Browser") || fullName.Contains("chrome")) SetActivity(s, "Using the browser");
        else if (fullName.Contains("computer-use")) SetActivity(s, "Using the screen");
        else SetActivity(s, "Using a tool");
    }

    /// <summary>Follows Claude's plan and todo tools. Returns true when the plan was touched.</summary>
    private static bool ApplyPlan(string name, JsonElement input, Session s)
    {
        var plan = s.Plan;
        void Set(int i, string status)
        {
            if (i >= 0 && i < plan.Count) plan[i] = plan[i] with { Status = status };
        }

        switch (name)
        {
            case "update_plan":
                var items = Items(input, "items").ToList();
                if (items.Count > 0) plan = s.Plan = items.Select(ToItem).ToList();
                if (Flag(input, "advance"))
                {
                    Set(plan.FindIndex(p => p.IsActive), "completed");
                    Set(plan.FindIndex(p => p.IsPending), "in_progress");
                }
                foreach (var n in Items(input, "done"))
                {
                    if (n.ValueKind == JsonValueKind.Number && n.TryGetInt32(out var i)) Set(i - 1, "completed");
                }
                var next = (int)Int(input, "start");
                if (next >= 1 && next <= plan.Count)
                {
                    for (var i = 0; i < plan.Count; i++) if (plan[i].IsActive) Set(i, "pending");
                    Set(next - 1, "in_progress");
                }
                return true;
            case "wrap_up":
                if (plan.Count == 0) return false;
                for (var i = 0; i < plan.Count; i++) Set(i, "completed");
                return true;
            case "TodoWrite":
                s.Plan = Items(input, "todos").Select(ToItem).ToList();
                return true;
            case "TaskCreate":
                var subject = Str(input, "subject");
                if (subject.Length == 0) subject = Str(input, "description");
                plan.Add(new PlanItem(subject.Length > 0 ? subject : "Task", "pending"));
                return true;
            case "TaskUpdate":
                var id = Str(input, "taskId") is { Length: > 0 } taskId ? taskId : Str(input, "id");
                if (!int.TryParse(id, out var index) || Str(input, "status") is not { Length: > 0 } status) return false;
                Set(index - 1, status);
                return true;
            default:
                return false;
        }
    }

    private static PlanItem ToItem(JsonElement e)
    {
        var content = Str(e, "content");
        var status = Str(e, "status");
        return new PlanItem(content.Length > 0 ? content : Str(e, "activeForm"), status.Length > 0 ? status : "pending");
    }

    private static string FileName(JsonElement input)
    {
        var path = Str(input, "file_path");
        if (path.Length == 0) path = Str(input, "notebook_path");
        return path.Split('/', '\\').Last();
    }

    // Forgiving JSON access: a missing or oddly typed field is just empty

    private static string Str(JsonElement e, string key) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String
            ? v.GetString() ?? "" : "";

    private static bool Flag(JsonElement e, string key) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.True;

    private static long Int(JsonElement e, string key) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(key, out var v)
        && v.ValueKind == JsonValueKind.Number && v.TryGetInt64(out var n) ? n : 0;

    private static IEnumerable<JsonElement> Items(JsonElement e, string key) =>
        e.ValueKind == JsonValueKind.Object && e.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.Array
            ? v.EnumerateArray().ToList() : Enumerable.Empty<JsonElement>();
}
