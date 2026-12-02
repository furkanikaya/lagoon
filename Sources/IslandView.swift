import SwiftUI

struct NotchGeometry {
    var width: CGFloat
    var height: CGFloat
    static let wing: CGFloat = 40
    static let celebrateWing: CGFloat = 118
    static let maxExpanded = CGSize(width: 620, height: 262)

    var collapsedSize: CGSize { CGSize(width: width + Self.wing * 2, height: height) }
    var celebrateSize: CGSize { CGSize(width: width + Self.celebrateWing * 2, height: height) }

    static func expandedSize(count: Int) -> CGSize {
        CGSize(width: count >= 2 ? 620 : 380, height: 262)
    }

    func size(for store: SessionStore) -> CGSize {
        if store.expanded { return Self.expandedSize(count: store.sessions.count) }
        if store.celebration != nil { return celebrateSize }
        return collapsedSize
    }
}

/// Glass can't be rendered offscreen (snapshots); a flat translucent fill is used there instead
var glassEnabled = true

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

    @ViewBuilder
    func glassContainer(spacing: CGFloat) -> some View {
        if glassEnabled { GlassEffectContainer(spacing: spacing) { self } } else { self }
    }
}

let claudeOrange = Color(red: 0.89, green: 0.50, blue: 0.36)
let doneGreen = Color(red: 0.36, green: 0.86, blue: 0.50)
let waitYellow = Color(red: 0.98, green: 0.78, blue: 0.28)

// MARK: - Ada

struct IslandView: View {
    @ObservedObject var store: SessionStore
    let notch: NotchGeometry

    var body: some View {
        VStack(spacing: 10) {
            TimelineView(.animation(paused: store.celebration == nil)) { ctx in
                let t = store.celebration.map { (clockOverride ?? ctx.date).timeIntervalSince($0.start) } ?? 99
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
        let radius: CGFloat = store.expanded ? 32 : 13
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius,
                                           style: .continuous)
        // Jelly wobble: damped sine
        let jelly = t < 2.4 ? exp(-2.4 * t) * sin(t * 15) : 0
        let glow = t < 2.4 ? max(0, 1 - t / 2.4) : 0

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
            if t < 1.6 { Shimmer(t: t).allowsHitTesting(false) }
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
        .animation(.spring(response: 0.5, dampingFraction: 0.62), value: store.celebration)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: store.sessions.count)
    }
}

/// "Lagoon" in short, bold italic type under the open island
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

// MARK: - Collapsed

struct CollapsedView: View {
    @ObservedObject var store: SessionStore
    let notch: NotchGeometry
    let t: Double

    var body: some View {
        HStack(spacing: 0) {
            if let c = store.celebration {
                // Finished: check on the left, project name on the right
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(doneGreen)
                        .scaleEffect(t < 0.6 ? 0.6 + t / 1.5 : 1)
                    Text("Done")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 14)
                .frame(width: NotchGeometry.celebrateWing, height: notch.height)

                Spacer(minLength: notch.width)

                Text(c.project)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.trailing, 14)
                    .frame(width: NotchGeometry.celebrateWing, height: notch.height, alignment: .trailing)
            } else {
                ClaudeMark(dim: store.aggregateStatus == .idle, size: 14)
                    .frame(width: NotchGeometry.wing, height: notch.height)
                Spacer(minLength: notch.width)
                StatusGlyph(status: store.aggregateStatus, size: 15)
                    .frame(width: NotchGeometry.wing, height: notch.height)
            }
        }
    }
}

// MARK: - Expanded

struct ExpandedView: View {
    @ObservedObject var store: SessionStore
    let notch: NotchGeometry

