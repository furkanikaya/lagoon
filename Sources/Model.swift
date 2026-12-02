import Foundation
import AppKit
import SwiftUI

// MARK: - Data model

struct PlanItem: Equatable {
    var content: String
    var status: String // pending | in_progress | completed
}

enum SessionStatus: Equatable {
    case working, done, stalled, idle

    var label: String {
        switch self {
        case .working: return "Working"
        case .done: return "Your turn"
        case .stalled: return "Waiting"
        case .idle: return "Idle"
        }
    }

    var color: Color {
        switch self {
        case .working: return Color(red: 0.85, green: 0.47, blue: 0.34) // Claude orange
        case .done: return Color(red: 0.35, green: 0.80, blue: 0.45)
        case .stalled: return Color(red: 0.95, green: 0.75, blue: 0.25)
        case .idle: return Color.gray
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
    var activity: String = ""      // detail (file name, description)
    var activityVerb: String = ""  // "Editing", "Running command"...
    var activityIcon: String = "sparkles"
    var rootCwd: String = ""       // folder the session started in
    var beats: [Date] = []         // tool-call timestamps (pulse chart)
    var turnDurations: [TimeInterval] = [] // finished prompts before the current one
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

    /// Subfolder relative to the root (e.g. "frontend"), or nil
    var subfolder: String? {
        guard !rootCwd.isEmpty, cwd.hasPrefix(rootCwd + "/") else { return nil }
        return String(cwd.dropFirst(rootCwd.count + 1))
    }

    var project: String {
        if cwd.isEmpty {
            return path.deletingLastPathComponent().lastPathComponent
                .split(separator: "-").last.map(String.init) ?? "?"
        }
        return URL(fileURLWithPath: cwd).lastPathComponent
    }

    var sourceLabel: String {
        switch source {
        case "claude-desktop": return "Desktop"
        case "cli": return "Terminal"
        case "": return ""
        default: return source
        }
    }

    var currentStepIndex: Int? {
        if let i = plan.firstIndex(where: { $0.status == "in_progress" }) { return i }
        if let i = plan.firstIndex(where: { $0.status == "pending" }) { return i }
        return plan.isEmpty ? nil : plan.count - 1
    }

    var completedSteps: Int { plan.filter { $0.status == "completed" }.count }

    func computeStatus(now: Date) -> SessionStatus {
        let age = now.timeIntervalSince(mtime)
        if lastKind == "end" { return age < 30 * 60 ? .done : .idle }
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
                let prevEvent = s.lastEventAt
                if let ts { s.lastEventAt = ts }
                guard let msg = obj["message"] as? [String: Any] else { continue }
                if type == "user" {
                    handleUser(obj: obj, msg: msg, ts: ts, prevEvent: prevEvent, s: &s)
                } else {
                    let before = s.turnToolCount
                    handleAssistant(msg: msg, s: &s)
                    if s.turnToolCount > before, let ts { s.beats.append(ts) }
                }
            default:
                break
            }
        }
        if s.title.isEmpty { s.title = agentName }
        let cutoff = Date().addingTimeInterval(-15 * 60)
        s.beats.removeAll { $0 < cutoff }
        return s
    }

