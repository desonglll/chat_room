import Foundation

nonisolated enum DateFormatting {
    private static let fractionalISOStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let plainISOStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: false)

    static func parseISO(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        return (try? fractionalISOStyle.parse(raw)) ?? (try? plainISOStyle.parse(raw))
    }

    static func chatListTime(_ iso: String?) -> String {
        guard let date = parseISO(iso) else { return "" }
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        }
        if cal.isDateInYesterday(date) {
            return "昨天"
        }
        if let weekAgo = cal.date(byAdding: .day, value: -6, to: Date()), date >= weekAgo {
            return date.formatted(.dateTime.weekday(.abbreviated).locale(Locale(identifier: "zh_CN")))
        }
        if cal.isDate(date, equalTo: Date(), toGranularity: .year) {
            return date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits).locale(Locale(identifier: "zh_CN")))
        }
        return date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits))
    }

    static func messageTime(_ iso: String?) -> String {
        guard let date = parseISO(iso) else { return "" }
        return date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }

    static func daySectionLabel(_ iso: String?) -> String {
        guard let date = parseISO(iso) else { return "" }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "今天" }
        if cal.isDateInYesterday(date) { return "昨天" }
        if cal.isDate(date, equalTo: Date(), toGranularity: .year) {
            return date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits).locale(Locale(identifier: "zh_CN")))
        }
        return date.formatted(.dateTime.year().month(.defaultDigits).day(.defaultDigits).locale(Locale(identifier: "zh_CN")))
    }

    static func dayKey(_ iso: String?) -> String {
        guard let date = parseISO(iso) else { return "" }
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(comps.year ?? 0)-\(comps.month ?? 0)-\(comps.day ?? 0)"
    }

    static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    static func formatDuration(ms: Int) -> String {
        let totalSeconds = max(0, (ms + 500) / 1000)
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }
}