    var body: some View {
        VStack(spacing: 0) {
            // Logo · 5-hour reset | camera | weekly reset · page dots
            ZStack {
                HStack {
                    ClaudeMark(dim: false, size: 14)
                    Spacer(minLength: notch.width)
                    PageDots(count: store.pageCount, current: store.page)
                }
                .padding(.horizontal, 22)
                HStack(spacing: notch.width + 18) {
                    ResetLabel(kind: "5h", date: store.resets.fiveHour, exact: store.resets.fiveHourHit,
                               hit: store.resets.fiveHourHit, now: store.now)
                        .frame(width: 92, alignment: .trailing)
                    ResetLabel(kind: "week", date: store.resets.weekly, exact: true,
                               hit: store.resets.weekly != nil, now: store.now)
                        .frame(width: 92, alignment: .leading)
                }
            }
            .frame(height: notch.height)

            if store.sessions.isEmpty {
                Image(systemName: "moon.zzz.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white.opacity(0.3))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Pager(store: store)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 2)
            }
            Wordmark(openedAt: store.expandedAt)
                .frame(height: 18)
                .padding(.bottom, 3)
        }
    }
}

struct Pager: View {
    @ObservedObject var store: SessionStore

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let pages = store.pages
            let drag = rubberBand(store.dragOffset, page: store.page, count: pages.count)
            let x = -CGFloat(store.page) * w + drag

            HStack(spacing: 0) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { p, items in
                        // Page distance from center → scale / blur (liquid paging feel)
                        let dist = min(1, abs(CGFloat(p) * w + x) / w)
                        let stretch = 1 + min(0.06, abs(drag) / w * 0.12)
                        HStack(spacing: 10) {
                            ForEach(items) { s in
                                SessionCard(s: s, limit: store.contextLimit(for: s), now: store.now, openedAt: store.expandedAt,
                                            compactHint: store.compactHintID == s.id,
                                            onCompact: { store.requestCompact(s) })
                            }
                        }
                        .frame(width: w)
                        .scaleEffect(x: (1 - 0.1 * dist) * stretch, y: 1 - 0.1 * dist)
                        .blur(radius: 5 * dist)
                        .opacity(1 - 0.5 * dist)
                    }
                }
                .frame(width: w * CGFloat(max(pages.count, 1)), alignment: .leading)
                .glassContainer(spacing: 14)
                .offset(x: x)
            .frame(width: w, height: geo.size.height, alignment: .leading)
            .clipped()
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { v in store.dragOffset = v.translation.width }
                    .onEnded { v in
                        let predicted = v.predictedEndTranslation.width
                        withAnimation(.spring(response: 0.48, dampingFraction: 0.72)) {
                            if predicted < -w * 0.25 { store.step(1) }
                            else if predicted > w * 0.25 { store.step(-1) }
                            store.dragOffset = 0
                        }
                    }
            )
        }
    }

    private func rubberBand(_ d: CGFloat, page: Int, count: Int) -> CGFloat {
        if (page == 0 && d > 0) || (page >= count - 1 && d < 0) { return d * 0.25 }
        return d
    }
}

// MARK: - Session card

struct SessionCard: View {
    let s: SessionInfo
    let limit: Int
    let now: Date
    let openedAt: Date
    let compactHint: Bool
    let onCompact: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Header: environment on top, chat title below, context ring top-right
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(s.rootProject)
                        if let sub = s.subfolder {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .heavy))
                                .foregroundStyle(.white.opacity(0.4))
                            Text(sub).foregroundStyle(.white.opacity(0.75))
                        }
                    }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                    Text(s.displayName)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                // Labelled so first-time users know what the ring means
                VStack(spacing: 2) {
                    MiniGauge(fraction: Double(s.contextTokens) / Double(max(limit, 1)))
                        .frame(width: 30, height: 30)
                    Text("context")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.45))
                        .fixedSize()
                }
                .help("How full Claude's context window is: \(fmtTokens(s.contextTokens)) of \(fmtTokens(limit)) tokens used. Near 100% Claude starts summarizing older messages.")
            }

            // What it's doing right now
            HStack(spacing: 6) {
                Image(systemName: s.activityIcon)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(s.status.color)
                    .frame(width: 14)
                Text(s.activityVerb.isEmpty ? s.status.label : s.activityVerb)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                if !s.activity.isEmpty {
                    Text(s.activity)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)

            // Minutes per prompt
            PromptBars(s: s, now: now, openedAt: openedAt)

            // Prompt timing + compact button
            HStack(spacing: 6) {
                TimingRow(s: s, now: now)
                Spacer(minLength: 4)
                CompactButton(hinted: compactHint, fraction: Double(s.contextTokens) / Double(max(limit, 1)),
                              action: onCompact)
            }

            // Tasks
            TaskProgress(plan: s.plan, status: s.status, openedAt: openedAt)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .liquidGlass(tint: s.status.color.opacity(0.10), radius: 22)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: s.completedSteps)
    }
}

