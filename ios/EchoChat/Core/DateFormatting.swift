import Foundation

nonisolated enum DateFormatting {
    private final class CacheStore: @unchecked Sendable {
        let lock = NSLock()
        var dateCache: [String: Date] = [:]
        var timeCache: [String: String] = [:]
        var dayKeyCache: [String: String] = [:]
        var dayLabelCache: [String: String] = [:]
        var cachedDayStamp: Int = -1
        let maxCacheEntries = 2000

        let hmFormatter: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = "HH:mm"
            return f
        }()

        let mdFormatter: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = "M月d日"
            return f
        }()

        let ymdFormatter: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = "yyyy年M月d日"
            return f
        }()

        let weekdayFormatter: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = "EEE"
            return f
        }()

        func invalidateDayCachesIfDayRolled(calendar: Calendar) {
            let now = Date()
            let comps = calendar.dateComponents([.year, .month, .day], from: now)
            let stamp = (comps.year ?? 0) * 10_000 + (comps.month ?? 0) * 100 + (comps.day ?? 0)
            if stamp != cachedDayStamp {
                cachedDayStamp = stamp
                dayLabelCache.removeAll(keepingCapacity: true)
            }
        }
    }

    private static let fractionalISOStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let plainISOStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: false)
    private static let store = CacheStore()

    static func parseISO(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        store.lock.lock()
        if let hit = store.dateCache[raw] {
            store.lock.unlock()
            return hit
        }
        store.lock.unlock()

        let parsed = (try? fractionalISOStyle.parse(raw)) ?? (try? plainISOStyle.parse(raw))
        if let parsed {
            store.lock.lock()
            if store.dateCache.count >= store.maxCacheEntries {
                store.dateCache.removeAll(keepingCapacity: true)
            }
            store.dateCache[raw] = parsed
            store.lock.unlock()
        }
        return parsed
    }

    static func chatListTime(_ iso: String?) -> String {
        guard let date = parseISO(iso) else { return "" }
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            store.lock.lock()
            defer { store.lock.unlock() }
            return store.hmFormatter.string(from: date)
        }
        if cal.isDateInYesterday(date) {
            return "昨天"
        }
        store.lock.lock()
        defer { store.lock.unlock() }
        if let weekAgo = cal.date(byAdding: .day, value: -6, to: Date()), date >= weekAgo {
            return store.weekdayFormatter.string(from: date)
        }
        if cal.isDate(date, equalTo: Date(), toGranularity: .year) {
            return store.mdFormatter.string(from: date)
        }
        return store.ymdFormatter.string(from: date)
    }

    static func messageTime(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "" }
        store.lock.lock()
        if let hit = store.timeCache[iso] {
            store.lock.unlock()
            return hit
        }
        store.lock.unlock()

        guard let date = parseISO(iso) else { return "" }
        store.lock.lock()
        let formatted = store.hmFormatter.string(from: date)
        if store.timeCache.count >= store.maxCacheEntries {
            store.timeCache.removeAll(keepingCapacity: true)
        }
        store.timeCache[iso] = formatted
        store.lock.unlock()
        return formatted
    }

    static func daySectionLabel(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "" }
        let cal = Calendar.current
        store.lock.lock()
        store.invalidateDayCachesIfDayRolled(calendar: cal)
        if let hit = store.dayLabelCache[iso] {
            store.lock.unlock()
            return hit
        }
        store.lock.unlock()

        guard let date = parseISO(iso) else { return "" }
        let label: String
        if cal.isDateInToday(date) {
            label = "今天"
        } else if cal.isDateInYesterday(date) {
            label = "昨天"
        } else if cal.isDate(date, equalTo: Date(), toGranularity: .year) {
            store.lock.lock()
            label = store.mdFormatter.string(from: date)
            store.lock.unlock()
        } else {
            store.lock.lock()
            label = store.ymdFormatter.string(from: date)
            store.lock.unlock()
        }
        store.lock.lock()
        if store.dayLabelCache.count >= store.maxCacheEntries {
            store.dayLabelCache.removeAll(keepingCapacity: true)
        }
        store.dayLabelCache[iso] = label
        store.lock.unlock()
        return label
    }

    static func dayKey(_ iso: String?) -> String {
        guard let iso, !iso.isEmpty else { return "" }
        store.lock.lock()
        if let hit = store.dayKeyCache[iso] {
            store.lock.unlock()
            return hit
        }
        store.lock.unlock()

        guard let date = parseISO(iso) else { return "" }
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let key = "\(comps.year ?? 0)-\(comps.month ?? 0)-\(comps.day ?? 0)"
        store.lock.lock()
        if store.dayKeyCache.count >= store.maxCacheEntries {
            store.dayKeyCache.removeAll(keepingCapacity: true)
        }
        store.dayKeyCache[iso] = key
        store.lock.unlock()
        return key
    }

    static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    static func formatDuration(ms: Int) -> String {
        let totalSeconds = max(0, (ms + 500) / 1000)
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }
}
