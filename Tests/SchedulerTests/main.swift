import Foundation

// Scheduler 与 Settings 逻辑验证：数量、窗口、最小间隔（含跨日）、周几过滤、
// 窄窗口降次、DST、确定性（重排幂等）、窗口收敛
// 运行方式见 Scripts/verify.sh（编译 Sources/Shared/*.swift + 本文件为 macOS 可执行）

var failures = 0
func check(_ cond: Bool, _ label: String) {
    print((cond ? "PASS" : "FAIL") + "  " + label)
    if !cond { failures += 1 }
}

let cal = Calendar.current
let start = cal.date(from: DateComponents(year: 2026, month: 7, day: 17, hour: 0, minute: 0))!

func minutesOfDay(_ d: Date, _ c: Calendar) -> Int {
    let comps = c.dateComponents([.hour, .minute], from: d)
    return comps.hour! * 60 + comps.minute!
}

/// 全局时间序间隔检查（不只日内）
func globalGapsOK(_ plan: [Date]) -> Bool {
    zip(plan, plan.dropFirst()).allSatisfy {
        $1.timeIntervalSince($0) >= TimeInterval(Settings.minGapMinutes * 60)
    }
}

// 1) 全周 3 次/天
var s = Settings()
var plan = Scheduler.plan(from: start, settings: s, calendar: cal)
check(plan.count == Scheduler.horizonDays * 3, "全周 3 次/天：共 \(plan.count) 次（期望 \(Scheduler.horizonDays * 3)）")
check(plan.allSatisfy { (s.windowStart...s.windowEnd).contains(minutesOfDay($0, cal)) }, "全部落在 9:00–22:00 窗口内")
check(plan == plan.sorted(), "结果有序")
check(globalGapsOK(plan), "任意相邻两次（含跨日）间隔 ≥ \(Settings.minGapMinutes) 分钟")

// 2) 确定性：同参数两次生成完全一致 → 重排幂等，反复进前台不会多敲
let again = Scheduler.plan(from: start, settings: s, calendar: cal)
check(plan == again, "确定性：同一天同设置两次生成完全一致（重排幂等）")

// 3) 但不同日期之间的分布要有变化（不是每天同一时刻的闹钟）
let patterns = Set(Dictionary(grouping: plan) { cal.startOfDay(for: $0) }
    .values.map { $0.map { minutesOfDay($0, cal) }.sorted() })
check(patterns.count > 1, "不同日期的当日分布不同（共 \(patterns.count) 种模式）")

// 4) 设置变化 → 计划变化（种子包含设置）
var shifted = Settings()
shifted.windowStart = 9 * 60 + 1
let shiftedPlan = Scheduler.plan(from: start, settings: shifted, calendar: cal)
check(plan != shiftedPlan, "设置变化会产生新计划（种子含设置）")

// 5) 只在工作日（Calendar.weekday: 2–6）
s = Settings()
s.activeWeekdays = [2, 3, 4, 5, 6]
plan = Scheduler.plan(from: start, settings: s, calendar: cal)
check(plan.allSatisfy { s.activeWeekdays.contains(cal.component(.weekday, from: $0)) }, "周几过滤：所有敲击都在工作日")

// 6) 窄窗口降次：9:00–12:00 要 5 次，只放得下 3 个 90 分钟间隔 → 自动降为 3 次
s = Settings()
s.knocksPerDay = 5
s.windowEnd = 12 * 60
plan = Scheduler.plan(from: start, settings: s, calendar: cal)
check(plan.count == Scheduler.horizonDays * 3, "窄窗口自动降次：共 \(plan.count) 次（期望每天 3 次 × \(Scheduler.horizonDays)）")
check(globalGapsOK(plan), "窄窗口下最小间隔依然 ≥ 90 分钟（宪法硬约束优先于次数）")
check(plan.allSatisfy { (540...720).contains(minutesOfDay($0, cal)) }, "窄窗口结果仍在 9:00–12:00 内")

// 7) 近全天窗口 + 连续活跃日：跨日相邻间隔也必须 ≥ 90 分钟
s = Settings()
s.knocksPerDay = 5
s.windowStart = 0
s.windowEnd = 24 * 60 - 1
plan = Scheduler.plan(from: start, settings: s, calendar: cal)
check(globalGapsOK(plan), "近全天窗口：昨晚最后一次与今晨第一次间隔 ≥ 90 分钟（跨日过滤生效）")
check(!plan.isEmpty && plan.count <= Scheduler.horizonDays * 5, "近全天窗口：数量合理（共 \(plan.count)，≤ \(Scheduler.horizonDays * 5)）")

