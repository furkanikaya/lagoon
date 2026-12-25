import Foundation
import AppKit
import SwiftUI

// MARK: - Data model

struct PlanItem: Equatable {
    var content: String
    var status: String // pending | in_progress | completed
}

enum SessionStatus: Equatable {
    case asking   // a question is on screen, Claude can't go on without you
    case working
    case stalled  // mid-turn but quiet: a long command or a pending approval
    case done
    case idle

    var color: Color {
        switch self {
        case .asking, .stalled: return waitYellow
        case .working: return claudeOrange
        case .done: return doneGreen
        case .idle: return .gray
        }
    }

    /// Order in the island: a question first, then running work, finished sessions at the bottom
    var rank: Int {
        switch self {
        case .asking: return 0
        case .working: return 1
        case .stalled: return 2
        case .done: return 3
        case .idle: return 4
        }
    }
}

struct SessionInfo: Identifiable, Equatable {
    let id: String
    var path: URL
    var created: Date = .distantPast
    var mtime: Date = .distantPast
    var cwd: String = ""
    var title: String = ""
    var model: String = ""
    var contextTokens: Int = 0
    var lastPrompt: String = ""
    var promptCount: Int = 0
    var turnToolCount: Int = 0
    var turnStart: Date?
    var lastEventAt: Date?
    var plan: [PlanItem] = []
    var planPrompt = 0             // the prompt that last touched the plan
    var activity: String = ""      // detail (file name, description)
    var activityVerb: String = ""  // "Editing", "Running command"...
    var rootCwd: String = ""       // folder the session started in
    var interrupted = false        // the last turn was stopped by the user
    var asking = false             // the last tool call is a question for the user
    var lastKind: String = "" // prompt | tool_use | tool_result | text | end
    var source: String = ""
    var status: SessionStatus = .idle

    /// Chat title from Claude, falling back to the last prompt
    var displayName: String {
        let t = title.isEmpty ? lastPrompt : title
        return t.isEmpty ? project : t
    }

    /// Root project folder (even when working in a subfolder)
    var rootProject: String {
        let c = rootCwd.isEmpty ? cwd : rootCwd
        return c.isEmpty ? project : URL(fileURLWithPath: c).lastPathComponent
    }

    var project: String {
        if cwd.isEmpty {
            return path.deletingLastPathComponent().lastPathComponent
                .split(separator: "-").last.map(String.init) ?? "?"
        }
        return URL(fileURLWithPath: cwd).lastPathComponent
    }

    /// The task list of the current prompt; a leftover list from an earlier prompt doesn't count
    var tasks: [PlanItem] { planPrompt == promptCount ? plan : [] }
    var completedSteps: Int { tasks.filter { $0.status == "completed" }.count }

    /// The task Claude is on: the one in progress, or the next one up
    var currentTask: String? {
        (tasks.first { $0.status == "in_progress" } ?? tasks.first { $0.status == "pending" })?.content
    }

    /// How long the last turn ran, once it's over
    var turnDuration: TimeInterval? {
        guard lastKind == "end", let start = turnStart, let end = lastEventAt, end >= start else { return nil }
        return end.timeIntervalSince(start)
    }

    /// The one sentence the island shows for this session
    func headline(now: Date) -> String {
        switch status {
        case .asking:
            return activity.isEmpty ? "Has a question for you" : activity
        case .stalled:
            return "Quiet for \(fmtShort(now.timeIntervalSince(activeAt))), may need you"
        case .working:
            if let t = currentTask, !t.isEmpty { return t }
            let a = [activityVerb, activity].filter { !$0.isEmpty }.joined(separator: " ")
            return a.isEmpty ? "Working" : a
        case .done, .idle:
            if interrupted { return "Stopped" }
            if let d = turnDuration { return "Done in \(fmtShort(d))" }
            return lastKind == "end" ? "Done" : "Idle"
        }
    }

