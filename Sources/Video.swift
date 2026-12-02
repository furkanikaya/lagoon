import AppKit
import AVFoundation
import SwiftUI

/// Renders the README demo video: a scripted desktop scene with a real pointer, driven frame by frame.
enum DemoVideo {
    static let size = CGSize(width: 1280, height: 800)
    static let fps = 30
    static let duration = 36.0
    static let base = Date(timeIntervalSinceReferenceDate: 800_000_000)

    // Script (seconds)
    static let tOpen = 5.0, tSwipeA = 11.0, tSwipeB = 18.6, tClick = 21.0, tClose = 24.8, tDone = 27.6

    @MainActor
    static func render(to path: String) {
        glassEnabled = false
        let url = URL(fileURLWithPath: path)
        try? FileManager.default.removeItem(at: url)
        let scale: CGFloat = 1.5
        let w = Int(size.width * scale), h = Int(size.height * scale)

        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 9_000_000],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
        ])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let store = SessionStore()
        let frames = Int(duration * Double(fps))
        for f in 0..<frames {
            let t = Double(f) / Double(fps)
            let view = Scene(store: store, t: t)
            let r = ImageRenderer(content: view)
            r.scale = scale
            guard let img = r.cgImage else { continue }
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
            if let buf = pixelBuffer(from: img, pool: adaptor.pixelBufferPool, w: w, h: h) {
                adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
            }
            if f % 90 == 0 { print("frame \(f)/\(frames)") }
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        print("wrote \(path) status=\(writer.status.rawValue) \(writer.error?.localizedDescription ?? "")")
    }

    /// Single frame at time t, for checking the scene
    @MainActor
    static func still(t: Double, to path: String) {
        glassEnabled = false
        let r = ImageRenderer(content: Scene(store: SessionStore(), t: t))
        r.scale = 1
        if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }

    private static func pixelBuffer(from img: CGImage, pool: CVPixelBufferPool?, w: Int, h: Int) -> CVPixelBuffer? {
        var pb: CVPixelBuffer?
        if let pool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) }
        guard let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        return pb
    }

    // MARK: - Motion helpers

    /// Damped spring progress (SwiftUI-like response / damping)
    static func spring(_ t: Double, response: Double, damping: Double) -> Double {
        guard t > 0 else { return 0 }
        let w0 = 2 * Double.pi / response
        if damping >= 1 { return 1 - exp(-w0 * t) * (1 + w0 * t) }
        let wd = w0 * sqrt(1 - damping * damping)
        return 1 - exp(-damping * w0 * t) * (cos(wd * t) + damping * w0 / wd * sin(wd * t))
    }

    static func ease(_ x: Double) -> Double { let c = min(1, max(0, x)); return c * c * (3 - 2 * c) }
    static func lerp(_ a: CGFloat, _ b: CGFloat, _ p: Double) -> CGFloat { a + (b - a) * CGFloat(p) }

    /// Pointer path: keyframes (time, x, y), smoothly eased between
    static let pointerKeys: [(Double, CGFloat, CGFloat)] = [
        (0, 560, 560), (1.6, 610, 520), (3.2, 700, 470), (4.6, 646, 22), (6.5, 640, 60), (8.5, 520, 150),
        (10.2, 700, 175), (11.0, 760, 160), (12.0, 560, 165), (14.5, 600, 170), (17.8, 560, 168),
        (18.6, 540, 168), (19.6, 760, 170), (20.4, 850, 162), (20.8, 885, 173), (23.8, 885, 175),
        (24.9, 820, 330), (25.5, 700, 520), (31.0, 690, 530), (36, 700, 525),
    ]

    static func pointer(_ t: Double) -> CGPoint {
        for i in 0..<(pointerKeys.count - 1) {
            let (t0, x0, y0) = pointerKeys[i], (t1, x1, y1) = pointerKeys[i + 1]
            if t >= t0 && t <= t1 {
                let p = ease((t - t0) / (t1 - t0))
                return CGPoint(x: lerp(x0, x1, p), y: lerp(y0, y1, p))
            }
        }
        let l = pointerKeys.last!
        return CGPoint(x: l.1, y: l.2)
    }

    static let captions: [(Double, Double, String)] = [
        (0.6, 4.2, "Lagoon lives in your MacBook notch"),
        (5.4, 10.6, "Hover the notch to see your Claude Code sessions"),
        (11.2, 17.8, "Swipe for the next pair of sessions"),
        (18.8, 23.8, "Context full? Compact in one click"),
        (24.8, 28.0, "Get back to work"),
        (28.2, 32.6, "Lagoon tells you the moment Claude is done"),
        (32.8, 36.0, "Lagoon · open source · macOS 26+"),
    ]
}