// 7b) 午夜滚动：近全天窗口下，午夜后重排必须仍与昨天最后一敲保持 ≥90 分钟，且公共视野内计划一致
let day1 = cal.date(from: DateComponents(year: 2026, month: 7, day: 20))!
let day2 = cal.date(byAdding: .day, value: 1, to: day1)!
let fullPlan = Scheduler.plan(from: day1, settings: s, calendar: cal)
let rolled = Scheduler.plan(from: day2, settings: s, calendar: cal)
if let yesterdayLast = fullPlan.filter({ $0 < day2 }).max(), let rolledFirst = rolled.first {
    check(rolledFirst.timeIntervalSince(yesterdayLast) >= TimeInterval(Settings.minGapMinutes * 60),
          "午夜滚动：重排后第一敲与昨天最后一敲仍 ≥ 90 分钟")
} else {
    check(false, "午夜滚动：计划意外为空")
}
let horizonEnd = cal.date(byAdding: .day, value: Scheduler.horizonDays, to: day1)!
check(rolled.filter { $0 < horizonEnd } == fullPlan.filter { $0 > day2 && $0 < horizonEnd },
      "午夜滚动幂等：公共视野内计划完全一致")

// 7c) 已触发历史：当天敲过一次后改设置，新计划必须与已敲时刻保持 ≥90 分钟，且当日总数不超新配额
let firedAt = cal.date(bySettingHour: 10, minute: 0, second: 0, of: day1)!
let midday = cal.date(bySettingHour: 10, minute: 30, second: 0, of: day1)!
var bumped = Settings()
bumped.knocksPerDay = 5
let planAfterEdit = Scheduler.plan(from: midday, history: [firedAt], settings: bumped, calendar: cal)
let todayRest = planAfterEdit.filter { cal.startOfDay(for: $0) == day1 }
check(todayRest.allSatisfy { $0.timeIntervalSince(firedAt) >= TimeInterval(Settings.minGapMinutes * 60) },
      "改设置后：今天剩余敲击与已触发的一敲仍 ≥ 90 分钟")
check(todayRest.count <= bumped.knocksPerDay - 1,
      "改设置后：今天剩余次数 ≤ 新配额 − 已敲次数（\(todayRest.count) ≤ \(bumped.knocksPerDay - 1)）")

// 7d) 跨午夜历史：昨晚 23:30 敲过，00:30 改设置重排，凌晨第一敲仍须 ≥90 分钟
var nightOwl = Settings()
nightOwl.knocksPerDay = 5
nightOwl.windowStart = 0
nightOwl.windowEnd = 24 * 60 - 1
let lateKnock = cal.date(bySettingHour: 23, minute: 30, second: 0, of: day1)!
let smallHours = cal.date(byAdding: .minute, value: 30, to: day2)!
let nightPlan = Scheduler.plan(from: smallHours, history: [lateKnock], settings: nightOwl, calendar: cal)
if let first = nightPlan.first {
    check(first.timeIntervalSince(lateKnock) >= TimeInterval(Settings.minGapMinutes * 60),
          "跨午夜历史：凌晨改设置后第一敲与昨晚最后一敲仍 ≥ 90 分钟")
} else {
    check(false, "跨午夜历史：计划意外为空")
}

// 7e) 60 条上限只截整天：5 次/天 × 14 天 = 70 → 保留 12 个完整天（60 条），不留半天
let bigPlan = Scheduler.plan(from: day1, settings: nightOwl, calendar: cal)
let cappedPlan = Scheduler.capped(bigPlan, limit: 60, calendar: cal)
check(cappedPlan.count <= 60, "上限裁剪：数量 ≤ 60（实际 \(cappedPlan.count)）")
let fullByDay = Dictionary(grouping: bigPlan) { cal.startOfDay(for: $0) }
let cappedByDay = Dictionary(grouping: cappedPlan) { cal.startOfDay(for: $0) }
check(cappedByDay.allSatisfy { day, times in fullByDay[day]?.count == times.count },
      "上限裁剪：保留的每一天都是完整天（不出现只排半天的尾巴）")