    /// Working: time on this prompt. Otherwise: how long ago something last happened.
    func timeLabel(now: Date) -> String {
        if status == .working { return turnStart.map { fmtShort(now.timeIntervalSince($0)) } ?? "" }
        let age = now.timeIntervalSince(activeAt)
        return age < 60 ? "just now" : fmtShort(age) + " ago"
    }

    /// Last real event. The file date isn't enough: Claude also touches transcripts of old chats.
    var activeAt: Date { lastEventAt ?? mtime }

    func computeStatus(now: Date) -> SessionStatus {
        let age = now.timeIntervalSince(activeAt)
        if lastKind == "end" { return age < 30 * 60 ? .done : .idle }
        if asking && lastKind == "tool_use" { return .asking }
        if age < 90 { return .working }
        if age < 30 * 60 { return .stalled }
        return .idle
    }
}

// MARK: - Transcript parser

enum TranscriptParser {
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func parse(url: URL, mtime: Date, created: Date) -> SessionInfo? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        let maxRead: UInt64 = 4_000_000
        let start = size > maxRead ? size - maxRead : 0
        try? fh.seek(toOffset: start)
        guard let data = try? fh.readToEnd() else { return nil }

        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        if start > 0, !lines.isEmpty { lines.removeFirst() } // partial line

        var s = SessionInfo(id: url.deletingPathExtension().lastPathComponent, path: url)
        s.mtime = mtime
        s.created = created
        try? fh.seek(toOffset: 0)
        if let head = try? fh.read(upToCount: 200_000),
           case let str = String(decoding: head, as: UTF8.self),
           let r = str.range(of: #""cwd":"((?:[^"\\]|\\.)*)""#, options: .regularExpression) {
            let raw = String(str[r]).dropFirst(7).dropLast()
            s.rootCwd = raw.replacingOccurrences(of: "\\/", with: "/")
        }
        var agentName = ""