// MARK: - Scene

private struct Scene: View {
    let store: SessionStore
    let t: Double

    var body: some View {
        let now = DemoVideo.base.addingTimeInterval(t)
        clockOverride = now
        configure(now: now)
        let p = DemoVideo.pointer(t)

        return ZStack(alignment: .topLeading) {
            Wallpaper()
            TerminalWindow(t: t)
                .offset(x: 150, y: 300)
            MenuBar(t: t)
            VideoIsland(store: store, t: t)
                .frame(width: DemoVideo.size.width, alignment: .top)
            if let toast = store.toast {
                let ct = t - DemoVideo.tClick
                let inP = min(1, DemoVideo.spring(ct, response: 0.45, damping: 0.7))
                let outP = max(0, min(1, (DemoVideo.tClick + 3.6 - t) / 0.2))
                ToastView(toast: toast)
                    .modifier(Drop(p: max(0, min(inP, outP))))
                    .frame(width: DemoVideo.size.width)
                    .offset(y: 272)
            }
            Caption(t: t)
                .frame(width: DemoVideo.size.width, height: DemoVideo.size.height, alignment: .bottom)
                .padding(.bottom, 34)
            Pointer(t: t)
                .offset(x: p.x, y: p.y)
        }
        .frame(width: DemoVideo.size.width, height: DemoVideo.size.height, alignment: .topLeading)
        .clipped()
        .environment(\.colorScheme, .dark)
    }

    /// Puts the store into the state the script wants at time t
    private func configure(now: Date) {
        var list = Demo.sessions(now: DemoVideo.base)
        if t >= DemoVideo.tDone {
            // acme-store finishes
            list[0].status = .done
            list[0].lastKind = "end"
            list[0].lastEventAt = DemoVideo.base.addingTimeInterval(DemoVideo.tDone)
            list[0].activityIcon = "checkmark.bubble.fill"
            list[0].activityVerb = "Waiting for you"
            list[0].activity = ""
            for i in list[0].plan.indices { list[0].plan[i].status = "completed" }
        }
        store.sessions = list
        store.resets = LimitResets(fiveHour: Calendar.current.date(bySettingHour: 16, minute: 0, second: 0, of: DemoVideo.base),
                                  fiveHourHit: false, weekly: nil)
        store.now = now
        store.expanded = t >= DemoVideo.tOpen && t < DemoVideo.tClose + 0.2
        store.expandedAt = DemoVideo.base.addingTimeInterval(DemoVideo.tOpen + 0.1)
        store.compactHintID = (t >= DemoVideo.tClick + 0.6 && t < DemoVideo.tClick + 3.6) ? "demo-b" : nil
        let ct = t - DemoVideo.tClick
        if ct >= 0 && ct < 0.6 {
            store.toast = .init(phase: .loading, title: "Preparing /compact…", detail: "", since: DemoVideo.base)
        } else if ct >= 0.6 && ct < 3.6 {
            store.toast = .init(phase: .success, title: "/compact copied",
                                detail: "Paste it in api-server with ⌘V, then press Return",
                                since: DemoVideo.base.addingTimeInterval(DemoVideo.tClick + 0.6))
        } else {
            store.toast = nil
        }
        let celeb = t >= DemoVideo.tDone && t < DemoVideo.tDone + 3.4
        store.celebration = celeb ? .init(project: "acme-store",
                                          start: DemoVideo.base.addingTimeInterval(DemoVideo.tDone)) : nil

        // Swipes: fingers drag the pager, then it springs into place
        let w: CGFloat = 620 - 24
        if t < DemoVideo.tSwipeA {
            store.selectedID = "demo-a"; store.dragOffset = 0
        } else if t < DemoVideo.tSwipeA + 0.9 {
            store.selectedID = "demo-a"
            store.dragOffset = -w * 0.42 * CGFloat(DemoVideo.ease((t - DemoVideo.tSwipeA) / 0.9))
        } else if t < DemoVideo.tSwipeB {
            store.selectedID = "demo-c"
            let s = DemoVideo.spring(t - DemoVideo.tSwipeA - 0.9, response: 0.48, damping: 0.72)
            store.dragOffset = w * 0.58 * CGFloat(1 - s)
        } else if t < DemoVideo.tSwipeB + 0.7 {
            store.selectedID = "demo-c"
            store.dragOffset = w * 0.38 * CGFloat(DemoVideo.ease((t - DemoVideo.tSwipeB) / 0.7))
        } else {
            store.selectedID = "demo-a"
            let s = DemoVideo.spring(t - DemoVideo.tSwipeB - 0.7, response: 0.48, damping: 0.72)
            store.dragOffset = -w * 0.62 * CGFloat(1 - s)
        }
    }
}

