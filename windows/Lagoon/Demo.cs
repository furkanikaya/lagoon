using System;
using System.Collections.Generic;
using System.Linq;
using Lagoon.Core;

namespace Lagoon;

/// <summary>Fictional sessions for <c>Lagoon.exe --demo</c>.</summary>
public static class Demo
{
    public static List<Session> Sessions(DateTimeOffset now) => new()
    {
        new Session
        {
            Id = "demo-1", RootCwd = @"C:\Code\acme-store", PromptCount = 1, PlanPrompt = 1,
            ContextTokens = 62_000, TurnStart = now.AddMinutes(-4), LastEventAt = now, LastKind = EventKind.ToolUse,
            Plan = Plan(2, "Read the checkout code", "Build the cart summary", "Wire up the payment form",
                "Add tests", "Update the docs"),
        },
        new Session
        {
            Id = "demo-2", RootCwd = @"C:\Code\api-server", PromptCount = 1, PlanPrompt = 1,
            ContextTokens = 141_000, TurnStart = now.AddMinutes(-10), LastEventAt = now.AddMinutes(-3),
            LastKind = EventKind.End, Plan = Plan(4, "Find the slow query", "Add an index", "Cache results", "Run tests"),
        },
        new Session
        {
            Id = "demo-3", RootCwd = @"C:\Code\ml-pipeline", PromptCount = 1, Title = "Train the new ranking model",
            ContextTokens = 38_000, TurnStart = now.AddMinutes(-6), LastEventAt = now.AddMinutes(-1),
            LastKind = EventKind.ToolUse, Asking = true, Verb = "Asking you", Detail = "Which GPU pool should I train on?",
        },
    };

    private static List<PlanItem> Plan(int done, params string[] tasks) =>
        tasks.Select((t, i) => new PlanItem(t, i < done ? "completed" : i == done ? "in_progress" : "pending")).ToList();
}
