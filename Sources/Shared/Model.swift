import Foundation

/// 一条问题就是全部：不带回应选项——通知整屏只有这句话，看见即完成
/// （回应功能已于 v1 移除；旧数据里的 options 键会被解码器静默忽略）。
struct Question: Codable, Identifiable, Equatable {
    var id = UUID()
    var text: String

    /// 编辑上限按 UTF-8 字节算（字符数挡不住 emoji：一个家庭 emoji 是 1 个字素 ~25 字节）。
    /// 题目 180 字节 ≈ 60 个汉字 ≈ 180 个 ASCII——对齐两条约束：
    /// ① 声音规范"一屏一息读完"，手表 Text 无滚动，60 汉字是一屏可完整显示的上限；
    /// ② 最坏情况 50 题 × (180 + JSON 开销 ~120) ≈ 15KB，远低于 WCSession
    ///    applicationContext 限制（~64KB），payloadTooLarge 从源头不可能发生。
    static let maxCount = 50
    static let maxTextBytes = 180
}

extension Question {
    private struct BundledDefault {
        let id: UUID
        let key: String
        let english: String
        let chinese: String

        var localizedText: String { L10n.text(key, fallback: english) }
    }

    private static let bundledDefaults: [BundledDefault] = [
        BundledDefault(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
            key: "default.question.1",
            english: "Am I doing what I chose right now, or am I on autopilot?",
            chinese: "此刻我在做自己选的事，还是在自动驾驶？"
        ),
        BundledDefault(
            id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
            key: "default.question.2",
            english: "If today were day one of version three, what would I do now?",
            chinese: "如果今天是版本三的第一天，我现在会做什么？"
        ),
        BundledDefault(
            id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
            key: "default.question.3",
            english: "When this is done, will I feel restored or more drained?",
            chinese: "这件事做完我会回血还是更累？"
        ),
    ]

    /// 默认三题跟随系统语言，但 UUID 固定：双端各自首启时身份一致，
    /// 同步与通知不断链。用户一旦编辑，题库作为内容数据原样保存，不自动翻译。
    static var defaults: [Question] {
        bundledDefaults.map { Question(id: $0.id, text: $0.localizedText) }
    }

    /// 只迁移一字未改的内置题。固定 UUID + 精确匹配任一官方译文缺一不可；
    /// 用户改过哪怕一个字，它就已经是用户内容，切换系统语言也不得碰。
    static func localizingBundledDefault(_ question: Question) -> Question {
        guard let bundled = bundledDefaults.first(where: { $0.id == question.id }),
              question.text == bundled.english || question.text == bundled.chinese
        else { return question }
        return Question(id: question.id, text: bundled.localizedText)
    }
}

struct Settings: Codable, Equatable {
    var knocksPerDay = 3
    /// 活跃时段，从零点起的分钟数
    var windowStart = 9 * 60
    var windowEnd = 22 * 60
    /// Calendar.weekday 语义：1 = 周日
    var activeWeekdays: Set<Int> = Set(1...7)

    static let minGapMinutes = 90

    enum WindowEdge { case start, end }

    /// 收敛窗口：保证 end ≥ start + minGap 且都在当天内（窗口不跨午夜）。
    /// edited 是用户刚改的一端，冲突时调整另一端，改到没余地再回拉本端。
    mutating func clampWindow(edited: WindowEdge) {
        let lo = 0, hi = 24 * 60 - 1, gap = Settings.minGapMinutes
        windowStart = min(max(windowStart, lo), hi)
        windowEnd = min(max(windowEnd, lo), hi)
        guard windowEnd < windowStart + gap else { return }
        switch edited {
        case .start:
            windowEnd = min(windowStart + gap, hi)
            if windowEnd - windowStart < gap { windowStart = windowEnd - gap }
        case .end:
            windowStart = max(windowEnd - gap, lo)
            if windowEnd - windowStart < gap { windowEnd = windowStart + gap }
        }
    }
}

/// 手表端真实运行状态的只读快照。由手表查询系统通知中心后回传给 iPhone，
/// 只用于把授权、同步和排程断点显性化，不参与产品数据与调度决策。
struct WatchDiagnostics: Codable, Equatable {
    enum Authorization: String, Codable {
        case notDetermined
        case denied
        case authorized
        case provisional
        case ephemeral
        case unknown
    }

    var authorization: Authorization
    var pendingCount: Int
    var nextKnock: Date?
    var configurationRevision: String
    var questionCount: Int
    var scheduleError: String?
    var updatedAt: Date
}

// MARK: - 题目输入

/// 题目输入的统一规则：换行不进题目（手表那一屏是一句话，没有第二行）+ 按 UTF-8 字节裁到上限。
/// 返回 nil 表示这次输入不用干预。
///
/// **收键盘不走这里**——iOS 的 `QuestionEditor` 在编辑事件发生前处理回车。
/// 曾经试过在这里拿回车当完成（换行一出现就还原旧值并收键盘），撤了：
/// 有选区时敲回车，`TextField` 是先拿 `\n` 把选区替换掉才轮到这里的，
/// 于是「敲回车」和「粘进一段多行文本」在 old/new 这一层**根本分不开**——
/// 全选 `abcabc` 粘进 `abc\n`，产生的字符串和选中后敲回车一模一样。
/// 猜错任何一边都是静默的数据丢失（吃掉选中的字，或丢掉粘贴的内容）。
/// 所以这里仍只做值清洗；回车由 UIKit delegate 在选区被替换之前拦截，
/// 多行粘贴则走到这里去掉换行。
func sanitizeQuestion(old: String, new: String) -> String? {
    var cleaned = new
    if cleaned.contains(where: \.isNewline) {
        cleaned = cleaned.filter { !$0.isNewline }
    }
    if cleaned.utf8.count > Question.maxTextBytes {
        cleaned = cleaned.clipped(toUTF8Bytes: Question.maxTextBytes)
    }
    return cleaned == new ? nil : cleaned
}

extension String {
    /// 按 UTF-8 字节数截断，永不切开字素簇（emoji、组合字符安全）
    func clipped(toUTF8Bytes limit: Int) -> String {
        guard utf8.count > limit else { return self }
        var result = ""
        var bytes = 0
        for character in self {
            bytes += String(character).utf8.count
            if bytes > limit { break }
            result.append(character)
        }
        return result
    }
}
