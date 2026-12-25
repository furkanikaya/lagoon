import AppKit
import SwiftUI

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class IslandHostingView: NSHostingView<IslandView> {
    var onRightClick: ((NSEvent) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) { onRightClick?(event) }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = SessionStore()
    var panel: IslandPanel!
    var hosting: IslandHostingView!
    var notch = NotchGeometry(width: 200, height: 32)
    var screenFrame: NSRect = .zero
    var hoverTimer: Timer?
    var refreshTimer: Timer?
    private var enteredAt: Date?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupPanel()
        layoutForScreen()
        store.onLeave = { [weak self] in self?.collapse() }

        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)

        // Follow Claude: show the island while Claude (desktop app or CLI) runs, hide it when it quits
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(appsChanged(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(appsChanged(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        updateVisibility()

        store.refresh()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.updateVisibility()
            if self.visible { self.store.refresh() }
        }
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.checkHover()
        }
        RunLoop.main.add(hoverTimer!, forMode: .common)
        RunLoop.main.add(refreshTimer!, forMode: .common)
    }

    func setupPanel() {
        panel = IslandPanel(contentRect: .zero,
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false

        hosting = IslandHostingView(rootView: IslandView(store: store, notch: notch))
        hosting.onRightClick = { [weak self] e in self?.showMenu(e) }
        panel.contentView = hosting
        panel.alphaValue = 0
    }

    // MARK: - Follow Claude's lifecycle

    static let claudeBundleID = "com.anthropic.claudefordesktop"
    var visible = false
    var cliRunning = false
    var cliCheckInFlight = false

    var claudeRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.claudeBundleID).isEmpty || cliRunning
    }

    @objc func appsChanged(_ note: Notification) {
        let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if app?.bundleIdentifier == Self.claudeBundleID { updateVisibility() }
    }

    func updateVisibility() {
        checkCLI()
        setVisible(claudeRunning || forceExpanded)
    }

    /// Claude Code in a terminal runs as a process named `claude`
    func checkCLI() {
        guard !cliCheckInFlight else { return }
        cliCheckInFlight = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
            p.arguments = ["-x", "claude"]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            var found = false
            if (try? p.run()) != nil { p.waitUntilExit(); found = p.terminationStatus == 0 }
            DispatchQueue.main.async {
                guard let self else { return }
                self.cliCheckInFlight = false
                if found != self.cliRunning {
                    self.cliRunning = found
                    self.setVisible(self.claudeRunning || self.forceExpanded)
                }
            }
        }
    }

    func setVisible(_ show: Bool) {
        guard show != visible else { return }
        visible = show
        if show {
            store.refresh()
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                panel.animator().alphaValue = 1
            }
        } else {
            store.expanded = false
            panel.ignoresMouseEvents = true
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.3
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, !self.visible else { return }
                self.panel.orderOut(nil)
            })
        }
    }

    // MARK: - Start at login (LaunchAgent)

    static let agentURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/dev.lagoon.app.plist")

    var startsAtLogin: Bool { FileManager.default.fileExists(atPath: Self.agentURL.path) }

    @objc func toggleLogin() {
        if startsAtLogin {
            try? FileManager.default.removeItem(at: Self.agentURL)
            return
        }
        guard let exe = Bundle.main.executablePath else { return }
        let plist: [String: Any] = [
            "Label": "dev.lagoon.app",
            "ProgramArguments": [exe],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
        ]
        try? FileManager.default.createDirectory(at: Self.agentURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: Self.agentURL)
        }
    }

    func targetScreen() -> NSScreen? {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    func layoutForScreen() {
        guard let screen = targetScreen() else { return }
        screenFrame = screen.frame
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notch = NotchGeometry(width: screen.frame.width - left.width - right.width,
                                  height: screen.safeAreaInsets.top)
        } else {
            // No notch: draw a virtual island in the middle of the menu bar
            notch = NotchGeometry(width: 180, height: NSStatusBar.system.thickness)
        }
        let largest = notch.expandedSize(rows: SessionStore.maxRows)
        let w = largest.width + 80, h = largest.height + 110 // room for the shadow and the toast
        let frame = NSRect(x: screen.frame.midX - w / 2, y: screen.frame.maxY - h, width: w, height: h)
        panel.setFrame(frame, display: true)
        hosting.rootView = IslandView(store: store, notch: notch)
    }

    @objc func screensChanged() { layoutForScreen() }

    /// The island's current rect in screen coordinates
    func islandRect(expanded: Bool) -> NSRect {
        let size = expanded ? notch.expandedSize(rows: store.sessions.count)
            : (store.notice != nil ? notch.noticeSize : notch.collapsedSize)
        return NSRect(x: screenFrame.midX - size.width / 2, y: screenFrame.maxY - size.height,
                      width: size.width, height: size.height)
    }

    let forceExpanded = ProcessInfo.processInfo.environment["LAGOON_EXPANDED"] == "1"

    func checkHover() {
        if forceExpanded {
            if !store.expanded { store.expanded = true; panel.ignoresMouseEvents = false }
            return
        }
        guard visible else { return }
        let p = NSEvent.mouseLocation
        if store.expanded {
            // Collapse the moment the pointer leaves the island (the top edge counts as inside)
            var rect = islandRect(expanded: true)
            rect.size.height += 2
            guard rect.contains(p) else { return collapse() }
            let focus = Int(store.focus.rounded())
            if let i = notch.rowIndex(at: screenFrame.maxY - p.y, focus: focus, count: store.sessions.count), i != focus {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) { store.focus = Double(i) }
            }
        } else if islandRect(expanded: false).insetBy(dx: -4, dy: -2).contains(p) {
            // A short dwell keeps the island shut when the pointer only crosses the menu bar
            let since = enteredAt ?? Date()
            enteredAt = since
            guard Date().timeIntervalSince(since) > 0.07 else { return }
            enteredAt = nil
            store.now = Date()
            store.expanded = true
            panel.ignoresMouseEvents = false
        } else {
            enteredAt = nil
        }
    }

    func collapse() {
        store.expanded = false
        enteredAt = nil
        panel.ignoresMouseEvents = true
    }

    func showMenu(_ e: NSEvent) {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector?, to m: NSMenu, tag: Int = 0, on: Bool = false, key: String = "") {
            let it = NSMenuItem(title: title, action: action, keyEquivalent: key)
            it.target = self
            it.tag = tag
            it.state = on ? .on : .off
            m.addItem(it)
        }
        if let s = store.focused, !s.cwd.isEmpty {
            add("Show \(s.rootProject) in Finder", #selector(openFolder), to: menu)
        }
        if let d = store.resets.fiveHour, d > Date() {
            let about = store.resets.fiveHourHit ? "at" : "around"
            add("5-hour limit resets \(about) \(fmtClock(d, now: Date()))", nil, to: menu)
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }

        let window = NSMenuItem(title: "Context window", action: nil, keyEquivalent: "")
        let sizes = NSMenu()
        for (tag, title) in [(0, "Automatic"), (1, "200K"), (3, "400K"), (2, "1M")] {
            add(title, #selector(setLimit(_:)), to: sizes, tag: tag, on: store.limitMode == tag)
        }
        window.submenu = sizes
        menu.addItem(window)
        add("Start at login", #selector(toggleLogin), to: menu, on: startsAtLogin)
        menu.addItem(.separator())
        add("Quit Lagoon", #selector(quit), to: menu, key: "q")
        NSMenu.popUpContextMenu(menu, with: e, for: hosting)
    }

    @objc func openFolder() {
        guard let s = store.focused else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: s.rootCwd.isEmpty ? s.cwd : s.rootCwd))
    }

    @objc func setLimit(_ sender: NSMenuItem) { store.limitMode = sender.tag }
    @objc func quit() { NSApp.terminate(nil) }
}