/// Reset time beside the camera: "5h ↻ ~16:00" (estimate) or "5h full · 14:30" (limit hit, exact)
struct ResetLabel: View {
    let kind: String
    let date: Date?
    let exact: Bool
    let hit: Bool
    let now: Date

    var body: some View {
        if let date, date > now {
            HStack(spacing: 4) {
                Text(kind)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.45))
                Image(systemName: hit ? "hourglass" : "arrow.clockwise")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(hit ? Color.red.opacity(0.9) : .white.opacity(0.5))
                Text((exact ? "" : "~") + Self.clock(date, now: now))
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(hit ? Color(red: 1, green: 0.45, blue: 0.4) : .white.opacity(0.88))
            }
            .fixedSize()
            .help(help(date))
        }
    }

    private func help(_ date: Date) -> String {
        let name = kind == "5h" ? "5-hour limit" : "Weekly limit"
        let sec = Int(max(0, date.timeIntervalSince(now)))
        let left = sec >= 86400 ? "\(sec / 86400)d \((sec % 86400) / 3600)h"
                 : sec >= 3600 ? "\(sec / 3600)h \((sec % 3600) / 60)m" : "\(max(1, sec / 60))m"
        if hit { return "\(name) reached. Resets in \(left)." }
        return "\(name) window resets in about \(left). Estimated from local activity; claude.ai web and mobile use isn't counted."
    }

    static func clock(_ d: Date, now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = Calendar.current.isDate(d, inSameDayAs: now) ? "HH:mm" : "EEE HH:mm"
        return f.string(from: d)
    }
}

/// Minutes per prompt: one bar per prompt with its duration under it, the current one in color,
/// and a dashed line for the average
struct PromptBars: View {
    let s: SessionInfo
    let now: Date
    let openedAt: Date
    private let maxBars = 8
    private let barArea: CGFloat = 26

    private var current: TimeInterval? {
        guard let start = s.turnStart else { return nil }
        let end = s.lastKind == "end" ? (s.lastEventAt ?? now) : now
        return max(0, end.timeIntervalSince(start))
    }

    var body: some View {
        let past = Array(s.turnDurations.suffix(maxBars - (current == nil ? 0 : 1)))
        let values = past + (current.map { [$0] } ?? [])
        let all = s.turnDurations + (current.map { [$0] } ?? [])
        let avg = all.isEmpty ? 0 : all.reduce(0, +) / Double(all.count)
        let peak = max(60, values.max() ?? 60, avg)
        let live = s.lastKind != "end" && current != nil
        let settled = (clockOverride ?? Date()).timeIntervalSince(openedAt) > 1.4
        let accent = live ? claudeOrange : doneGreen

        HStack(alignment: .bottom, spacing: 10) {
            if values.isEmpty {
                Text("No prompts yet")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.35))
                    .frame(maxWidth: .infinity, minHeight: barArea + 12, alignment: .leading)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 40.0, paused: settled && !live)) { ctx in
                    let t = (clockOverride ?? ctx.date).timeIntervalSince(openedAt)
                    let clock = (clockOverride ?? ctx.date).timeIntervalSinceReferenceDate
                    HStack(alignment: .bottom, spacing: 5) {
                        ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                            let isCur = current != nil && i == values.count - 1
                            let grow = easeOutBack(min(1, max(0, (t - 0.12 - Double(i) * 0.05) / 0.5)))
                            let h = max(3, barArea * CGFloat(v / peak))
                            VStack(spacing: 2) {
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(isCur ? AnyShapeStyle(accent) : AnyShapeStyle(.white.opacity(0.22)))
                                    .overlay {
                                        if isCur && live {
                                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                                .fill(.white.opacity(0.25 * (sin(clock * 3) + 1) / 2))
                                        }
                                    }
                                    .shadow(color: isCur ? accent.opacity(0.6) : .clear, radius: 4)
                                    .frame(height: max(2, h * grow))
                                    .frame(height: barArea, alignment: .bottom)
                                Text(minutes(v))
                                    .font(.system(size: 8.5, weight: isCur ? .bold : .medium, design: .rounded))
                                    .foregroundStyle(isCur ? accent : .white.opacity(0.45))
                                    .contentTransition(.numericText())
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                            .frame(maxWidth: 26)
                        }
                    }
                    .overlay(alignment: .top) {
                        // Average line, positioned within the bar area
                        GeometryReader { g in
                            Path { p in
                                let y = barArea - barArea * CGFloat(avg / peak)
                                p.move(to: CGPoint(x: 0, y: y))
                                p.addLine(to: CGPoint(x: g.size.width, y: y))
                            }
                            .stroke(.white.opacity(0.35), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2.5]))
                        }
                        .frame(height: barArea)
                        .opacity(min(1, max(0, (t - 0.5) / 0.4)))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 1) {
                    Text("avg")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.4))
                    Text(minutes(avg))
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("per prompt")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.4))
                }
                .fixedSize()
            }
        }
        .help("Minutes each prompt took. The colored bar is the latest prompt; the dashed line is the average.")
    }

    private func minutes(_ t: TimeInterval) -> String {
        let m = t / 60
        if m < 1 { return "<1m" }
        if m < 10 { return String(format: "%.0fm", m.rounded(.down)) }
        if m < 60 { return "\(Int(m))m" }
        return "\(Int(m / 60))h"
    }
}

