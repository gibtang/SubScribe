import Foundation
import UsagerCore

enum Fmt {
    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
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

    /// "in 3h 12m" / "in 45m" / "now"
    static func countdown(until date: Date?, now: Date = Date()) -> String {
        guard let date else { return "unknown time" }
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
        switch window.kind {
        case .session:
            return countdown(until: window.resetsAt, now: now)
        case .weekly:
            guard let resetsAt = window.resetsAt else { return "unknown time" }
            let parts = Calendar.current.dateComponents([.hour, .minute], from: resetsAt)
            if parts.hour == 0 && parts.minute == 0 {
                return day.string(from: resetsAt)
            }
            return dayTime.string(from: resetsAt)
        }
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
