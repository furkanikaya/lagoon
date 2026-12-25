using System;
using System.Linq;
using System.Threading;
using System.Windows;
using Lagoon.UI;

namespace Lagoon;

public static class Program
{
    [STAThread]
    public static void Main(string[] args)
    {
        using var single = new Mutex(true, "Lagoon.SingleInstance", out var isFirst);
        if (!isFirst) return;
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        var window = new IslandWindow(demo: args.Contains("--demo"));
        // Inside Startup, so that awaited work comes back to the UI thread
        app.Startup += (_, _) => window.Start();
        app.Run();
    }
}