// 8) from 之后过滤：从今天中午开始，今天上午的敲击应被剔除
let noon = cal.date(from: DateComponents(year: 2026, month: 7, day: 17, hour: 12, minute: 0))!
plan = Scheduler.plan(from: noon, settings: Settings(), calendar: cal)
check(plan.allSatisfy { $0 > noon }, "只保留 from 之后的时刻")

// 9) 幂等的实际意义：中午重排后，未来时刻和零点生成的完全一致（只是少了已过去的）
let fullDay = Scheduler.plan(from: start, settings: Settings(), calendar: cal)
check(plan == fullDay.filter { $0 > noon }, "中午重排 = 零点计划过滤掉已过去的时刻（今天不会多敲）")

// 10) DST：纽约 2026-03-08 春季跳时，敲击必须按墙上时钟落在窗口内
var ny = Calendar(identifier: .gregorian)
ny.timeZone = TimeZone(identifier: "America/New_York")!
let nyStart = ny.date(from: DateComponents(year: 2026, month: 3, day: 7))!
plan = Scheduler.plan(from: nyStart, settings: Settings(), calendar: ny)
check(plan.count == Scheduler.horizonDays * 3, "DST：跨夏令时两周数量正确（共 \(plan.count)）")
check(plan.allSatisfy { (540...1320).contains(minutesOfDay($0, ny)) }, "DST：跳时日敲击仍落在墙上时钟 9:00–22:00")
check(globalGapsOK(plan), "DST：绝对时间间隔依然 ≥ 90 分钟")

// 11) DST 极端：窗口覆盖被跳过的凌晨时段，顺延压缩的间隔必须被过滤
s = Settings()
s.knocksPerDay = 5
s.windowStart = 0
s.windowEnd = 6 * 60
plan = Scheduler.plan(from: nyStart, settings: s, calendar: ny)
check(globalGapsOK(plan), "DST 凌晨窗口：顺延后仍不违反 90 分钟间隔（宁可少敲）")

// 12) 窗口收敛：用户把"到"改到"从"之前
var cs = Settings()
cs.windowEnd = 8 * 60
cs.clampWindow(edited: .end)
check(cs.windowEnd - cs.windowStart >= Settings.minGapMinutes,
      "窗口收敛：end 改到 start 之前后自动回拉（start=\(cs.windowStart) end=\(cs.windowEnd)）")

// 13) 窗口收敛：start 逼近午夜
cs = Settings()
cs.windowStart = 23 * 60 + 50
cs.clampWindow(edited: .start)
check(cs.windowEnd - cs.windowStart >= Settings.minGapMinutes && cs.windowEnd <= 24 * 60 - 1,
      "窗口收敛：start 逼近午夜时整体回拉（start=\(cs.windowStart) end=\(cs.windowEnd)）")

// 14) 空计划不崩
cs = Settings()
cs.knocksPerDay = 0
check(Scheduler.plan(from: start, settings: cs, calendar: cal).isEmpty, "0 次/天 → 空计划，不崩")

// 15) 字节截断：emoji 一个字素 ~25 字节，按字符数挡不住，按字节必须挡住且不切开字素
let family = "👨‍👩‍👧‍👦"
let heavy = String(repeating: family, count: 200).clipped(toUTF8Bytes: Question.maxTextBytes)
check(heavy.utf8.count <= Question.maxTextBytes, "clipped 按 UTF-8 字节截断（\(heavy.utf8.count) ≤ \(Question.maxTextBytes)）")
check(heavy.allSatisfy { String($0) == family }, "clipped 不切开字素簇（截断处仍是完整 emoji）")
check("你好".clipped(toUTF8Bytes: 600) == "你好", "clipped 未超限时原样返回")

// 15b) 就地编辑的输入清洗：换行一律不进题目（手表那屏只有一行），字节上限照裁。
//      收键盘不在这里——iOS 的 QuestionEditor 在编辑事件发生前处理回车。曾经在值变化后处理，撤了：
//      有选区时敲回车，TextField 先拿 \n 替换掉选区才轮到我们，于是「回车」和
//      「粘进一段多行文本」在 old/new 这一层根本分不开（全选 abcabc 粘进 abc\n，
//      产生的字符串和选中后敲回车一模一样），猜错哪边都是静默丢字。
check(sanitizeQuestion(old: "今天累吗", new: "今天累吗") == nil,
      "输入清洗：没有换行也没超长 → 不干预")
