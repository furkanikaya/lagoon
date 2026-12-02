import AppKit
import SwiftUI

/// Fictional sessions used to render the README screenshots (no real project data).
enum Demo {
    static func sessions(now: Date = Date()) -> [SessionInfo] {
        func beats(_ minutesAgo: [Double]) -> [Date] { minutesAgo.map { now.addingTimeInterval(-$0 * 60) } }
        func plan(_ items: [String], done: Int, active: Bool) -> [PlanItem] {
            items.enumerated().map { i, c in
                PlanItem(content: c, status: i < done ? "completed" : (i == done && active ? "in_progress" : "pending"))
            }
        }
        let root = "/Users/demo/Code"

        var a = SessionInfo(id: "demo-a", path: URL(fileURLWithPath: "/tmp/a.jsonl"))
        a.rootCwd = "\(root)/acme-store"; a.cwd = "\(root)/acme-store/frontend"
        a.title = "Checkout page redesign"; a.model = "claude-opus-5-5"
        a.contextTokens = 92_000; a.promptCount = 3; a.turnToolCount = 27
        a.turnStart = now.addingTimeInterval(-4 * 60 - 12); a.lastKind = "tool_use"
        a.activityIcon = "pencil"; a.activityVerb = "Editing"; a.activity = "CartSummary.tsx"
        a.plan = plan(["Audit checkout flow", "Build cart summary", "Wire up payment form", "Add tests", "Polish"],
                      done: 2, active: true)
        a.beats = beats([0.1, 0.3, 0.4, 0.6, 0.9, 1.1, 1.2, 1.5, 1.6, 2.0, 2.2, 2.3, 2.4, 2.9, 3.1, 3.3, 3.6, 3.8, 4.0,
                         6.5, 6.7, 7.0, 9.8, 10.1, 10.2, 12.5])
        a.turnDurations = [3.2, 7.5, 2.1].map { $0 * 60 }
        a.status = .working; a.mtime = now

        var b = SessionInfo(id: "demo-b", path: URL(fileURLWithPath: "/tmp/b.jsonl"))
        b.rootCwd = "\(root)/api-server"; b.cwd = b.rootCwd
        b.title = "Rate limiter for the public API"; b.model = "claude-opus-5-5"
        b.contextTokens = 141_000; b.promptCount = 5; b.turnToolCount = 18
        b.turnStart = now.addingTimeInterval(-10 * 60 - 40); b.lastEventAt = now.addingTimeInterval(-3 * 60 - 5)
        b.lastKind = "end"; b.activityIcon = "checkmark.bubble.fill"; b.activityVerb = "Waiting for you"
        b.plan = plan(["Token bucket", "Redis store", "Middleware", "Load test"], done: 4, active: false)
        b.beats = beats([3.2, 3.4, 3.9, 4.4, 4.6, 5.0, 5.3, 6.1, 6.6, 7.2, 7.5, 8.8, 9.4, 10.3])
        b.turnDurations = [1.5, 6.2, 9.3, 2.4].map { $0 * 60 }
        b.status = .done; b.mtime = now.addingTimeInterval(-185)

        var c = SessionInfo(id: "demo-c", path: URL(fileURLWithPath: "/tmp/c.jsonl"))
        c.rootCwd = "\(root)/ml-pipeline"; c.cwd = c.rootCwd
        c.title = "Nightly retraining job"; c.model = "claude-sonnet-5-5"
        c.contextTokens = 178_000; c.promptCount = 9; c.turnToolCount = 41
        c.turnStart = now.addingTimeInterval(-22 * 60); c.lastKind = "tool_use"
        c.activityIcon = "questionmark.bubble.fill"; c.activityVerb = "Asking you"; c.activity = "Which GPU pool?"
        c.plan = plan(["Data checks", "Feature build", "Train", "Evaluate", "Deploy", "Alerting"], done: 2, active: true)
        c.beats = beats([2.5, 2.8, 3.0, 5.5, 6.0, 8.2, 8.4, 8.5, 11.0, 13.1, 13.6, 14.2])
        c.turnDurations = [2.2, 5.1, 11.4, 3.3, 14.0, 6.2, 0.6, 9.0].map { $0 * 60 }
        c.status = .stalled; c.mtime = now.addingTimeInterval(-150)

        var d = SessionInfo(id: "demo-d", path: URL(fileURLWithPath: "/tmp/d.jsonl"))
        d.rootCwd = "\(root)/docs-site"; d.cwd = d.rootCwd
        d.title = "Migrate docs to Astro"; d.model = "claude-haiku-5-5"
        d.contextTokens = 31_000; d.promptCount = 2; d.turnToolCount = 9
        d.turnStart = now.addingTimeInterval(-2 * 60 - 3); d.lastKind = "tool_use"
        d.activityIcon = "terminal.fill"; d.activityVerb = "Running command"; d.activity = "npm run build"
        d.plan = plan(["Scaffold", "Port pages", "Redirects"], done: 0, active: true)
        d.beats = beats([0.2, 0.5, 0.8, 1.0, 1.4, 1.7, 1.9])
        d.turnDurations = [5.4].map { $0 * 60 }
        d.status = .working; d.mtime = now

        return [a, b, c, d]
    }

    /// Renders README images into `dir`
    @MainActor
    static func renderScreenshots(to dir: String) {
        glassEnabled = false
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let st = SessionStore()
        st.sessions = sessions()
        st.resets = LimitResets(fiveHour: Date(timeIntervalSinceReferenceDate: (floor(Date().timeIntervalSinceReferenceDate / 3600) + 2) * 3600),
                                  fiveHourHit: false, weekly: nil)
        let notch = NotchGeometry(width: 190, height: 34)

        func render(_ name: String, height: CGFloat, setup: () -> Void) {
            setup()
            let v = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.05, green: 0.20, blue: 0.30),
                                        Color(red: 0.06, green: 0.42, blue: 0.48),
                                        Color(red: 0.36, green: 0.72, blue: 0.70)],
                               startPoint: .top, endPoint: .bottomTrailing)
                IslandView(store: st, notch: notch)
            }
            .frame(width: 760, height: height)
            let r = ImageRenderer(content: v)
            r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
            }
        }

        render("collapsed", height: 90) {
            st.expanded = false; st.celebration = nil; st.selectedID = "demo-a"
        }
        render("finished", height: 90) {
            st.celebration = .init(project: "api-server", start: Date().addingTimeInterval(-0.55))
        }
        render("expanded", height: 308) {
            st.celebration = nil; st.expanded = true; st.selectedID = "demo-a"
            st.expandedAt = Date().addingTimeInterval(-3)
        }
        render("expanded-page-2", height: 308) {
            st.selectedID = "demo-c"; st.expandedAt = Date().addingTimeInterval(-3)
        }
    }
}