        for line in lines {
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
            let type = obj["type"] as? String ?? ""

            switch type {
            case "custom-title":
                if let t = obj["customTitle"] as? String, !t.isEmpty { s.title = t }
            case "agent-name":
                if let t = obj["agentName"] as? String { agentName = t }
            case "last-prompt":
                if let p = obj["lastPrompt"] as? String, !p.isEmpty { s.lastPrompt = p }
            case "user", "assistant":
                if obj["isSidechain"] as? Bool == true { continue }
                if let c = obj["cwd"] as? String, !c.isEmpty { s.cwd = c }
                if let e = obj["entrypoint"] as? String { s.source = e }
                let ts = (obj["timestamp"] as? String).flatMap { iso.date(from: $0) }
                if let ts { s.lastEventAt = ts }
                guard let msg = obj["message"] as? [String: Any] else { continue }
                if type == "user" {
                    handleUser(obj: obj, msg: msg, ts: ts, s: &s)
                } else {
                    handleAssistant(msg: msg, s: &s)
                }
            default:
                break
            }
        }
        if s.title.isEmpty { s.title = agentName }
        return s
    }

    private static func handleUser(obj: [String: Any], msg: [String: Any], ts: Date?, s: inout SessionInfo) {
        if obj["isMeta"] as? Bool == true || obj["isCompactSummary"] as? Bool == true { return }
        var text: String?
        var hasToolResult = false
        if let str = msg["content"] as? String {
            text = str
        } else if let arr = msg["content"] as? [[String: Any]] {
            for part in arr {
                let t = part["type"] as? String
                if t == "tool_result" { hasToolResult = true }
                if t == "text", let tx = part["text"] as? String, text == nil { text = tx }
            }
        }
        if hasToolResult {
            s.lastKind = "tool_result"
            return
        }
        guard let text else { return }
        if text.hasPrefix("[Request interrupted") {
            s.lastKind = "end"
            s.interrupted = true
            setAct(&s, "Interrupted", "")
            return
        }
        if text.hasPrefix("<") { return } // command / system output
        s.promptCount += 1
        s.turnToolCount = 0
        s.interrupted = false
        s.asking = false
        s.turnStart = ts
        s.lastKind = "prompt"
        setAct(&s, "Reading your prompt", "")
        s.lastPrompt = text
    }

    private static func handleAssistant(msg: [String: Any], s: inout SessionInfo) {
        if let m = msg["model"] as? String, !m.hasPrefix("<") { s.model = m }
        if let u = msg["usage"] as? [String: Any] {
            let total = (u["input_tokens"] as? Int ?? 0)
                + (u["cache_creation_input_tokens"] as? Int ?? 0)
                + (u["cache_read_input_tokens"] as? Int ?? 0)
            if total > 0 { s.contextTokens = total }
        }
        let stop = msg["stop_reason"] as? String
        guard let content = msg["content"] as? [[String: Any]] else { return }
        var sawTool = false
        var sawText = false
        for part in content {
            switch part["type"] as? String {
            case "tool_use":
                sawTool = true
                let name = part["name"] as? String ?? "?"
                let input = part["input"] as? [String: Any] ?? [:]
                s.turnToolCount += 1
                let before = s.plan
                applyPlan(name: name, input: input, s: &s)
                if s.plan != before { s.planPrompt = s.promptCount }
                s.asking = asksUser(name)
                if let d = describe(name: name, input: input) { setAct(&s, d.0, d.1) }
            case "text":
                sawText = true
            default:
                break
            }
        }
        if sawTool { s.lastKind = "tool_use" }
        else if sawText { s.lastKind = "text"; setAct(&s, "Writing a reply", "") }
        if stop == "end_turn" || stop == "stop_sequence" {
            s.lastKind = "end"
            s.interrupted = false
        }
    }

    private static func shortName(_ name: String) -> String {
        if name.hasPrefix("mcp__") {
            return name.components(separatedBy: "__").last ?? name
        }
        return name
    }

    private static func setAct(_ s: inout SessionInfo, _ verb: String, _ detail: String) {
        s.activityVerb = verb
        s.activity = detail
    }

    private static func file(_ input: [String: Any]) -> String {
        ((input["file_path"] as? String) ?? (input["notebook_path"] as? String) ?? "")
            .split(separator: "/").last.map(String.init) ?? ""
    }

    /// Tools that stop and wait for the user
    private static func asksUser(_ name: String) -> Bool {
        ["AskUserQuestion", "ExitPlanMode"].contains(shortName(name))
    }

    /// Turns a tool call into plain language: (verb, detail)
    private static func describe(name: String, input: [String: Any]) -> (String, String)? {
        let short = shortName(name)
        let desc = (input["description"] as? String) ?? ""
        switch short {
        case "update_plan", "TodoWrite", "TaskCreate", "TaskUpdate", "TaskList", "TaskGet",
             "mark_chapter", "ToolSearch", "wrap_up_status":
            return nil
        case "wrap_up": return ("Wrapping up", "")
        case "Bash": return desc.isEmpty ? ("Running a command", "") : (desc, "")
        case "Read": return ("Reading", file(input))
        case "Edit", "MultiEdit", "NotebookEdit": return ("Editing", file(input))
        case "Write": return ("Writing", file(input))
        case "Grep", "Glob": return ("Searching the code", "")
        case "WebSearch": return ("Searching the web", "")
        case "WebFetch": return ("Reading a web page", "")
        case "Agent", "Task": return ("Running a subagent", "")
        case "Skill": return ("Loading a skill", "")
        case "Artifact": return ("Building a page", "")
        case "AskUserQuestion":
            let q = (input["questions"] as? [[String: Any]])?.first?["question"] as? String
            return ("Asking you", q ?? "")
        case "ExitPlanMode": return ("Asking you", "Plan ready for your review")
        default: break
        }
        if name.contains("Browser") || name.contains("chrome") { return ("Using the browser", "") }
        if name.contains("computer-use") { return ("Using the screen", "") }
        if name.contains("Simulator") { return ("Testing in the simulator", "") }
        return ("Using a tool", "")
    }

    private static func applyPlan(name: String, input: [String: Any], s: inout SessionInfo) {
        let short = shortName(name)
        switch short {
        case "update_plan":
            if let items = input["items"] as? [[String: Any]] {
                s.plan = items.map {
                    PlanItem(content: $0["content"] as? String ?? "", status: $0["status"] as? String ?? "pending")
                }
            }
            if input["advance"] as? Bool == true {
                if let i = s.plan.firstIndex(where: { $0.status == "in_progress" }) {
                    s.plan[i].status = "completed"
                }
                if let j = s.plan.firstIndex(where: { $0.status == "pending" }) {
                    s.plan[j].status = "in_progress"
                }
            }
            if let done = input["done"] as? [Int] {
                for n in done where n >= 1 && n <= s.plan.count { s.plan[n - 1].status = "completed" }
            }
            if let st = input["start"] as? Int, st >= 1, st <= s.plan.count {
                for i in s.plan.indices where s.plan[i].status == "in_progress" { s.plan[i].status = "pending" }
                s.plan[st - 1].status = "in_progress"
            }
        case "wrap_up":
            for i in s.plan.indices { s.plan[i].status = "completed" }
        case "TodoWrite":
            if let todos = input["todos"] as? [[String: Any]] {
                s.plan = todos.map {
                    PlanItem(content: ($0["content"] as? String) ?? ($0["activeForm"] as? String) ?? "",
                             status: $0["status"] as? String ?? "pending")
                }
            }
        case "TaskCreate":
            let subj = (input["subject"] as? String) ?? (input["description"] as? String) ?? "Task"
            s.plan.append(PlanItem(content: subj, status: "pending"))
        case "TaskUpdate":
            if let idStr = (input["taskId"] as? String) ?? (input["id"] as? String),
               let n = Int(idStr), n >= 1, n <= s.plan.count,
               let st = input["status"] as? String {
                s.plan[n - 1].status = st
            }
        default: break
        }
    }
}

