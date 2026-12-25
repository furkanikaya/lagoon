import SwiftUI

let claudeOrange = Color(red: 0.89, green: 0.50, blue: 0.36)
let doneGreen = Color(red: 0.36, green: 0.86, blue: 0.50)
let waitYellow = Color(red: 0.98, green: 0.78, blue: 0.28)
let fullRed = Color(red: 0.98, green: 0.42, blue: 0.37)

/// When set (video rendering), all time-based animations use this clock instead of the wall clock
var clockOverride: Date?

/// Glass can't be rendered offscreen (snapshots); a flat translucent fill is used there instead
var glassEnabled = true

// MARK: - Geometry

/// All sizes of the island. Exactly one row is open at a time, so the total height
/// depends only on the number of rows and nothing jumps while the pointer moves.
struct NotchGeometry {
    var width: CGFloat
    var height: CGFloat

    static let wing: CGFloat = 42
    /// The closed island hangs this far below the camera housing, so the light line stays visible
    static let lip: CGFloat = 4
    static let noticeWing: CGFloat = 126
    static let openWidth: CGFloat = 440
    static let row: CGFloat = 38
    static let openRow: CGFloat = 100
    static let inset: CGFloat = 10
    static let topGap: CGFloat = 6
    static let footer: CGFloat = 26

    var collapsedSize: CGSize { CGSize(width: width + Self.wing * 2, height: height + Self.lip) }
    var noticeSize: CGSize { CGSize(width: width + Self.noticeWing * 2, height: height + Self.lip) }

    func expandedSize(rows: Int) -> CGSize {
        let list = Self.openRow + CGFloat(max(0, rows - 1)) * Self.row
        return CGSize(width: max(Self.openWidth, width + 220), height: height + Self.topGap + list + Self.footer)
    }

    func size(for store: SessionStore) -> CGSize {
        if store.expanded { return expandedSize(rows: store.sessions.count) }
        return store.notice != nil ? noticeSize : collapsedSize
    }

    /// Row under a point `y` below the top of the screen, or nil outside the list
    func rowIndex(at y: CGFloat, focus: Int, count: Int) -> Int? {
        var top = height + Self.topGap
        guard y >= top else { return nil }
        for i in 0..<count {
            top += i == focus ? Self.openRow : Self.row
            if y < top { return i }
        }
        return nil
    }
}

extension View {
    @ViewBuilder
    func liquidGlass(tint: Color, radius: CGFloat) -> some View {
        if glassEnabled {
            self.glassEffect(.regular.tint(tint).interactive(), in: .rect(cornerRadius: radius))
        } else {
            self.background(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.white.opacity(0.09))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(.white.opacity(0.12), lineWidth: 1)))
        }
    }
}

// MARK: - Island

struct IslandView: View {
    @ObservedObject var store: SessionStore
    let notch: NotchGeometry