    private static func handleUser(obj: [String: Any], msg: [String: Any], ts: Date?, prevEvent: Date?,
                                   s: inout SessionInfo) {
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
            setAct(&s, "stop.fill", "Interrupted", "")
            return
        }
        if text.hasPrefix("<") { return } // command / system output
        if let start = s.turnStart, let end = prevEvent, end > start {
            s.turnDurations.append(end.timeIntervalSince(start))
            if s.turnDurations.count > 12 { s.turnDurations.removeFirst() }
        }
        s.promptCount += 1
        s.turnToolCount = 0
        s.turnStart = ts
        s.lastKind = "prompt"
        setAct(&s, "arrow.down.message.fill", "New prompt", "")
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
                applyPlan(name: name, input: input, s: &s)
                if let d = describe(name: name, input: input) { setAct(&s, d.0, d.1, d.2) }
            case "text":
                sawText = true
            default:
                break
            }
        }
        if sawTool { s.lastKind = "tool_use" }
        else if sawText { s.lastKind = "text"; setAct(&s, "text.bubble.fill", "Writing a reply", "") }
        if stop == "end_turn" || stop == "stop_sequence" {
            s.lastKind = "end"
            setAct(&s, "checkmark.bubble.fill", "Waiting for you", "")
        }
    }

    private static func shortName(_ name: String) -> String {
        if name.hasPrefix("mcp__") {
            return name.components(separatedBy: "__").last ?? name
        }
        return name
    }

    private static func setAct(_ s: inout SessionInfo, _ icon: String, _ verb: String, _ detail: String) {
        s.activityIcon = icon
        s.activityVerb = verb
        s.activity = detail
    }

    private static func file(_ input: [String: Any]) -> String {
        ((input["file_path"] as? String) ?? (input["notebook_path"] as? String) ?? "")
            .split(separator: "/").last.map(String.init) ?? ""
    }

    /// Turns a tool call into plain language: (icon, verb, detail)
    private static func describe(name: String, input: [String: Any]) -> (String, String, String)? {
        let short = shortName(name)
        let desc = (input["description"] as? String) ?? ""
        switch short {
        case "update_plan", "TodoWrite", "TaskCreate", "TaskUpdate", "TaskList", "TaskGet",
             "mark_chapter", "ToolSearch", "wrap_up_status":
            return nil
        case "wrap_up": return ("text.badge.checkmark", "Wrapping up", "")
        case "Bash": return ("terminal.fill", "Running command", desc)
        case "Read": return ("eye.fill", "Reading", file(input))
        case "Edit", "MultiEdit", "NotebookEdit": return ("pencil", "Editing", file(input))
        case "Write": return ("square.and.pencil", "Writing file", file(input))
        case "Grep", "Glob": return ("magnifyingglass", "Searching code", (input["pattern"] as? String) ?? "")
        case "WebSearch": return ("globe", "Searching the web", (input["query"] as? String) ?? "")
        case "WebFetch": return ("globe", "Reading page", (input["url"] as? String) ?? "")
        case "Agent", "Task": return ("person.2.fill", "Subagent", desc)
        case "Skill": return ("book.fill", "Loading skill", (input["skill"] as? String) ?? "")
        case "Artifact": return ("doc.richtext.fill", "Building a page", (input["title"] as? String) ?? "")
        case "AskUserQuestion": return ("questionmark.bubble.fill", "Asking you", "")
        default: break
        }
        if name.contains("Browser") || name.contains("chrome") {
            return ("safari.fill", "In the browser", (input["action_summary"] as? String) ?? (input["url"] as? String) ?? short)
        }
        if name.contains("computer-use") { return ("cursorarrow.click.2", "Using the screen", short) }
        if name.contains("Simulator") { return ("iphone", "In the simulator", (input["action"] as? String) ?? "") }
        if name.contains("ccd_session") { return ("rectangle.stack.fill", "Managing sessions", "") }
        return ("wrench.and.screwdriver.fill", short, desc)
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
    @Published var sessions: [SessionInfo] = []
    @Published var selectedID: String?
    @Published var expanded = false {
        didSet { if expanded && !oldValue { expandedAt = Date() } }
    }
    @Published var expandedAt = Date()
    /// Session whose compact button was just pressed (shows a "paste" hint for a moment)
    @Published var compactHintID: String?

    /// Glass toast shown under the island (Compact feedback)
    struct Toast: Equatable {
        enum Phase: Equatable { case loading, success, failure }
        var phase: Phase
        var title: String
        var detail: String
        var id = UUID()
        var since = Date()
    }
    @Published var toast: Toast?

    /// Claude has no external API for /compact: copy the command, bring the right app forward,
    /// and tell the user what to do next with a toast that loads, then turns into the result.
    func requestCompact(_ s: SessionInfo) {
        let id = UUID()
        toast = Toast(phase: .loading, title: "Preparing /compact…", detail: "", id: id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.toast?.id == id else { return }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString("/compact", forType: .string)
            let ids = s.source == "claude-desktop"
                ? ["com.anthropic.claudefordesktop"]
                : ["com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.apple.Terminal"]
            let app = ids.lazy.compactMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }.first
            if let app {
                app.activate()
                self.toast = Toast(phase: .success, title: "/compact copied",
                                   detail: "Paste it in \(s.rootProject) with ⌘V, then press Return", id: id)
                self.compactHintID = s.id
            } else {
                self.toast = Toast(phase: .failure, title: "Claude isn't open",
                                   detail: "Open it, then press Compact again", id: id)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.4) { [weak self] in
                if self?.toast?.id == id { self?.toast = nil }
                if self?.compactHintID == s.id { self?.compactHintID = nil }
            }
        }
    }

    @Published var now = Date()
    /// 0 = auto, 1 = 200K, 2 = 1M, 3 = 400K
    @Published var limitMode: Int = UserDefaults.standard.integer(forKey: "limitMode") {
        didSet { UserDefaults.standard.set(limitMode, forKey: "limitMode") }
    }
    @Published var dragOffset: CGFloat = 0
    @Published var celebration: Celebration?
    @Published var resets = LimitResets()
    private var resetsScannedAt = Date.distantPast

    struct Celebration: Equatable {
        let project: String
        let start: Date
    }

    var pinnedUntil = Date.distantPast
    private var prevStatus: [String: SessionStatus] = [:]
    private var cache: [String: SessionInfo] = [:]
    private let queue = DispatchQueue(label: "lagoon.scan", qos: .userInitiated)
    private var scanning = false

    var selectedIndex: Int {
        sessions.firstIndex(where: { $0.id == selectedID }) ?? 0
    }

    var current: SessionInfo? {
        sessions.isEmpty ? nil : sessions[selectedIndex]
    }

    func contextLimit(for s: SessionInfo) -> Int {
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

    /// Cards per page when expanded (pairs once there are 2+ sessions)
    var perPage: Int { sessions.count >= 2 ? 2 : 1 }
    var pageCount: Int { max(1, (sessions.count + perPage - 1) / perPage) }
    var page: Int { selectedIndex / perPage }
    var pages: [[SessionInfo]] {
        stride(from: 0, to: sessions.count, by: perPage).map {
            Array(sessions[$0..<min($0 + perPage, sessions.count)])
        }
    }

    /// Working if any session is working, otherwise the most relevant status
    var aggregateStatus: SessionStatus {
        if sessions.contains(where: { $0.status == .working }) { return .working }
        if sessions.contains(where: { $0.status == .stalled }) { return .stalled }
        if sessions.contains(where: { $0.status == .done }) { return .done }
        return .idle
    }

    func step(_ delta: Int) {
        let target = page + delta
        guard target >= 0, target < pageCount else { return }
        selectedID = sessions[target * perPage].id
        pinnedUntil = Date().addingTimeInterval(60)
    }

    func select(_ id: String) {
        selectedID = id
        pinnedUntil = Date().addingTimeInterval(60)
    }

    func refresh() {
        if scanning { return }
        scanning = true
        let cacheSnapshot = cache
        queue.async { [weak self] in
            let (list, newCache) = Self.scan(cache: cacheSnapshot)
            let due = Date().timeIntervalSince(self?.resetsScannedAt ?? Date()) > 60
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

    private func apply(_ list: [SessionInfo]) {
        let now = Date()
        var list = list
        for i in list.indices { list[i].status = list[i].computeStatus(now: now) }
        // A session that was working just finished: celebrate
        for s in list {
            if let prev = prevStatus[s.id], prev == .working || prev == .stalled, s.status == .done {
                celebrate(s.project)
            }
        }
        prevStatus = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0.status) })
        sessions = list
        // While collapsed and not pinned by the user, follow the most recently active session
        if !expanded && now > pinnedUntil {
            selectedID = list.max(by: { $0.mtime < $1.mtime })?.id
        } else if !list.contains(where: { $0.id == selectedID }) {
            selectedID = list.first?.id
        }
    }

    func celebrate(_ project: String) {
        let c = Celebration(project: project, start: Date())
        celebration = c
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) { [weak self] in
            if self?.celebration == c { self?.celebration = nil }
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
            } else if let s = TranscriptParser.parse(url: url, mtime: mtime, created: created) {
                newCache[key] = s
                result.append(s)
            }
        }
        // One card per environment: a compacted, resumed or rewound chat continues in a new
        // transcript file, so keep only the most recently active session for each folder
        var latest: [String: SessionInfo] = [:]
        for s in result {
            let key = s.rootCwd.isEmpty ? (s.cwd.isEmpty ? s.id : s.cwd) : s.rootCwd
            if let cur = latest[key], cur.mtime >= s.mtime { continue }
            latest[key] = s
        }
        result = Array(latest.values)
        // Keep swipe order stable: by session start (newest first)
        result.sort { $0.created > $1.created }
        return (result, newCache)
    }
}

// MARK: - Formatting

func fmtTokens(_ n: Int) -> String {
    if n >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1_000_000) }
    if n >= 1000 { return String(format: "%.1fk", Double(n) / 1000) }
    return "\(n)"
}

func fmtDuration(_ t: TimeInterval) -> String {
    let s = max(0, Int(t))
    if s < 60 { return "\(s)s" }
    if s < 3600 { return "\(s / 60)m \(s % 60)s" }
    return "\(s / 3600)h \((s % 3600) / 60)m"
}

func fmtModel(_ m: String) -> String {
    var m = m.replacingOccurrences(of: "claude-", with: "")
    if let r = m.range(of: #"-\d{8}$"#, options: .regularExpression) { m.removeSubrange(r) }
    let parts = m.split(separator: "-")
    guard let name = parts.first else { return m }
    let ver = parts.dropFirst().joined(separator: ".")
    return name.prefix(1).uppercased() + name.dropFirst() + (ver.isEmpty ? "" : " " + ver)
}