// MARK: - Session store

final class SessionStore: ObservableObject {
    static let maxRows = 5

    @Published var sessions: [SessionInfo] = []
    @Published var expanded = false {
        didSet {
            guard expanded, !oldValue else { return }
            expandedAt = Date()
            focus = 0 // the list is sorted, so the first row matters most
        }
    }
    @Published var expandedAt = Date()
    /// Index of the open row. Fractional while the highlight glides between two rows.
    @Published var focus: Double = 0
    @Published var now = Date()
    @Published var notice: Notice?
    @Published var toast: Toast?
    @Published var resets = LimitResets()
    /// 0 = auto, 1 = 200K, 2 = 1M, 3 = 400K
    @Published var limitMode: Int = UserDefaults.standard.integer(forKey: "limitMode") {
        didSet { UserDefaults.standard.set(limitMode, forKey: "limitMode") }
    }

    /// Called after a click brought another app forward
    var onLeave: () -> Void = {}

    /// Short message in the closed island: a session finished or has a question
    struct Notice: Equatable {
        enum Kind: Equatable { case done, asking }
        var kind: Kind
        var project: String
        var start = Date()
    }

    /// Glass toast under the island (Compact feedback)
    struct Toast: Equatable {
        enum Phase: Equatable { case loading, success, failure }
        var phase: Phase
        var title: String
        var detail: String
        var id = UUID()
        var since = Date()
    }

    private var resetsScannedAt = Date.distantPast
    private var prevStatus: [String: SessionStatus] = [:]
    private var cache: [String: SessionInfo] = [:]
    private let queue = DispatchQueue(label: "lagoon.scan", qos: .userInitiated)
    private var scanning = false

    var focused: SessionInfo? {
        let i = Int(focus.rounded())
        return sessions.indices.contains(i) ? sessions[i] : sessions.first
    }

    /// Demo renders ignore the user's own context setting
    var isDemo = false