    var body: some View {
        VStack(spacing: 10) {
            TimelineView(.animation(paused: store.notice == nil)) { ctx in
                let t = store.notice.map { (clockOverride ?? ctx.date).timeIntervalSince($0.start) } ?? 99
                island(t: t)
            }
            if let toast = store.toast {
                ToastView(toast: toast)
                    .transition(.asymmetric(
                        insertion: .modifier(active: Drop(p: 0), identity: Drop(p: 1))
                            .animation(.spring(response: 0.45, dampingFraction: 0.7)),
                        removal: .modifier(active: Drop(p: 0), identity: Drop(p: 1))
                            .animation(.easeIn(duration: 0.2))))
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.74), value: store.toast?.phase)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func island(t: Double) -> some View {
        let size = notch.size(for: store)
        let radius: CGFloat = store.expanded ? 30 : 13
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius,
                                           style: .continuous)
        // Jelly wobble when a session finishes: damped sine
        let party = store.notice?.kind == .done && t < 2.4
        let jelly = party ? exp(-2.4 * t) * sin(t * 15) : 0
        let glow = party ? max(0, 1 - t / 2.4) : 0

        ZStack(alignment: .top) {
            shape.fill(Color.black)
            if store.expanded {
                ExpandedView(store: store, notch: notch)
                    .transition(.asymmetric(
                        // Content blooms out of the notch slightly after the shape starts growing
                        insertion: .modifier(active: Bloom(progress: 0), identity: Bloom(progress: 1))
                            .animation(.spring(response: 0.5, dampingFraction: 0.82).delay(0.06)),
                        // ...and melts away quickly so the shape can snap back
                        removal: .modifier(active: Bloom(progress: 0), identity: Bloom(progress: 1))
                            .animation(.easeIn(duration: 0.14))))
            } else {
                CollapsedView(store: store, notch: notch, t: t)
                    .transition(.asymmetric(
                        insertion: .opacity.animation(.easeOut(duration: 0.25).delay(0.18)),
                        removal: .opacity.animation(.easeOut(duration: 0.08))))
            }
            if party && t < 1.6 { Shimmer(t: t).allowsHitTesting(false) }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(
            shape.stroke(LinearGradient(colors: [.white.opacity(0.0), .white.opacity(store.expanded ? 0.14 : 0)],
                                        startPoint: .top, endPoint: .bottom), lineWidth: 1)
        )
        .shadow(color: doneGreen.opacity(0.75 * glow), radius: 18 * glow)
        .shadow(color: .black.opacity(store.expanded ? 0.5 : 0), radius: 16, y: 8)
        .scaleEffect(x: 1 + 0.08 * jelly, y: 1 - 0.10 * jelly, anchor: .top)
        // Opening: bouncy spring that overshoots a little like liquid; closing: quick, tight spring
        .animation(store.expanded ? .spring(response: 0.46, dampingFraction: 0.68)
                                  : .spring(response: 0.3, dampingFraction: 0.86),
                   value: store.expanded)
        .animation(.spring(response: 0.5, dampingFraction: 0.62), value: store.notice)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: store.sessions.count)
    }
}

// MARK: - Closed

struct CollapsedView: View {
    @ObservedObject var store: SessionStore
    let notch: NotchGeometry
    let t: Double

    var body: some View {
        let status = store.lead?.status ?? .idle
        ZStack(alignment: .top) {
            if store.notice == nil {
                EdgeLight(status: status, progress: progress)
            }
            content(status)
        }
    }

    /// Share of the lead session's tasks that is done; nil without a task list
    private var progress: Double? {
        guard let s = store.lead, !s.tasks.isEmpty else { return nil }
        return Double(s.completedSteps) / Double(s.tasks.count)
    }

    private func content(_ status: SessionStatus) -> some View {
        HStack(spacing: 0) {
            if let n = store.notice {
                HStack(spacing: 6) {
                    StatusGlyph(status: n.kind == .done ? .done : .asking, size: 16)
                        .scaleEffect(t < 0.6 ? 0.6 + t / 1.5 : 1)
                    Text(n.kind == .done ? "Done" : "Question")
                        .foregroundStyle(.white)
                }
                .padding(.leading, 14)
                .frame(width: NotchGeometry.noticeWing, height: notch.height, alignment: .leading)

                Spacer(minLength: notch.width)

                Text(n.project)
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .padding(.trailing, 14)
                    .frame(width: NotchGeometry.noticeWing, height: notch.height, alignment: .trailing)
            } else {
                ClaudeMark(dim: status == .idle, size: 14, turning: status == .working)
                    .frame(width: NotchGeometry.wing, height: notch.height)
                Spacer(minLength: notch.width)
                StatusGlyph(status: status, size: 15)
                    .frame(width: NotchGeometry.wing, height: notch.height)
            }
        }
        .font(.system(size: 12, weight: .semibold))
    }
}

/// A thin line of light along the bottom edge of the closed island.
/// Working: filled up to the share of tasks done, with a glint running through it.
/// Question: the whole line breathes yellow. Otherwise the edge stays dark.
struct EdgeLight: View {
    let status: SessionStatus
    let progress: Double?