/// Copies /compact and focuses Claude; turns into a "paste" hint right after
struct CompactButton: View {
    let hinted: Bool
    let fraction: Double
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: hinted ? "doc.on.clipboard.fill" : "arrow.down.right.and.arrow.up.left")
                    .font(.system(size: 9, weight: .bold))
                Text(hinted ? "Paste ⌘V + ↩" : "Compact")
                    .font(.system(size: 10, weight: .semibold))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(hinted ? doneGreen : (fraction >= 0.6 ? barColor(fraction) : .white.opacity(0.8)))
            .background(Capsule().fill(.white.opacity(hinted ? 0.14 : 0.08)))
            .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 0.5))
            .contentTransition(.interpolate)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Shrink this session's context: copies /compact and opens Claude so you can paste it")
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: hinted)
    }
}

/// How long the last prompt has been running, or how long it took and how long ago it finished
struct TimingRow: View {
    let s: SessionInfo
    let now: Date

    var body: some View {
        HStack(spacing: 5) {
            if let start = s.turnStart {
                if s.lastKind == "end", let end = s.lastEventAt {
                    Image(systemName: "flag.checkered")
                        .foregroundStyle(doneGreen)
                    Text("Took \(short(end.timeIntervalSince(start)))")
                        .foregroundStyle(.white.opacity(0.8))
                    Text("· \(ago(now.timeIntervalSince(end)))")
                        .foregroundStyle(.white.opacity(0.45))
                } else {
                    Image(systemName: "timer")
                        .foregroundStyle(claudeOrange)
                    Text("Running for \(short(now.timeIntervalSince(start)))")
                        .foregroundStyle(.white.opacity(0.8))
                        .contentTransition(.numericText())
                }
            } else {
                Image(systemName: "timer").foregroundStyle(.white.opacity(0.3))
                Text("No prompt yet").foregroundStyle(.white.opacity(0.35))
            }
        }
        .font(.system(size: 10.5, weight: .medium))
        .lineLimit(1)
    }

    private func ago(_ t: TimeInterval) -> String {
        let sec = Int(max(0, t))
        if sec < 60 { return "just now" }
        if sec < 3600 { return "\(sec / 60)m ago" }
        if sec < 86400 { return "\(sec / 3600)h ago" }
        return "\(sec / 86400)d ago"
    }

    private func short(_ t: TimeInterval) -> String {
        let sec = Int(max(0, t))
        if sec < 60 { return "\(sec)s" }
        if sec < 3600 { return "\(sec / 60)m \(sec % 60)s" }
        if sec < 86400 { return "\(sec / 3600)h \((sec % 3600) / 60)m" }
        return "\(sec / 86400)d"
    }
}

struct TaskProgress: View {
    let plan: [PlanItem]
    let status: SessionStatus
    let openedAt: Date

    var body: some View {
        if plan.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet").font(.system(size: 10)).frame(width: 14)
                Text("No task list")
            }
            .font(.system(size: 11))
            .foregroundStyle(.white.opacity(0.35))
        } else {
            let done = plan.filter { $0.status == "completed" }.count
            let current = plan.first(where: { $0.status == "in_progress" })
                ?? plan.first(where: { $0.status == "pending" })
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    StepBar(plan: plan, openedAt: openedAt)
                    Text(done == plan.count ? "All tasks done" : "\(done) of \(plan.count) tasks done")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(done == plan.count ? doneGreen : .white.opacity(0.75))
                        .fixedSize()
                    Spacer(minLength: 0)
                }
                if let c = current, done < plan.count {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(claudeOrange)
                        Text(c.content)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                    }
                }
            }
        }
    }
}

