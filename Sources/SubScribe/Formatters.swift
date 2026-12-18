import Foundation
import SubScribeCore

enum Fmt {
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
    /// "5:30 PM" — 12-hour, locale-stable.
    private static let time12: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "h:mm a"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()
    /// "Dec 2026"
    private static let monthYear: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM yyyy"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    /// "just now" / "12 min ago" / "5:30 PM" (earlier today) / full date.
    static func relativeUpdated(_ date: Date, now: Date = Date()) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if Calendar.current.isDate(date, inSameDayAs: now) {
            return time12.string(from: date)
        }
        return dateTime(date)
    }

    /// "5:30 PM 18th Dec 2026"
    static func dateTime(_ date: Date) -> String {
        let day = Calendar.current.component(.day, from: date)
        let suffix: String
        switch day {
        case 11...13: suffix = "th"
        default:
            switch day % 10 {
            case 1: suffix = "st"
            case 2: suffix = "nd"
            case 3: suffix = "rd"
            default: suffix = "th"
            }
        }
        return "\(time12.string(from: date)) \(day)\(suffix) \(monthYear.string(from: date))"
    }
    private static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("dMMM")
        return formatter
    }()
    private static let dayTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("dMMM HH:mm")
        return formatter
    }()

    static func clockTime(_ date: Date) -> String {
        clock.string(from: date)
    }

    /// "in 3h 12m" / "in 45m" / "now"; nil reset + zero use = "no active window"
    /// (Anthropic returns resets_at: null while a 5h window is inactive).
    static func countdown(until date: Date, now: Date = Date()) -> String {
        let seconds = Int(date.timeIntervalSince(now).rounded())
        if seconds <= 0 { return "now" }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 {
            return minutes > 0 ? "in \(hours)h \(minutes)m" : "in \(hours)h"
        }
        return "in \(max(minutes, 1))m"
    }

    /// Session resets as a countdown, weekly as a calendar date ("23 Dec", time when not midnight).
    static func resetText(for window: WindowSnapshot, now: Date = Date()) -> String {
        if window.resetsAt == nil {
            return window.utilization <= 0 ? "no active window" : "unknown time"
        }
        switch window.kind {
        case .session:
            return countdown(until: window.resetsAt!, now: now)
        case .weekly:
            guard let resetsAt = window.resetsAt else { return "unknown time" }
            let parts = Calendar.current.dateComponents([.hour, .minute], from: resetsAt)
            if parts.hour == 0 && parts.minute == 0 {
                return day.string(from: resetsAt)
            }
            return dayTime.string(from: resetsAt)
        }
    }

    /// "Credits · $8.40 of $10.00 used · $1.60 left" or "Balance $8.40".
    static func creditLine(_ credits: CreditBalance) -> String {
        let currency = credits.currency == "USD" ? "$" : "\(credits.currency) "
        let used = String(format: "%.2f", credits.used)
        if let total = credits.total {
            let totalText = String(format: "%.2f", total)
            let left = credits.remaining.map { String(format: "%.2f", $0) } ?? "0"
            return "\(currency)\(used) of \(currency)\(totalText) used · \(currency)\(left) left"
        }
        return "Balance \(currency)\(used)"
    }

    /// "Session 40% used · resets in 3h 12m" — or "limit reached" at 100%.
    static func windowLine(_ window: WindowSnapshot) -> String {
        let kind = window.kind.displayName
        let reset = resetText(for: window)
        if window.utilization >= 100 {
            return "\(kind) limit reached · resets \(reset)"
        }
        return "\(kind) \(Int(window.utilization.rounded()))% used · resets \(reset)"
    }
}