    var body: some View {
        switch status {
        case .working:
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { ctx in
                let t = (clockOverride ?? ctx.date).timeIntervalSinceReferenceDate
                let p = reduceMotion ? -1 : fmod(t, 2.4) / 2.4
                ZStack {
                    line([.init(color: .white.opacity(0.10), location: 0)])
                    if let progress, progress > 0 {
                        ProgressLine(progress: progress)
                            .animation(.spring(response: 0.7, dampingFraction: 0.8), value: progress)
                    }
                    // Comet: brightens towards its head and fades out at both ends of the trip
                    let head = -0.05 + 1.35 * p
                    let fade = max(0, min(1, p * 5, (1 - p) * 4))
                    line([.init(color: .clear, location: head - 0.30),
                          .init(color: glint.opacity(0.35 * fade), location: head - 0.12),
                          .init(color: glint.opacity(fade), location: head - 0.015),
                          .init(color: .clear, location: head)])
                        .shadow(color: claudeOrange.opacity(fade), radius: 3)
                }
                .mask(softTips)
            }
        case .asking:
            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { ctx in
                let t = (clockOverride ?? ctx.date).timeIntervalSinceReferenceDate
                let breath = reduceMotion ? 1 : 0.35 + 0.65 * (sin(t * 2.6) + 1) / 2
                line([.init(color: waitYellow.opacity(breath), location: 0)])
                    .shadow(color: waitYellow.opacity(breath), radius: 4)
                    .mask(softTips)
            }
        case .stalled, .done, .idle:
            EmptyView()
        }
    }

    private var glint: Color { Color(red: 1.0, green: 0.88, blue: 0.80) }
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Lets the line melt away where it climbs up the corners
    private var softTips: some View {
        VStack(spacing: 0) {
            Color.clear
            LinearGradient(colors: [.clear, .white], startPoint: .top, endPoint: .bottom).frame(height: 11)
            Color.white.frame(height: 3)
        }
    }

    private func line(_ stops: [Gradient.Stop]) -> some View {
        BottomEdge().stroke(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing), lineWidth: 2)
    }
}

/// The filled part of the light line; animates smoothly when a task gets done
struct ProgressLine: View, Animatable {
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let end = progress >= 1 ? 1.1 : progress
        BottomEdge()
            .stroke(LinearGradient(stops: [.init(color: claudeOrange, location: 0),
                                           .init(color: claudeOrange, location: max(0, end - 0.05)),
                                           .init(color: .clear, location: end)],
                                   startPoint: .leading, endPoint: .trailing), lineWidth: 2)
            .shadow(color: claudeOrange.opacity(0.8), radius: 3)
    }
}

/// The island's bottom edge from left corner to right corner, just inside its outline
struct BottomEdge: Shape {
    func path(in r: CGRect) -> Path {
        let i: CGFloat = 1.5, c: CGFloat = 11.5
        let b = r.maxY - i, l = r.minX + i, e = r.maxX - i
        var p = Path()
        p.move(to: CGPoint(x: l, y: b - c))
        p.addQuadCurve(to: CGPoint(x: l + c, y: b), control: CGPoint(x: l, y: b))
        p.addLine(to: CGPoint(x: e - c, y: b))
        p.addQuadCurve(to: CGPoint(x: e, y: b - c), control: CGPoint(x: e, y: b))
        return p
    }
}

// MARK: - Open

struct ExpandedView: View {
    @ObservedObject var store: SessionStore
    let notch: NotchGeometry

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                ClaudeMark(dim: false, size: 14)
                Spacer(minLength: notch.width)
                LimitLabel(resets: store.resets, now: store.now)
            }
            .padding(.horizontal, 20)
            .frame(height: notch.height)

            Group {
                if store.sessions.isEmpty {
                    Text("Start a Claude session and it shows up here")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(maxWidth: .infinity)
                        .frame(height: NotchGeometry.openRow)
                } else {
                    SessionList(store: store)
                }
            }
            .padding(.top, NotchGeometry.topGap)

            Wordmark(openedAt: store.expandedAt)
                .frame(height: NotchGeometry.footer)
        }
    }
}

/// One line per project. The row under the pointer is open; a single piece of glass glides to it.
struct SessionList: View {
    @ObservedObject var store: SessionStore

    var body: some View {
        ZStack(alignment: .top) {
            // Every row above the open one is closed, so its position is simply focus × row height
            Color.clear
                .frame(height: NotchGeometry.openRow)
                .liquidGlass(tint: (store.focused?.status.color ?? .gray).opacity(0.12), radius: 20)
                .offset(y: CGFloat(store.focus) * NotchGeometry.row)

            VStack(spacing: 0) {
                ForEach(Array(store.sessions.enumerated()), id: \.element.id) { i, s in
                    SessionRow(s: s, open: max(0, 1 - abs(Double(i) - store.focus)),
                               context: store.contextUse(s), now: store.now, openedAt: store.expandedAt,
                               onCompact: { store.requestCompact(s) })
                        .contentShape(Rectangle())
                        .onTapGesture { store.open(s) }
                }
            }
        }
        .padding(.horizontal, NotchGeometry.inset)
    }
}