/// The island with open / close / celebrate motion computed from the script time
private struct VideoIsland: View {
    let store: SessionStore
    let t: Double

    var body: some View {
        let notch = NotchGeometry(width: 190, height: 34)
        let collapsed = notch.collapsedSize, exp = NotchGeometry.expandedSize(count: 4)

        // Open / close
        var open = 0.0
        if t >= DemoVideo.tOpen && t < DemoVideo.tClose {
            open = DemoVideo.spring(t - DemoVideo.tOpen, response: 0.46, damping: 0.68)
        } else if t >= DemoVideo.tClose {
            open = 1 - DemoVideo.spring(t - DemoVideo.tClose, response: 0.3, damping: 0.86)
        }
        // Celebration width
        let ct = t - DemoVideo.tDone
        var cel = 0.0
        if ct >= 0 && ct < 3.4 { cel = DemoVideo.spring(ct, response: 0.5, damping: 0.62) }
        else if ct >= 3.4 { cel = 1 - DemoVideo.spring(ct - 3.4, response: 0.42, damping: 0.8) }

        let baseW = DemoVideo.lerp(collapsed.width, notch.celebrateSize.width, cel)
        let width = DemoVideo.lerp(baseW, exp.width, open)
        let height = DemoVideo.lerp(collapsed.height, exp.height, open)
        let radius = DemoVideo.lerp(13, 32, min(1, max(0, open)))
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)

        let bloom: Double = {
            if t < DemoVideo.tOpen { return 0 }
            if t < DemoVideo.tClose { return min(1, DemoVideo.spring(t - DemoVideo.tOpen - 0.06, response: 0.5, damping: 0.82)) }
            return max(0, 1 - (t - DemoVideo.tClose) / 0.14)
        }()
        let collapsedAlpha = open < 0.05 ? 1.0 : max(0, 1 - open * 6)
        let jelly = ct >= 0 && ct < 2.4 ? Foundation.exp(-2.4 * ct) * sin(ct * 15) : 0
        let glow = ct >= 0 && ct < 2.4 ? max(0, 1 - ct / 2.4) : 0

        return ZStack(alignment: .top) {
            shape.fill(Color.black)
            if bloom > 0.001 {
                ExpandedView(store: store, notch: notch)
                    .frame(width: exp.width, height: exp.height)
                    .modifier(Bloom(progress: bloom))
                    .frame(width: max(1, width), height: max(1, height), alignment: .top)
            }
            if collapsedAlpha > 0.001 {
                CollapsedView(store: store, notch: notch, t: max(0, ct))
                    .frame(width: max(1, width), height: collapsed.height)
                    .opacity(collapsedAlpha)
            }
            if ct >= 0 && ct < 1.6 { Shimmer(t: ct) }
        }
        .frame(width: max(1, width), height: max(1, height))
        .clipShape(shape)
        .shadow(color: doneGreen.opacity(0.75 * glow), radius: 18 * glow)
        .shadow(color: .black.opacity(0.5 * min(1, max(0, open))), radius: 16, y: 8)
        .scaleEffect(x: 1 + 0.08 * jelly, y: 1 - 0.10 * jelly, anchor: .top)
    }
}

// MARK: - Desktop pieces

private struct Wallpaper: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.03, green: 0.13, blue: 0.22), Color(red: 0.04, green: 0.33, blue: 0.40),
                                    Color(red: 0.30, green: 0.66, blue: 0.64)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(red: 0.55, green: 0.85, blue: 0.80).opacity(0.35), .clear],
                           center: UnitPoint(x: 0.8, y: 0.85), startRadius: 10, endRadius: 520)
            RadialGradient(colors: [Color(red: 0.10, green: 0.25, blue: 0.55).opacity(0.5), .clear],
                           center: UnitPoint(x: 0.1, y: 0.2), startRadius: 10, endRadius: 600)
        }
    }
}

