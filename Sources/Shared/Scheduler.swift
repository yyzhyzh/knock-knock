import Foundation

/// 生成未来的敲击时刻：每个活跃日最多 N 次，落在时段窗口内，任意相邻两次间隔 ≥ minGap。
///
/// 计划是**确定性**的：同一天 + 同一份设置永远生成同一组时刻（按日种子）。
/// 这让 reschedule 成为幂等操作——反复进前台/收同步只会复现同一计划，
/// 已过去的时刻被过滤掉、未来的保持不变，绝不会"今天多敲几次"。
enum Scheduler {
    /// 预排天数。手表 app 每次进前台会滚动补充；14 天是"很久不打开也不断供"的余量。
    static let horizonDays = 14

    /// history：已实际触发的敲击时刻（手表端由 Notifier 持久化提供）。
    /// 用途有二：作为间隔链条的起点（改设置后新计划仍与已敲的一下保持 ≥gap），
    /// 以及扣减当天配额（已敲 2 次、新设置 5 次 → 今天最多再敲 3 次）。
    static func plan(from now: Date = .now,
                     history: [Date] = [],
                     settings: Settings = Store.settings,
                     calendar: Calendar = .current) -> [Date] {
        // 从昨天开始生成（offset -1）：午夜后重排时，跨日间隔过滤需要看见昨天的最后一敲，
        // 否则昨天因"距前一敲不足 90 分钟"被丢弃的凌晨候选会复活。
        // 回看一天在数学上足够：日内构造保证相邻候选 ≥gap，跨日边界最多丢第一个候选，
        // 丢弃决定只依赖前一天最后保留时刻；更深的历史即使有偏差也只会偏向"多丢一个"（宁少勿多）。
        var all: [Date] = []
        for offset in -1..<horizonDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            guard settings.activeWeekdays.contains(weekday) else { continue }
            all += dayTimes(day, settings, calendar)
        }

        // 全局时间序的最小间隔过滤：跨日相邻（近全天窗口时昨晚最后一次 vs 今晨第一次）、
        // DST 顺延压缩、以及已实际触发的敲击（history 作链条起点）一并兜住。
        // 间隔是宪法硬约束，宁可少敲一次也不violate。
        var kept: [Date] = []
        var last = history.max()
        for date in all.sorted() {
            if let l = last,
               date.timeIntervalSince(l) < TimeInterval(Settings.minGapMinutes * 60) { continue }
            kept.append(date)
            last = date
        }
        var future = kept.filter { $0 > now }

        // 当天配额扣减已触发次数：改设置也不能让实际总次数超过 N
        let today = calendar.startOfDay(for: now)
        let firedToday = history.filter { calendar.startOfDay(for: $0) == today }.count
        if firedToday > 0 {
            let allowed = max(0, settings.knocksPerDay - firedToday)
            let todaysFuture = future.filter { calendar.startOfDay(for: $0) == today }
            if todaysFuture.count > allowed {
                let keep = Set(todaysFuture.prefix(allowed))
                future = future.filter { calendar.startOfDay(for: $0) != today || keep.contains($0) }
            }
        }
        return future
    }

    /// pending 上限只截整天：宁可缓冲天数变少，也不让最后一天只排半天。
    /// 默认 3 次/天时 60 条 = 完整 14 天；5 次/天时 = 完整 12 天。
    static func capped(_ plan: [Date], limit: Int, calendar: Calendar = .current) -> [Date] {
        guard plan.count > limit else { return plan }
        var kept = Array(plan.prefix(limit))
        let cutDay = calendar.startOfDay(for: plan[limit])
        kept.removeAll { calendar.startOfDay(for: $0) == cutDay }
        return kept
    }

    /// 构造式采样：在 [0, window-(n-1)·gap] 里取 n 个均匀随机偏移排序后，第 i 个加 i·gap。
    /// 数学上等价于"窗口内均匀随机且保证最小间隔"，无需拒绝采样；
    /// 窗口塞不下 N 个间隔时自动降低当日次数，绝不压缩间隔（宪法硬约束优先于次数）。
    /// 时刻用日历的墙上时间（hour/minute）构造，跨 DST 也落在用户配置的窗口内。
    private static func dayTimes(_ day: Date, _ s: Settings, _ cal: Calendar) -> [Date] {
        let gap = Settings.minGapMinutes
        let window = s.windowEnd - s.windowStart
        guard window >= 0, s.knocksPerDay > 0 else { return [] }

        var rng = SeededGenerator(seed: daySeed(day, s, cal))
        let n = min(s.knocksPerDay, window / gap + 1)
        let slack = window - (n - 1) * gap
        let offsets = (0..<n).map { _ in Int.random(in: 0...slack, using: &rng) }.sorted()

        return offsets.enumerated().compactMap { index, offset in
            let minutes = s.windowStart + offset + index * gap
            return cal.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day)
        }
    }

    /// 稳定种子 = 日期 + 全部调度相关设置。
    /// 不能用 Hashable.hashValue——Swift 的 Hasher 每次启动随机化，跨进程不稳定。
    private static func daySeed(_ day: Date, _ s: Settings, _ cal: Calendar) -> UInt64 {
        let c = cal.dateComponents([.year, .month, .day], from: day)
        var h: UInt64 = 0x517C_C1B7_2722_0A95
        func mix(_ v: Int) { h = (h ^ UInt64(bitPattern: Int64(v))) &* 0x0000_0100_0000_01B3 }
        mix(c.year ?? 0); mix(c.month ?? 0); mix(c.day ?? 0)
        mix(s.knocksPerDay); mix(s.windowStart); mix(s.windowEnd)
        s.activeWeekdays.sorted().forEach(mix)
        return h
    }
}

/// SplitMix64：确定性随机数生成器（标准库的 RNG 不可播种）
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
