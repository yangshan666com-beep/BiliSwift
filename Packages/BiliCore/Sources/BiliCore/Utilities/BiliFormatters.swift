import Foundation

public enum BiliFormatters {
    /// Formats counts into Bilibili's iconic Chinese compact format (e.g., `12.3万`, `1.5亿`).
    public static func compactCount(_ count: Int) -> String {
        if count >= 100_000_000 {
            return String(format: "%.1f亿", Double(count) / 100_000_000.0)
        } else if count >= 10_000 {
            return String(format: "%.1f万", Double(count) / 10_000.0)
        }
        return "\(count)"
    }

    /// Formats seconds into `MM:SS` or `H:MM:SS`.
    public static func duration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    /// Formats Unix timestamp into relative Chinese date string.
    public static func relativeDate(unixSeconds: Int64) -> String {
        guard unixSeconds > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(unixSeconds))
        let diff = Date().timeIntervalSince(date)
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(Int(diff / 60))分钟前" }
        if diff < 86400 { return "\(Int(diff / 3600))小时前" }
        if diff < 86400 * 7 { return "\(Int(diff / 86400))天前" }

        let calendar = Calendar.current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let monthDay = "\(parts.month ?? 1)-\(parts.day ?? 1)"
        if parts.year == calendar.component(.year, from: .now) { return monthDay }
        return "\(parts.year ?? 0)-\(monthDay)"
    }
}