    func contextLimit(for s: SessionInfo) -> Int {
        if isDemo { return 200_000 }
        switch limitMode {
        case 1: return 200_000
        case 2: return 1_000_000
        case 3: return 400_000
        default:
            // Nothing on disk records the window size, so step up as usage passes each common size
            if s.model.contains("[1m]") || s.contextTokens > 400_000 { return 1_000_000 }
            return s.contextTokens > 200_000 ? 400_000 : 200_000
        }
    }

    func contextUse(_ s: SessionInfo) -> Double {
        min(1, Double(s.contextTokens) / Double(max(1, contextLimit(for: s))))
    }

    /// The session the closed island speaks for: the most important one
    var lead: SessionInfo? { sessions.min { $0.status.rank < $1.status.rank } }

    // MARK: Actions

    /// Brings the app this session runs in to the front
    func open(_ s: SessionInfo) {
        if activateApp(for: s) { onLeave() }
        else { flash(Toast(phase: .failure, title: "Couldn't find Claude", detail: "Is the app still open?")) }
    }

    /// Claude has no external API for /compact: copy the command, bring the right app forward,
    /// and say what to do next with a toast that loads, then turns into the result.
    func requestCompact(_ s: SessionInfo) {
        let id = UUID()
        toast = Toast(phase: .loading, title: "Preparing /compact…", detail: "", id: id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.toast?.id == id else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("/compact", forType: .string)
            if self.activateApp(for: s) {
                self.flash(Toast(phase: .success, title: "/compact copied",
                                 detail: "Paste it in \(s.rootProject), then press Return", id: id))
            } else {
                self.flash(Toast(phase: .failure, title: "Couldn't find Claude",
                                 detail: "/compact is copied, paste it yourself", id: id))
            }
        }
    }