private struct MenuBar: View {
    let t: Double
    var body: some View {
        HStack(spacing: 18) {
            Image(systemName: "apple.logo").font(.system(size: 14, weight: .semibold))
            Text("Terminal").font(.system(size: 13, weight: .bold))
            ForEach(["Shell", "Edit", "View", "Window", "Help"], id: \.self) {
                Text($0).font(.system(size: 13))
            }
            Spacer()
            Image(systemName: "wifi").font(.system(size: 13))
            Image(systemName: "battery.75percent").font(.system(size: 15))
            Text(clock).font(.system(size: 13, weight: .medium)).monospacedDigit()
        }
        .foregroundStyle(.white.opacity(0.92))
        .padding(.horizontal, 18)
        .frame(width: DemoVideo.size.width, height: 34)
        .background(Color.black.opacity(0.22))
    }

    private var clock: String {
        let m = 32 + Int(t) / 60
        return "Wed 2 Dec  14:\(String(format: "%02d", m))"
    }
}

private struct TerminalWindow: View {
    let t: Double

    var body: some View {
        let lines: [(String, Color)] = [
            ("~/Code/acme-store/frontend", .white.opacity(0.45)),
            ("› Redesign the checkout page and add tests", .white),
            ("", .clear),
            ("  ✓ Read src/checkout/*.tsx", Color(red: 0.55, green: 0.85, blue: 0.6)),
            ("  ✓ Plan: 5 tasks", Color(red: 0.55, green: 0.85, blue: 0.6)),
            ("  ✓ Built CartSummary skeleton", Color(red: 0.55, green: 0.85, blue: 0.6)),
            (t < DemoVideo.tDone ? "  ● Editing src/CartSummary.tsx" : "  ✓ All 5 tasks done. Tests pass (42).",
             t < DemoVideo.tDone ? claudeOrange : Color(red: 0.55, green: 0.85, blue: 0.6)),
        ]
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                ForEach([Color(red: 1, green: 0.37, blue: 0.34), Color(red: 1, green: 0.74, blue: 0.18),
                         Color(red: 0.16, green: 0.79, blue: 0.25)], id: \.self) { Circle().fill($0).frame(width: 12) }
                Spacer()
                Text("acme-store — zsh").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                Spacer()
                Color.clear.frame(width: 52)
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Color.white.opacity(0.06))

            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                    Text(l.0).foregroundStyle(l.1)
                }
                HStack(spacing: 0) {
                    Text("  ")
                    Rectangle().fill(.white.opacity(Int(t * 2) % 2 == 0 ? 0.8 : 0)).frame(width: 8, height: 15)
                }
            }
            .font(.system(size: 14, design: .monospaced))
            .padding(18)
            Spacer(minLength: 0)
        }
        .frame(width: 980, height: 440, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.94)))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 30, y: 16)
    }
}

private struct Caption: View {
    let t: Double
    var body: some View {
        let current = DemoVideo.captions.first { t >= $0.0 && t < $0.1 }
        ZStack {
            if let c = current {
                let a = min(1, (t - c.0) / 0.35, (c.1 - t) / 0.35)
                Text(c.2)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .overlay(Capsule().stroke(.white.opacity(0.15), lineWidth: 1))
                    .opacity(a)
                    .offset(y: CGFloat(1 - a) * 10)
            }
        }
    }
}

/// macOS-style arrow pointer with a click ripple
private struct Pointer: View {
    let t: Double
    var body: some View {
        let clickT = t - DemoVideo.tClick
        ZStack(alignment: .topLeading) {
            if clickT >= 0 && clickT < 0.5 {
                Circle()
                    .stroke(.white.opacity(0.7 * (1 - clickT / 0.5)), lineWidth: 2)
                    .frame(width: 10 + 50 * clickT, height: 10 + 50 * clickT)
                    .offset(x: -(5 + 25 * clickT), y: -(5 + 25 * clickT))
            }
            Arrow().fill(Color.black)
                .overlay(Arrow().stroke(Color.white, lineWidth: 1.6))
                .frame(width: 17, height: 25)
                .scaleEffect(clickT >= 0 && clickT < 0.15 ? 0.88 : 1, anchor: .topLeading)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
        }
    }
}

private struct Arrow: Shape {
    func path(in r: CGRect) -> Path {
        let sx = r.width / 17, sy = r.height / 25
        var p = Path()
        let pts: [(CGFloat, CGFloat)] = [(0, 0), (0, 21), (5, 16.5), (8.6, 24.5), (11.6, 23.2), (8.1, 15.4), (15, 15.4)]
        p.move(to: CGPoint(x: pts[0].0 * sx, y: pts[0].1 * sy))
        for q in pts.dropFirst() { p.addLine(to: CGPoint(x: q.0 * sx, y: q.1 * sy)) }
        p.closeSubpath()
        return p
    }
}
