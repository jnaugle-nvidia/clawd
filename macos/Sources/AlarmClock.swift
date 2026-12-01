import AppKit
import Foundation

// One countdown timer or alarm at a time. It keeps the wall-clock time it rings at (not a
// number of seconds left), so it stays right across sleep, and it is saved in the settings
// so it survives a restart. It runs on its own once-a-second timer rather than the pet's
// frame loop, because that loop stops while he is paused.
public final class AlarmClock
{
    private let cfg: Settings
    private let overlay: Overlay
    private var timer: Timer?
    private var startedWith = 0.0    // the timer's full length, seconds, for the 1-minute warning
    private var warned = false
    private var chimeT = 0.0

    // Called once a second while a timer runs, and when one starts, stops or rings, so the
    // menu-bar countdown can follow along.
    public var Changed: (() -> Void)?

    private let ChimeEvery = 2.5     // seconds between chimes while he's ringing
    private let MissedFor = 3600.0   // a timer that rang while Clawd was closed still rings this late

    public init(_ cfg: Settings, _ overlay: Overlay)
    {
        self.cfg = cfg
        self.overlay = overlay

        // Rang more than an hour ago, while Clawd wasn't running: too stale to shout about.
        if cfg.TimerEnd > 0 && Date().timeIntervalSince1970 - cfg.TimerEnd > MissedFor
        {
            Clear()
        }
        startedWith = Remaining
        UpdateBubble()

        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.Tick(0.5) }
        RunLoop.main.add(t, forMode: .common)       // keeps counting while a menu is open
        timer = t
    }

    // ---- state ----

    public var Running: Bool { return cfg.TimerEnd > 0 }
    public var Ringing: Bool { return overlay.Pet.AlarmRinging }
    public var Label: String { return cfg.TimerLabel }
    public var EndsAt: Date { return Date(timeIntervalSince1970: cfg.TimerEnd) }

    public var Remaining: Double
    {
        return Running ? max(0, cfg.TimerEnd - Date().timeIntervalSince1970) : 0
    }

    // ---- commands ----

    public func Start(_ end: Date, _ label: String)
    {
        overlay.Pet.Acknowledge()                   // a new timer silences the old one
        cfg.TimerEnd = end.timeIntervalSince1970.rounded()
        cfg.TimerLabel = AlarmClock.CleanLabel(label)
        cfg.Save()
        startedWith = Remaining
        warned = false
        UpdateBubble()

        overlay.Pet.SayText("timer set: " + AlarmClock.Format(Remaining), 3)
        overlay.Pet.SetMood(.happy, 1.5)
        overlay.Pet.Emit(0, 4)
        Changed?()
    }

    public func StartFor(_ seconds: Double, _ label: String)
    {
        Start(Date().addingTimeInterval(seconds), label)
    }

    // Cancels a timer that hasn't rung yet, or quiets one that's ringing.
    public func Stop()
    {
        let was = Running
        Clear()
        UpdateBubble()
        if Ringing { overlay.Pet.Acknowledge() }
        else if was { overlay.Pet.SayText("timer cancelled", 2.5) }
        Changed?()
    }

    private func Clear()
    {
        cfg.TimerEnd = 0
        cfg.TimerLabel = ""
        cfg.Save()
    }

    // ---- ticking ----

    private func Tick(_ dt: Double)
    {
        UpdateBubble()
        if Running
        {
            let left = Remaining
            if left <= 0 { Ring() }
            else
            {
                // A heads-up a minute out, for timers long enough that you've forgotten them.
                if !warned && startedWith >= 300 && left <= 60
                {
                    warned = true
                    overlay.Pet.SayText("1 minute left!", 3.5)
                    overlay.Pet.Emit(3, 1)
                }
                Changed?()
            }
        }

        if Ringing
        {
            chimeT -= dt
            if chimeT <= 0 { chimeT = ChimeEvery; if !cfg.TimerSilent { Chime() } }
        }
    }

    private func Ring()
    {
        let label = cfg.TimerLabel
        Clear()
        UpdateBubble()
        if cfg.Paused { overlay.SetPaused(false) }  // he can't tell you if he's hidden
        overlay.Pet.RingAlarm(label.isEmpty ? "time's up!" : label + "!")
        chimeT = 0
        Changed?()
    }

    private func Chime()
    {
        // A built-in system sound: nothing to bundle, and it follows the alert volume.
        (NSSound(named: "Glass") ?? NSSound(named: "Ping"))?.play()
    }

    // The countdown he holds up in his bubble: "4:32 left", or "tea 4:32".
    private func UpdateBubble()
    {
        if !Running { overlay.Pet.TimerText = ""; return }
        let t = AlarmClock.Format(Remaining)
        overlay.Pet.TimerText = cfg.TimerLabel.isEmpty ? t + " left" : cfg.TimerLabel + " " + t
    }

    // ---- text ----

    // "4:05", "1:04:05".
    public static func Format(_ seconds: Double) -> String
    {
        let s = Int(seconds.rounded(.up))
        let h = s / 3600, m = (s / 60) % 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }

    // One line, short enough for his speech bubble.
    public static func CleanLabel(_ s: String) -> String
    {
        let one = s.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return one.count <= 28 ? one : String(one.prefix(27)) + "…"
    }

    // Reads what was typed into "Custom timer or alarm…":
    //   a length — "25", "25m", "1h30m", "1 hr 15 min", "90s" (a bare number is minutes)
    //   a time of day — "3:45pm", "7am", "15:45", "9:30" (the next time it comes round)
    // Anything with a colon or am/pm is a time of day. Returns nil if it can't tell.
    public static func Parse(_ text: String, _ now: Date = Date(), _ cal: Calendar = .current) -> Date?
    {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        if t.isEmpty { return nil }

        if let clock = Match(t, "^(\\d{1,2})(?::(\\d{2}))?\\s*(am|pm|a\\.?m\\.?|p\\.?m\\.?|a|p)?$")
        {
            let hasColon = !clock[2].isEmpty
            let ampm = clock[3]
            if hasColon || !ampm.isEmpty { return ClockTime(clock, now, cal) }
        }

        // A length: one or more number+unit pairs.
        let unitPattern = "(\\d+(?:\\.\\d+)?)\\s*(hours|hour|hrs|hr|h|minutes|minute|mins|min|m|seconds|second|secs|sec|s)?"
        guard let whole = try? NSRegularExpression(pattern: "^(?:\\s*" + unitPattern + "\\s*,?)+$"),
              whole.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil,
              let each = try? NSRegularExpression(pattern: unitPattern) else { return nil }

        var total = 0.0
        for m in each.matches(in: t, range: NSRange(t.startIndex..., in: t))
        {
            guard let nr = Range(m.range(at: 1), in: t), let n = Double(t[nr]) else { return nil }
            let unit = Range(m.range(at: 2), in: t).map { String(t[$0]) } ?? ""
            switch unit.first
            {
            case "h": total += n * 3600
            case "s": total += n
            default:  total += n * 60                // "m", "min", or nothing at all
            }
        }
        if total < 1 || total > 24 * 3600 { return nil }
        return now.addingTimeInterval(total.rounded())
    }

    private static func ClockTime(_ g: [String], _ now: Date, _ cal: Calendar) -> Date?
    {
        guard var hour = Int(g[1]) else { return nil }
        let minute = g[2].isEmpty ? 0 : (Int(g[2]) ?? -1)
        if minute < 0 || minute > 59 { return nil }

        let ampm = g[3]
        var candidates: [Int] = []
        if ampm.hasPrefix("a") || ampm.hasPrefix("p")
        {
            if hour < 1 || hour > 12 { return nil }
            hour %= 12
            if ampm.hasPrefix("p") { hour += 12 }
            candidates = [hour]
        }
        else
        {
            if hour > 23 { return nil }
            // "9:30" with no am/pm: whichever of 9:30 and 21:30 comes round first.
            candidates = (hour >= 1 && hour <= 12) ? [hour % 12, hour % 12 + 12] : [hour]
        }

        var best: Date?
        for h in candidates
        {
            var c = cal.dateComponents([.year, .month, .day], from: now)
            c.hour = h; c.minute = minute; c.second = 0
            guard var d = cal.date(from: c) else { continue }
            if d <= now { d = cal.date(byAdding: .day, value: 1, to: d) ?? d }
            if best == nil || d < best! { best = d }
        }
        return best
    }

    // The capture groups of a whole-string match, "" for groups that didn't take part.
    private static func Match(_ s: String, _ pattern: String) -> [String]?
    {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0 ..< m.numberOfRanges).map { i in
            Range(m.range(at: i), in: s).map { String(s[$0]) } ?? ""
        }
    }
}
