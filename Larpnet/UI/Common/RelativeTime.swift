import Foundation

/// Short relative-time labels for status/notification timestamps (e.g. "2h", "3d"), the
/// counterpart of Android's `ui/common/RelativeTime.kt`.
enum RelativeTime {
    static func short(from date: Date, relativeTo now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return String(localized: "\(Int(seconds / 60))m", comment: "minutes ago, short")
        case ..<86400: return String(localized: "\(Int(seconds / 3600))h", comment: "hours ago, short")
        case ..<(86400 * 7): return String(localized: "\(Int(seconds / 86400))d", comment: "days ago, short")
        default:
            let formatter = DateFormatter()
            formatter.dateFormat = "d MMM"
            return formatter.string(from: date)
        }
    }
}