struct SessionRow: View {
    let s: SessionInfo
    let open: Double        // 0 = one line, 1 = open; fractional while gliding
    let context: Double
    let now: Date
    let openedAt: Date
    let onCompact: () -> Void

    var body: some View {
        let height = NotchGeometry.row + (NotchGeometry.openRow - NotchGeometry.row) * CGFloat(open)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                StatusGlyph(status: s.status, size: 16).frame(width: 18)
                Text(s.rootProject)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .layoutPriority(1)
                Text(s.headline(now: now))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white.opacity(0.55))
                    .opacity(1 - open)
                Spacer(minLength: 6)
                Text(s.timeLabel(now: now))
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.55))
                    .contentTransition(.numericText())
                    .fixedSize()
            }
            .lineLimit(1)
            .frame(height: NotchGeometry.row)

            VStack(alignment: .leading, spacing: 11) {
                Text(s.headline(now: now))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(s.status == .asking ? waitYellow : .white.opacity(0.9))
                    .lineLimit(1)
                HStack(spacing: 8) {
                    if s.tasks.isEmpty {
                        Text(s.displayName)
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    } else {
                        StepBar(plan: s.tasks, openedAt: openedAt)
                        Text("\(s.completedSteps) of \(s.tasks.count)")
                            .foregroundStyle(.white.opacity(0.7))
                            .fixedSize()
                    }
                    Spacer(minLength: 8)
                    ContextUse(fraction: context, onCompact: onCompact)
                }
                .font(.system(size: 11.5, weight: .medium))
                .frame(height: 20)
            }
            .padding(.leading, 28)
            .opacity(max(0, open * 2 - 1))
            .allowsHitTesting(open > 0.9)
        }
        .padding(.horizontal, 14)
        .frame(height: height, alignment: .top)
        .clipped()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(s.rootProject), \(s.headline(now: now))")
    }
}

/// How full the context window is. The Compact button only shows up once it's worth pressing.
struct ContextUse: View {
    let fraction: Double
    let onCompact: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle().stroke(.white.opacity(0.16), lineWidth: 2.5)
                Circle().trim(from: 0, to: fraction)
                    .stroke(barColor(fraction), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 12, height: 12)
            Text("\(Int((fraction * 100).rounded()))% context")
                .foregroundStyle(.white.opacity(0.7))
                .contentTransition(.numericText())
            if fraction >= 0.6 {
                Button(action: onCompact) {
                    Text("Compact")
                        .fontWeight(.semibold)
                        .foregroundStyle(.black)
                        .padding(.horizontal, 9)
                        .frame(height: 20)
                        .background(Capsule().fill(barColor(fraction)))
                }
                .buttonStyle(.plain)
            }
        }
        .fixedSize()
    }
}

/// Only visible once a plan limit was hit: when Claude is back
struct LimitLabel: View {
    let resets: LimitResets
    let now: Date

    var body: some View {
        if let back = resets.blockedUntil, back > now {
            HStack(spacing: 4) {
                Image(systemName: "hourglass").font(.system(size: 9.5, weight: .bold))
                Text("Back \(fmtClock(back, now: now))")
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(fullRed)
            .lineLimit(1)
            .fixedSize()
        }
    }
}

// MARK: - Pieces

/// "Lagoon" at the bottom of the open island
struct Wordmark: View {
    let openedAt: Date
    private let letters = Array("Lagoon")
    private static let neon = (r: 1.00, g: 0.16, b: 0.70)      // neon pink
    private static let white = (r: 1.00, g: 1.00, b: 1.00)