/// Small context-usage ring in the top-right corner
struct MiniGauge: View {
    let fraction: Double

    var body: some View {
        let f = min(1, max(0, fraction))
        ZStack {
            Circle().stroke(.white.opacity(0.12), lineWidth: 3)
            Circle().trim(from: 0, to: f)
                .stroke(barColor(f), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int((f * 100).rounded()))%")
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.9))
                .contentTransition(.numericText())
        }
        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: f)
    }
}

/// Pulse chart of tool calls in the last 15 minutes; a beating dot at the end while working
struct Heartbeat: View {
    let beats: [Date]
    let now: Date
    let color: Color
    let live: Bool
    let openedAt: Date
    private let buckets = 36
    private let window: TimeInterval = 15 * 60

    var body: some View {
        let counts = bucketed()
        let peak = max(1, counts.max() ?? 1)
        let settled = (clockOverride ?? Date()).timeIntervalSince(openedAt) > 1.6
        // Bars grow in from the left when the island opens; while working they ripple like a wave
        TimelineView(.animation(minimumInterval: 1.0 / 40.0, paused: settled && !live)) { ctx in
            let t = (clockOverride ?? ctx.date).timeIntervalSince(openedAt)
            let clock = (clockOverride ?? ctx.date).timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<buckets, id: \.self) { i in
                    let v = Double(counts[i]) / Double(peak)
                    let grow = easeOutBack(min(1, max(0, (t - Double(i) * 0.018) / 0.45)))
                    let wave = live ? 1 + 0.22 * sin(clock * 6 - Double(i) * 0.45) : 1
                    let h = counts[i] == 0 ? 3 : max(5, 20 * v * wave)
                    Capsule()
                        .fill(counts[i] == 0 ? Color.white.opacity(0.08) : color.opacity(0.35 + 0.65 * v))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(2, h * grow))
                }
                if live {
                    let p = (sin(clock * 4) + 1) / 2
                    Circle().fill(color)
                        .frame(width: 6, height: 6)
                        .shadow(color: color, radius: 2 + 4 * p)
                        .scaleEffect(0.8 + 0.4 * p)
                        .frame(width: 8, height: 20, alignment: .center)
                }
            }
            .frame(height: 20, alignment: .bottom)
        }
        .animation(.easeOut(duration: 0.4), value: counts)
    }

    private func bucketed() -> [Int] {
        var c = Array(repeating: 0, count: buckets)
        let size = window / Double(buckets)
        for b in beats {
            let age = now.timeIntervalSince(b)
            guard age >= 0, age < window else { continue }
            let idx = buckets - 1 - Int(age / size)
            if idx >= 0, idx < buckets { c[idx] += 1 }
        }
        return c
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
                    .frame(height: 7)
                }
            }
        }
        .frame(maxWidth: 120)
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
    return Color(red: 0.97, green: 0.38, blue: 0.33)
}

/// Status glyph: dancing bars while working, check when done, hand when waiting, moon when idle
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
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.black, doneGreen)
        case .stalled:
            Image(systemName: "hand.raised.circle.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.black, waitYellow)
        case .idle:
            Image(systemName: "moon.fill")
                .font(.system(size: size * 0.85))
                .foregroundStyle(.white.opacity(0.35))
        }
    }
}

struct ClaudeMark: View {
    let dim: Bool
    let size: CGFloat

    var body: some View {
        Image(systemName: "asterisk")
            .font(.system(size: size, weight: .heavy))
            .foregroundStyle(dim ? Color.white.opacity(0.35) : claudeOrange)
    }
}

struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 5) {
            if count > 1 {
                ForEach(0..<count, id: \.self) { i in
                    Capsule()
                        .fill(.white.opacity(i == current ? 0.95 : 0.25))
                        .frame(width: i == current ? 14 : 6, height: 6)
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: current)
    }
}

/// When set (video rendering), all time-based animations use this clock instead of the wall clock
var clockOverride: Date?