    private func flash(_ t: Toast) {
        toast = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.4) { [weak self] in
            if self?.toast?.id == t.id { self?.toast = nil }
        }
    }

    private func activateApp(for s: SessionInfo) -> Bool {
        let ids: [String]
        if s.source.contains("desktop") { ids = ["com.anthropic.claudefordesktop"] }
        else if s.source.contains("vscode") { ids = ["com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92"] }
        else {
            ids = ["com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.apple.Terminal",
                   "com.microsoft.VSCode"]
        }
        guard let url = ids.lazy
            .compactMap({ NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.bundleURL }).first
        else { return false }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg)
        return true
    }

    // MARK: Refresh

    func refresh() {
        if scanning { return }
        scanning = true
        let cacheSnapshot = cache
        let due = Date().timeIntervalSince(resetsScannedAt) > 60
        queue.async { [weak self] in
            let (list, newCache) = Self.scan(cache: cacheSnapshot)
            let resets = due ? ResetScanner.scan(root: Self.projectsRoot) : nil
            DispatchQueue.main.async {
                guard let self else { return }
                if let resets { self.resets = resets; self.resetsScannedAt = Date() }
                self.scanning = false
                self.cache = newCache
                self.now = Date()
                self.apply(list)
            }
        }
    }

    private func apply(_ scanned: [SessionInfo]) {
        let now = Date()
        var list = scanned
        for i in list.indices { list[i].status = list[i].computeStatus(now: now) }

        for s in list {
            guard let prev = prevStatus[s.id], prev != s.status else { continue }
            if s.status == .asking {
                show(Notice(kind: .asking, project: s.rootProject))
            } else if s.status == .done, prev != .idle, !s.interrupted {
                show(Notice(kind: .done, project: s.rootProject))
            }
        }
        prevStatus = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0.status) })

        if expanded {
            // Rows never swap places under the pointer; newcomers go to the end
            let order = Dictionary(uniqueKeysWithValues: sessions.enumerated().map { ($1.id, $0) })
            list.sort { (order[$0.id] ?? .max, $1.activeAt) < (order[$1.id] ?? .max, $0.activeAt) }
        } else {
            list = Self.prioritized(list)
        }
        sessions = Array(list.prefix(Self.maxRows))
        focus = min(focus, Double(max(0, sessions.count - 1)))
    }

    static func prioritized(_ list: [SessionInfo]) -> [SessionInfo] {
        list.sorted { ($0.status.rank, $1.activeAt) < ($1.status.rank, $0.activeAt) }
    }

    private func show(_ n: Notice) {
        notice = n
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
            if self?.notice == n { self?.notice = nil }
        }
    }

    static var projectsRoot: URL {
        if let dir = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !dir.isEmpty {
            return URL(fileURLWithPath: dir).appendingPathComponent("projects")
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
    }

    private static func scan(cache: [String: SessionInfo]) -> ([SessionInfo], [String: SessionInfo]) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .creationDateKey, .isDirectoryKey]
        guard let dirs = try? fm.contentsOfDirectory(at: projectsRoot, includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles]) else { return ([], cache) }
        var files: [(URL, Date, Date)] = []
        for dir in dirs {
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                  let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys,
                                                          options: [.skipsHiddenFiles]) else { continue }
            for f in items where f.pathExtension == "jsonl" {
                let rv = try? f.resourceValues(forKeys: Set(keys))
                files.append((f, rv?.contentModificationDate ?? .distantPast, rv?.creationDate ?? .distantPast))
            }
        }
        let now = Date()
        var active = files.filter { now.timeIntervalSince($0.1) < 45 * 60 }
        if active.isEmpty, let latest = files.max(by: { $0.1 < $1.1 }) { active = [latest] }
        active.sort { $0.1 > $1.1 }
        active = Array(active.prefix(10))

        var newCache: [String: SessionInfo] = [:]
        var result: [SessionInfo] = []
        for (url, mtime, created) in active {
            let key = url.path
            if let c = cache[key], c.mtime == mtime {
                newCache[key] = c
                result.append(c)
            } else if var s = TranscriptParser.parse(url: url, mtime: mtime, created: created) {
                // Very long turns push their own start out of the part we read; remember it
                if s.turnStart == nil { s.turnStart = cache[key]?.turnStart }
                newCache[key] = s
                result.append(s)
            }
        }
        // One card per environment: a compacted, resumed or rewound chat continues in a new
        // transcript file, so keep only the most recently active session for each folder
        var latest: [String: SessionInfo] = [:]
        for s in result {
            let key = s.rootCwd.isEmpty ? (s.cwd.isEmpty ? s.id : s.cwd) : s.rootCwd
            if let cur = latest[key], cur.activeAt >= s.activeAt { continue }
            latest[key] = s
        }
        // Nothing recent: keep the last session so the island is never blank
        let all = latest.values.sorted { $0.activeAt > $1.activeAt }
        let recent = all.filter { now.timeIntervalSince($0.activeAt) < 45 * 60 }
        return (recent.isEmpty ? Array(all.prefix(1)) : recent, newCache)
    }
}

// MARK: - Formatting

func fmtTokens(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1_000_000) }
    if n >= 1000 { return String(format: "%.1fk", Double(n) / 1000) }
    return "\(n)"
}

/// Calm, minute-level durations: "<1m", "7m", "2h", "3d"
func fmtShort(_ t: TimeInterval) -> String {
    let m = Int(max(0, t)) / 60
    if m < 1 { return "<1m" }
    if m < 60 { return "\(m)m" }
    if m < 1440 { return "\(m / 60)h" }
    return "\(m / 1440)d"
}

func fmtModel(_ m: String) -> String {
    var m = m.replacingOccurrences(of: "claude-", with: "")
    if let r = m.range(of: #"-\d{8}$"#, options: .regularExpression) { m.removeSubrange(r) }
    let parts = m.split(separator: "-")
    guard let name = parts.first else { return m }
    let ver = parts.dropFirst().joined(separator: ".")
    return name.prefix(1).uppercased() + name.dropFirst() + (ver.isEmpty ? "" : " " + ver)
}
