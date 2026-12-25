import Foundation

/// When Claude's plan limits reset, worked out from local transcripts only.
/// - A limit that was hit leaves an exact `resetsAt` in the transcript.
/// - Otherwise the 5-hour window is estimated: it opens with the first message after the
///   previous window ended (rounded down to the hour) and closes 5 hours later. Usage from
///   claude.ai web or mobile isn't on disk, so this can drift; it's shown with a "~".
struct LimitResets: Equatable {
    var fiveHour: Date?
    var fiveHourHit = false      // limit reached; `fiveHour` is exact
    var weekly: Date?            // only known once the weekly limit was hit

    /// When Claude can work again, if a limit was hit
    var blockedUntil: Date? {
        [fiveHourHit ? fiveHour : nil, weekly].compactMap { $0 }.max()
    }
}

enum ResetScanner {
    private static let window: TimeInterval = 5 * 3600
    private static let tailBytes: UInt64 = 1_500_000
    private static let hitRegex = try! NSRegularExpression(
        pattern: #""resetsAt":(\d{9,11})[^{}]*?"rateLimitType":"([a-z_]+)""#)
    private static let tsRegex = try! NSRegularExpression(
        pattern: #""timestamp":"(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z)""#)
    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func scan(root: URL, now: Date = Date()) -> LimitResets {
        var out = LimitResets()
        var stamps: [Date] = []
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return out }

        for dir in dirs {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { continue }
            for f in files where f.pathExtension == "jsonl" {
                let m = (try? f.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast
                let age = now.timeIntervalSince(m)
                guard age < 8 * 86400 else { continue }
                let parsed = parse(f, mtime: m, now: now)
                for (type, date) in parsed.hits where date > now {
                    if type == "five_hour" {
                        if !out.fiveHourHit || date > (out.fiveHour ?? .distantPast) {
                            out.fiveHour = date; out.fiveHourHit = true
                        }
                    } else if type.hasPrefix("seven_day") {
                        if date > (out.weekly ?? .distantPast) { out.weekly = date }
                    }
                }
                if age < 86400 { stamps += parsed.stamps.filter { now.timeIntervalSince($0) < 86400 } }
            }
        }

        if !out.fiveHourHit, let end = estimateWindowEnd(stamps, now: now) { out.fiveHour = end }
        return out
    }

    /// Chains 5-hour windows through the day's activity; returns the end of the open window, if any
    static func estimateWindowEnd(_ stamps: [Date], now: Date) -> Date? {
        var end: Date?
        for s in stamps.sorted() {
            if let e = end, s < e { continue }
            let hour = floor(s.timeIntervalSinceReferenceDate / 3600) * 3600
            end = Date(timeIntervalSinceReferenceDate: hour).addingTimeInterval(window)
        }
        guard let end, end > now else { return nil }
        return end
    }

    private struct Parsed { var mtime: Date; var hits: [(String, Date)]; var stamps: [Date] }
    private static var cache: [String: Parsed] = [:]

    /// Limit hits and timestamps in a transcript's tail; re-read only when the file changed
    private static func parse(_ f: URL, mtime: Date, now: Date) -> Parsed {
        if let c = cache[f.path], c.mtime == mtime { return c }
        var p = Parsed(mtime: mtime, hits: [], stamps: [])
        if let text = tail(of: f) {
            let ns = text as NSString
            let range = NSRange(location: 0, length: ns.length)
            for r in hitRegex.matches(in: text, range: range) {
                if let secs = Double(ns.substring(with: r.range(at: 1))) {
                    p.hits.append((ns.substring(with: r.range(at: 2)), Date(timeIntervalSince1970: secs)))
                }
            }
            if now.timeIntervalSince(mtime) < 86400 {
                for r in tsRegex.matches(in: text, range: range) {
                    if let d = iso.date(from: ns.substring(with: r.range(at: 1))) { p.stamps.append(d) }
                }
            }
        }
        cache[f.path] = p
        return p
    }

    private static func tail(of url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > tailBytes ? size - tailBytes : 0)
        guard let data = try? fh.readToEnd() else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

/// "16:00", or "Mon 16:00" on another day
func fmtClock(_ d: Date, now: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = Calendar.current.isDate(d, inSameDayAs: now) ? "HH:mm" : "EEE HH:mm"
    return f.string(from: d)
}