    var body: some View {
        // Letters fly in from scattered spots and snap together; then every few seconds
        // a stadium wave rolls through them left to right, turning each letter from neon pink to white
        TimelineView(.animation(minimumInterval: 1.0 / 40.0)) { ctx in
            let t = (clockOverride ?? ctx.date).timeIntervalSince(openedAt)
            HStack(spacing: 1.2) {
                ForEach(letters.indices, id: \.self) { i in
                    let n = Double(letters.count - 1)
                    let p = min(1, max(0, (t - 0.18 - Double(i) * 0.07) / 0.55))
                    let e = easeOutBack(p)
                    let spread = Double(i) - n / 2
                    let w = Self.wave(t: t, index: i)
                    let base = Self.mix(w)
                    Text(String(letters[i]))
                        .font(.system(size: 12, weight: .black).italic())
                        .foregroundStyle(LinearGradient(
                            colors: [Self.mix(min(1, w + 0.45)), base],
                            startPoint: .top, endPoint: .bottom))
                        .shadow(color: Self.mix(0).opacity(0.6 + 0.4 * w), radius: 3 + 3 * w)
                        .offset(x: CGFloat((1 - e) * spread * 9),
                                y: CGFloat((1 - e) * (i.isMultiple(of: 2) ? -9 : 9) - 5 * w))
                        .rotationEffect(.degrees((1 - e) * (i.isMultiple(of: 2) ? -24 : 24) - 8 * w))
                        .scaleEffect((0.5 + 0.5 * e) * (1 + 0.2 * w), anchor: .bottom)
                        .blur(radius: (1 - p) * 3)
                        .opacity(p)
                }
            }
        }
        .fixedSize()
    }

    /// 0…1 lift of one letter in the wave: a sine bump that passes left to right every 4.5 s
    static func wave(t: Double, index i: Int) -> Double {
        guard t > 1.6 else { return 0 }
        let local = fmod(t - 1.6, 4.5) - Double(i) * 0.09
        guard local > 0, local < 0.5 else { return 0 }
        return sin(.pi * local / 0.5)
    }

    /// Neon pink (0) → white (1)
    static func mix(_ x: Double) -> Color {
        Color(red: neon.r + (white.r - neon.r) * x,
              green: neon.g + (white.g - neon.g) * x,
              blue: neon.b + (white.b - neon.b) * x)
    }
}

/// Blur + scale + fade used for the expanded content's appear / disappear
struct Bloom: ViewModifier {
    let progress: Double
    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .blur(radius: (1 - progress) * 10)
            .scaleEffect(x: 0.82 + 0.18 * progress, y: 0.6 + 0.4 * progress, anchor: .top)
    }
}

/// Toast entrance: drops out from under the island, blurred and squeezed, then settles
struct Drop: ViewModifier {
    let p: Double
    func body(content: Content) -> some View {
        content
            .opacity(p)
            .blur(radius: (1 - p) * 8)
            .scaleEffect(x: 0.7 + 0.3 * p, y: 0.4 + 0.6 * p, anchor: .top)
            .offset(y: (1 - p) * -24)
    }
}

/// Liquid-glass toast: a spinner while loading, then it morphs in place into the result
struct ToastView: View {
    let toast: SessionStore.Toast

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                switch toast.phase {
                case .loading:
                    TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { ctx in
                        let a = (clockOverride ?? ctx.date).timeIntervalSinceReferenceDate * 420
                        Circle().trim(from: 0.08, to: 0.78)
                            .stroke(claudeOrange, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                            .rotationEffect(.degrees(a.truncatingRemainder(dividingBy: 360)))
                    }
                    .frame(width: 16, height: 16)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                case .success:
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.black, doneGreen)
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                case .failure:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.black, waitYellow)
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                }
            }
            .frame(width: 22, height: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                if !toast.detail.isEmpty {
                    Text(toast.detail)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(alignment: .bottomLeading) {
            // Countdown hairline until the toast leaves
            if toast.phase != .loading {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
                    let p = min(1, max(0, (clockOverride ?? ctx.date).timeIntervalSince(toast.since) / 3.4))
                    GeometryReader { g in
                        Capsule().fill(toastColor.opacity(0.7))
                            .frame(width: g.size.width * (1 - p), height: 2)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 3)
                }
            }
        }
        .background(Capsule().fill(Color.black.opacity(glassEnabled ? 0.35 : 0.82)))
        .liquidGlass(tint: toastColor.opacity(0.14), radius: 24)
        .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
    }

    private var toastColor: Color {
        switch toast.phase {
        case .loading: return claudeOrange
        case .success: return doneGreen
        case .failure: return waitYellow
        }
    }
}

/// Glass glint that sweeps across the island when a session finishes
struct Shimmer: View {
    let t: Double
    var body: some View {
        GeometryReader { geo in
            let p = min(1, t / 1.2)
            LinearGradient(colors: [.clear, .white.opacity(0.38), .white.opacity(0.08), .clear],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: geo.size.width * 0.35)
                .rotationEffect(.degrees(14))
                .offset(x: -geo.size.width * 0.4 + geo.size.width * 1.4 * p)
                .blendMode(.plusLighter)
        }
    }
}