check(sanitizeQuestion(old: "今天累吗", new: "今天累吗\n") == "今天累吗",
      "输入清洗：末尾换行去掉")
// 选中「累」再敲回车：TextField 已经拿 \n 把选区替换掉了，这里只负责别把换行留下
check(sanitizeQuestion(old: "今天累吗", new: "今天\n吗") == "今天吗",
      "输入清洗：换行落在中间也去掉")
check(sanitizeQuestion(old: "今天到底累不累", new: "甲\n乙") == "甲乙",
      "输入清洗：粘进多行文本 → 内容留下，只去换行")
let overflow = String(repeating: "字", count: 200)
check((sanitizeQuestion(old: "", new: overflow) ?? "").utf8.count <= Question.maxTextBytes,
      "输入清洗：超长无换行 → 裁到字节上限")
check((sanitizeQuestion(old: "", new: overflow + "\n" + overflow) ?? "").utf8.count <= Question.maxTextBytes,
      "输入清洗：又超长又带换行 → 两条规则都生效")

// 15c) 历史数据归位：2026-08-11 之前的编辑页会把换行存进题目，旧版「添一问」会留下空题。
//      新的输入规则只管用户接下来的编辑，看不到已经存进去的值，所以启动时得扫一遍。
Store.questions = [
    Question(text: "第一行\n第二行"),
    Question(text: "   "),
    Question(text: "好好的一句"),
]
Store.normalizeQuestions()
check(Store.questions.count == 2, "归位：空草稿被丢掉（剩 \(Store.questions.count) 条）")
check(Store.questions.allSatisfy { !$0.text.contains(where: \.isNewline) },
      "归位：换行被去掉")
check(Store.questions.first?.text == "第一行第二行", "归位：去换行不丢字")
let settled = Store.syncRevision
Store.normalizeQuestions()
check(Store.syncRevision == settled, "归位幂等：已经干净的库再扫一次，同步指纹不变")

// 15d) 语言变化只迁移一字未改的内置题。测试可执行文件不带 app 资源，
//      L10n 会走英文 fallback；正好验证旧中文内置题 → 英文，而用户改写保持原文。
let firstDefaultID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
let secondDefaultID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
Store.questions = [
    Question(id: firstDefaultID, text: "此刻我在做自己选的事，还是在自动驾驶？"),
    Question(id: secondDefaultID, text: "如果今天是版本三的第一天，我现在会做什么？（改过）"),
    Question(text: "我的问题"),
]
Store.localizeBundledDefaults()
check(Store.questions[0].text == "Am I doing what I chose right now, or am I on autopilot?",
      "本地化：一字未改的内置题跟随语言")
check(Store.questions[1].text.hasSuffix("（改过）") && Store.questions[2].text == "我的问题",
      "本地化：改写过的默认题与自定义题保持原文")

// 同步入口也要归位：只升级手表时，activate() 会把旧 iPhone 存下的 context 重放一遍，
// 正好把启动时清掉的换行与空题写回来
let dirty = try! JSONEncoder().encode([
    Question(text: "带\n换行的"),
    Question(text: ""),
])
check(Store.apply(payload: ["questions": dirty]), "同步入口：能解出题库")
check(Store.questions.count == 1 && Store.questions[0].text == "带换行的",
      "同步入口：收到的旧数据也过一遍归位（换行去掉、空题丢掉）")

// 16) 最坏情况同步 payload：50 题全按字节上限填满 emoji，编码后必须 < 60KB（WCSession 限制之下）
let worstBank = (0..<Question.maxCount).map { _ in
    Question(text: heavy)
}
let encodedSize = (try? JSONEncoder().encode(worstBank))?.count ?? .max
check(encodedSize < 60_000, "最坏情况题库编码 \(encodedSize) 字节 < 60KB")

// 17) 双端同步指纹必须稳定，且任一调度字段或题目变化都会变化
Store.questions = Question.defaults
Store.settings = Settings()
let revision = Store.syncRevision
check(revision == Store.syncRevision, "同步指纹：同一份配置结果稳定")
Store.settings.knocksPerDay = 4
check(revision != Store.syncRevision, "同步指纹：节奏变化后结果变化")
Store.settings = Settings()
Store.questions[0].text += " "
check(revision != Store.syncRevision, "同步指纹：题目变化后结果变化")

print(failures == 0 ? "\nALL PASS" : "\n\(failures) FAILURES")
exit(failures == 0 ? 0 : 1)