@main
enum LagoonMain {
    static func main() {
        if let i = CommandLine.arguments.firstIndex(of: "--video"), i + 1 < CommandLine.arguments.count {
            MainActor.assumeIsolated { DemoVideo.render(to: CommandLine.arguments[i + 1]) }
            exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--still"), i + 2 < CommandLine.arguments.count {
            MainActor.assumeIsolated {
                DemoVideo.still(t: Double(CommandLine.arguments[i + 1]) ?? 0, to: CommandLine.arguments[i + 2])
            }
            exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--screenshots"), i + 1 < CommandLine.arguments.count {
            MainActor.assumeIsolated { Demo.renderScreenshots(to: CommandLine.arguments[i + 1]) }
            exit(0)
        }
        if CommandLine.arguments.contains("--dump") {
            let st = SessionStore()
            st.refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                print("sessions:", st.sessions.count, SessionStore.projectsRoot.path)
                let r = ResetScanner.scan(root: SessionStore.projectsRoot)
                print("resets: 5h", r.fiveHour.map { "\($0)" } ?? "none", r.fiveHourHit ? "(hit, exact)" : "(estimate)",
                      "| week", r.weekly.map { "\($0)" } ?? "none")
                for x in st.sessions {
                    print("[\(x.status)] \(x.rootProject) | \(x.headline(now: Date())) | \(x.timeLabel(now: Date()))",
                          "| \(x.completedSteps) of \(x.tasks.count) | ctx \(fmtTokens(x.contextTokens))/\(fmtTokens(st.contextLimit(for: x)))",
                          "| \(x.source)")
                }
                exit(0)
            }
            RunLoop.main.run()
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
