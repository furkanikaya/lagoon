import AppKit
import SwiftUI

/// Fictional sessions used to render the README screenshots and the demo video (no real project data).
enum Demo {
    static func sessions(now: Date = Date()) -> [SessionInfo] {
        func plan(_ items: [String], done: Int) -> [PlanItem] {
            items.enumerated().map { i, c in
                PlanItem(content: c, status: i < done ? "completed" : (i == done ? "in_progress" : "pending"))
            }
        }
        func make(_ name: String, _ title: String, tokens: Int, startedMinutesAgo: Double, quietMinutes: Double = 0,
                  kind: String, status: SessionStatus, plan: [PlanItem]) -> SessionInfo {
            var s = SessionInfo(id: name, path: URL(fileURLWithPath: "/tmp/\(name).jsonl"))
            s.rootCwd = "/Users/demo/Code/\(name)"; s.cwd = s.rootCwd
            s.title = title; s.contextTokens = tokens; s.model = "claude-opus-5-6"
            s.turnStart = now.addingTimeInterval(-startedMinutesAgo * 60)
            s.lastEventAt = now.addingTimeInterval(-quietMinutes * 60); s.mtime = s.lastEventAt!
            s.lastKind = kind; s.status = status; s.plan = plan
            return s
        }
        let store = make("acme-store", "Checkout page redesign", tokens: 92_000, startedMinutesAgo: 4.2,
                         kind: "tool_use", status: .working,
                         plan: plan(["Audit checkout flow", "Build cart summary", "Wire up the payment form",
                                     "Add tests", "Polish"], done: 2))
        let api = make("api-server", "Rate limiter for the public API", tokens: 141_000, startedMinutesAgo: 10.7,
                       quietMinutes: 3.1, kind: "end", status: .done,
                       plan: plan(["Token bucket", "Redis store", "Middleware", "Load test"], done: 4))
        var ml = make("ml-pipeline", "Nightly retraining job", tokens: 62_000, startedMinutesAgo: 22,
                      quietMinutes: 1.4, kind: "tool_use", status: .asking,
                      plan: plan(["Data checks", "Feature build", "Train", "Evaluate"], done: 2))
        ml.asking = true
        ml.activity = "Which GPU pool should I train on?"
        return [store, api, ml]
    }

    /// Renders the README images into `dir`
    @MainActor
    static func renderScreenshots(to dir: String) {
        glassEnabled = false
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let st = SessionStore()
        st.isDemo = true
        let notch = NotchGeometry(width: 190, height: 34)

        func render(_ name: String, height: CGFloat) {
            let v = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.05, green: 0.20, blue: 0.30),
                                        Color(red: 0.06, green: 0.42, blue: 0.48),
                                        Color(red: 0.36, green: 0.72, blue: 0.70)],
                               startPoint: .top, endPoint: .bottomTrailing)
                IslandView(store: st, notch: notch)
            }
            .frame(width: 640, height: height)
            let r = ImageRenderer(content: v)
            r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation,
               let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
            }
        }

        let all = sessions()
        st.sessions = Array(all.prefix(2))
        render("closed", height: 80)
        st.sessions = [all[2]]
        render("closed-question", height: 80)
        st.sessions = [all[1]]
        render("closed-done", height: 80)
        st.notice = .init(kind: .done, project: "api-server", start: Date().addingTimeInterval(-0.55))
        render("done", height: 80)
        st.notice = .init(kind: .asking, project: "ml-pipeline", start: Date().addingTimeInterval(-1))
        render("question", height: 80)

        st.notice = nil
        st.sessions = SessionStore.prioritized(all)
        st.expanded = true
        st.expandedAt = Date().addingTimeInterval(-3)
        render("open", height: 280)
        st.focus = 2
        render("open-compact", height: 280)
    }
}