func easeOutBack(_ x: Double) -> Double {
    let c1 = 1.70158, c3 = c1 + 1
    return 1 + c3 * pow(x - 1, 3) + c1 * pow(x - 1, 2)
}

/// Plan steps: one capsule per step
struct StepBar: View {
    let plan: [PlanItem]
    let openedAt: Date

    var body: some View {
        let settled = (clockOverride ?? Date()).timeIntervalSince(openedAt) > 1.6
        let working = plan.contains { $0.status == "in_progress" }
        // Steps fill one after another when the island opens; the active step carries a moving sheen
        TimelineView(.animation(minimumInterval: 1.0 / 40.0, paused: settled && !working)) { ctx in
            let t = (clockOverride ?? ctx.date).timeIntervalSince(openedAt)
            let clock = (clockOverride ?? ctx.date).timeIntervalSinceReferenceDate
            HStack(spacing: 4) {
                ForEach(Array(plan.prefix(12).enumerated()), id: \.offset) { i, item in
                    let fill = easeOutBack(min(1, max(0, (t - 0.15 - Double(i) * 0.09) / 0.35)))
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.14))
                        if item.status != "pending" {
                            GeometryReader { g in
                                Capsule()
                                    .fill(color(item.status))
                                    .frame(width: max(0, g.size.width * min(1.05, fill)))
                                    .overlay {
                                        if item.status == "in_progress" {
                                            Sheen(phase: clock).clipShape(Capsule())
                                        }
                                    }
                            }
                        }
                    }
                    .frame(height: 5)
                }
            }
        }
        .frame(maxWidth: 130)
    }

    private func color(_ st: String) -> Color {
        switch st {
        case "completed": return doneGreen
        case "in_progress": return claudeOrange
        default: return .white.opacity(0.14)
        }
    }
}

/// Light band that slides across the active step
struct Sheen: View {
    let phase: Double
    var body: some View {
        GeometryReader { g in
            let p = phase.truncatingRemainder(dividingBy: 1.4) / 1.4
            LinearGradient(colors: [.clear, .white.opacity(0.7), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: g.size.width * 0.6)
                .offset(x: -g.size.width * 0.6 + g.size.width * 1.6 * p)
                .blendMode(.plusLighter)
        }
    }
}

func barColor(_ f: Double) -> Color {
    if f < 0.6 { return doneGreen }
    if f < 0.85 { return waitYellow }
    return fullRed
}

/// The island's whole vocabulary: dancing bars = working, check = done,
/// question mark = needs an answer, hand = quiet mid-turn, moon = idle
struct StatusGlyph: View {
    let status: SessionStatus
    let size: CGFloat

    var body: some View {
        switch status {
        case .working:
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { ctx in
                let t = (clockOverride ?? ctx.date).timeIntervalSinceReferenceDate
                HStack(alignment: .center, spacing: size * 0.14) {
                    ForEach(0..<3, id: \.self) { i in
                        let h = 0.35 + 0.65 * (sin(t * 7 + Double(i) * 1.1) + 1) / 2
                        Capsule()
                            .fill(claudeOrange)
                            .frame(width: size * 0.2, height: size * h)
                    }
                }
                .frame(width: size, height: size)
            }
        case .done: symbol("checkmark.circle.fill", doneGreen)
        case .asking: symbol("questionmark.circle.fill", waitYellow)
        case .stalled: symbol("hand.raised.circle.fill", waitYellow)
        case .idle:
            Image(systemName: "moon.fill")
                .font(.system(size: size * 0.85))
                .foregroundStyle(.white.opacity(0.35))
        }
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.black, color)
    }
}

struct ClaudeMark: View {
    let dim: Bool
    let size: CGFloat
    var turning = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !turning)) { ctx in
            let t = (clockOverride ?? ctx.date).timeIntervalSinceReferenceDate
            Image(systemName: "asterisk")
                .font(.system(size: size, weight: .heavy))
                .foregroundStyle(dim ? Color.white.opacity(0.35) : claudeOrange)
                .rotationEffect(.degrees(turning ? fmod(t * 40, 360) : 0))
        }
    }
}
