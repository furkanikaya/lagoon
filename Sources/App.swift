import AppKit
import SwiftUI

final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class IslandHostingView: NSHostingView<IslandView> {
    var onScroll: ((NSEvent) -> Void)?
    var onRightClick: ((NSEvent) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func scrollWheel(with event: NSEvent) { onScroll?(event) }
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
    var leaveDeadline: Date?

    // swipe state
    var scrollAccum: CGFloat = 0
        var lastWheelStep = Date.distantPast

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        setupPanel()
        layoutForScreen()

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
        hosting.onScroll = { [weak self] e in self?.handleScroll(e) }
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
        let w: CGFloat = NotchGeometry.maxExpanded.width + 80
        let h: CGFloat = NotchGeometry.maxExpanded.height + 130
        let frame = NSRect(x: screen.frame.midX - w / 2, y: screen.frame.maxY - h, width: w, height: h)
        panel.setFrame(frame, display: true)
        hosting.rootView = IslandView(store: store, notch: notch)
    }

    @objc func screensChanged() { layoutForScreen() }

    /// The island's current rect in screen coordinates
    func islandRect(expanded: Bool) -> NSRect {
        let size = expanded ? NotchGeometry.expandedSize(count: store.sessions.count)
            : (store.celebration != nil ? notch.celebrateSize : notch.collapsedSize)
        return NSRect(x: screenFrame.midX - size.width / 2, y: screenFrame.maxY - size.height,
                      width: size.width, height: size.height)
    }

    let forceExpanded = ProcessInfo.processInfo.environment["LAGOON_EXPANDED"] == "1"

    func checkHover() {
        if forceExpanded {
            if !store.expanded { store.expanded = true; panel.ignoresMouseEvents = false }
            return
        }
        let p = NSEvent.mouseLocation
        guard visible else { return }
        if store.expanded {
            // Collapse the moment the pointer leaves the island (the top edge counts as inside)
            var rect = islandRect(expanded: true)
            rect.size.height += 2
            if !rect.contains(p) {
                store.expanded = false
                store.dragOffset = 0
                panel.ignoresMouseEvents = true
            }
        } else {
            // Expand when the pointer enters the notch
            let zone = islandRect(expanded: false).insetBy(dx: -4, dy: -2)
            if zone.contains(p) {
                store.expanded = true
                store.now = Date()
                panel.ignoresMouseEvents = false
                leaveDeadline = nil
            }
        }
    }

    func handleScroll(_ e: NSEvent) {
        guard store.expanded else { return }
        if e.hasPreciseScrollingDeltas {
            // Trackpad: cards follow the fingers live and spring into place on release
            if e.momentumPhase != [] { return }
            if e.phase == .began { scrollAccum = 0 }
            if e.phase == .changed || e.phase == .began {
                scrollAccum += e.scrollingDeltaX
                store.dragOffset = scrollAccum
            }
            if e.phase == .ended || e.phase == .cancelled {
                let a = scrollAccum
                scrollAccum = 0
                withAnimation(.spring(response: 0.48, dampingFraction: 0.72)) {
                    if a < -60 { store.step(1) } else if a > 60 { store.step(-1) }
                    store.dragOffset = 0
                }
            }
        } else {
            // Classic mouse wheel
            let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
            guard abs(d) > 0.5, Date().timeIntervalSince(lastWheelStep) > 0.3 else { return }
            lastWheelStep = Date()
            withAnimation(.spring(response: 0.48, dampingFraction: 0.72)) { store.step(d < 0 ? 1 : -1) }
        }
    }

    func showMenu(_ e: NSEvent) {
        let menu = NSMenu()
        if let s = store.current, !s.cwd.isEmpty {
            let open = NSMenuItem(title: "Open \(s.rootProject) folder", action: #selector(openFolder), keyEquivalent: "")
            open.target = self
            menu.addItem(open)
            menu.addItem(.separator())
        }
        let limit = NSMenuItem(title: "Context limit", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (i, t) in [(0, "Auto"), (1, "200K"), (3, "400K"), (2, "1M")] {
            let it = NSMenuItem(title: t, action: #selector(setLimit(_:)), keyEquivalent: "")
            it.tag = i
            it.target = self
            it.state = store.limitMode == i ? .on : .off
            sub.addItem(it)
        }
        limit.submenu = sub
        menu.addItem(limit)
        menu.addItem(.separator())
        let login = NSMenuItem(title: "Start at login", action: #selector(toggleLogin), keyEquivalent: "")
        login.target = self
        login.state = startsAtLogin ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Lagoon", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        NSMenu.popUpContextMenu(menu, with: e, for: hosting)
    }

    @objc func openFolder() {
        guard let s = store.current else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: s.cwd))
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
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            let out = CommandLine.arguments[i + 1]
            glassEnabled = false
            let st = SessionStore()
            st.refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                let notch = NotchGeometry(width: 200, height: 34)
                @MainActor func render(_ name: String, expanded: Bool, index: Int) {
                    st.expanded = expanded
                    st.expandedAt = Date().addingTimeInterval(-3)
                    if index < st.sessions.count { st.selectedID = st.sessions[index].id }
                    let v = IslandView(store: st, notch: notch)
                        .frame(width: 640, height: 250)
                        .background(Color(white: 0.85))
                    let r = ImageRenderer(content: v)
                    r.scale = 2
                    if let img = r.nsImage, let tiff = img.tiffRepresentation,
                       let rep = NSBitmapImageRep(data: tiff),
                       let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: out + "-" + name + ".png"))
                    }
                }
                MainActor.assumeIsolated {
                    render("collapsed", expanded: false, index: 0)
                    st.celebration = .init(project: st.sessions.first?.project ?? "x", start: Date().addingTimeInterval(-2.5))
                    render("celebrate", expanded: false, index: 0)
                    st.celebration = nil
                    for i in stride(from: 0, to: st.sessions.count, by: 2) { render("p\(i/2)", expanded: true, index: i) }
                }
                exit(0)
            }
            RunLoop.main.run()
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
                    print("[\(x.status.label)] \(x.project) | \(x.title) | \(fmtModel(x.model)) | ctx \(fmtTokens(x.contextTokens))/\(fmtTokens(st.contextLimit(for: x))) | prompt#\(x.promptCount) tools \(x.turnToolCount) | step \((x.currentStepIndex ?? -1) + 1)/\(x.plan.count) | \(x.activity)")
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
