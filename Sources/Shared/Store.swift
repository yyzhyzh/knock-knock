import Foundation

/// 单一持久层：UserDefaults + JSON。手机与手表各存一份，经 WatchConnectivity 收敛。
enum Store {
    private static let d = UserDefaults.standard
    private enum Key {
        static let questions = "questions"
        static let settings = "settings"
        static let plannedTimes = "plannedTimes"
    }

    /// 当前已排/已触发的计划时刻（仅手表端）。重排时其中 ≤now 的部分就是"已敲过的"，
    /// 作为 Scheduler 的 history，保证改设置当天也不突破间隔与配额。
    static var plannedTimes: [Date] {
        get { load(Key.plannedTimes) ?? [] }
        set { save(newValue, Key.plannedTimes) }
    }

    static var questions: [Question] {
        get { load(Key.questions) ?? Question.defaults }
        set { save(newValue, Key.questions) }
    }

    static var settings: Settings {
        get { load(Key.settings) ?? Settings() }
        set { save(newValue, Key.settings) }
    }

    /// 节奏自 2026-08-09 起内置死（PRODUCT.md v1 功能 2），界面上再没有任何调整入口。
    /// 旧版本可能存过自定义节奏，必须归位——否则老用户升级后继续按旧节奏被敲，
    /// 而界面显示的是内置值，显示与事实不符。
    ///
    /// **双端各自的 UserDefaults 是独立的**，所以两个 app 的启动路径都要调一次：
    /// 只开手表不开 iPhone 的用户，手表会拿旧值直接重排。幂等，写同值不改变 syncRevision。
    static func normalizeSettings() {
        settings = Settings()
    }

    /// 把库里的题目收进现在的规矩：**去掉换行 + 丢掉空草稿**。
    /// 同样是双端启动路径都要调一次（各存一份，理由同上）。
    ///
    /// 两笔历史欠账，光靠新代码的输入规则清不掉——它只管用户接下来的编辑，不看已经存进去的值：
    /// 1. 换行。2026-08-11 之前的编辑页是纵向 `TextField`，回车真的会存进题目里，
    ///    而手表那一屏是一句话，多出来的行没有去处。
    /// 2. 空题。在旧版里「添一问」会先落一个空行，用户添完不填就留在库里了
    ///    （删不掉那两条空题正是这一轮改动的起因）。空题不参与排程，但会同步、会占 50 条上限。
    ///
    /// 幂等：已经干净的库写回同样的值，`syncRevision` 不变。
    static func normalizeQuestions() {
        let cleaned = questions
            .map { Question(id: $0.id, text: $0.text.filter { !$0.isNewline }) }
            .filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        if cleaned != questions { questions = cleaned }
    }

    /// 系统语言变化时只替换一字未改的三条内置题；自定义题与改写过的默认题保持原文。
    /// 只在双端启动时调用，不在 `apply(payload:)` 中调用：同步数据以 iPhone 为准，
    /// 避免 iPhone / Watch 语言不同时两端文本与 syncRevision 永远对不上。
    static func localizeBundledDefaults() {
        let localized = questions.map(Question.localizingBundledDefault)
        if localized != questions { questions = localized }
    }

    /// 可用于展示与调度的题目集合：过滤空白草稿。所有消费端一律走这里，不要直接读 questions 再各自过滤。
    static var validQuestions: [Question] {
        questions.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// 题库与节奏的稳定指纹。双端相同即表示手表已经落下 iPhone 当前配置；
    /// 不用 Swift Hasher（跨进程随机化），也不依赖 JSON 字段顺序。
    static var syncRevision: String {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        func mix(bytes: some Sequence<UInt8>) {
            for byte in bytes {
                hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3
            }
            // 字段边界，避免相邻字段拼接后产生同一字节流
            hash = (hash ^ 0xFF) &* 0x0000_0100_0000_01B3
        }
        func mix(_ value: Int) {
            mix(bytes: withUnsafeBytes(of: Int64(value).littleEndian) { Array($0) })
        }

        for question in questions {
            mix(bytes: question.id.uuidString.lowercased().utf8)
            mix(bytes: question.text.utf8)
        }
        mix(settings.knocksPerDay)
        mix(settings.windowStart)
        mix(settings.windowEnd)
        settings.activeWeekdays.sorted().forEach(mix)
        return String(format: "%016llx", hash)
    }

    // MARK: - WatchConnectivity payload

    /// 仍然带上 settings，只是为了"新 iPhone + 旧手表 app"这种混装组合还能解出 payload
    /// （旧手表的 apply 把 settings 列为必需字段，缺了会整包丢弃，连题库都不更新）。
    /// 发出去的一定是归位后的内置值。
    static func syncPayload() -> [String: Any] {
        [
            "questions": (try? JSONEncoder().encode(questions)) ?? Data(),
            "settings": (try? JSONEncoder().encode(settings)) ?? Data(),
        ]
    }

    /// **节奏不跟随同步**：内置死之后，收到的 settings 一律忽略。
    ///
    /// 手表端 `activate()` 会立刻处理上一次存下的 applicationContext——那可能是旧版本
    /// iPhone 推来的、带着用户当年自定义节奏的包。照单全收会把启动时刚归位的值又冲掉，
    /// 于是"只开手表不开 iPhone"的升级用户继续按旧节奏被敲。
    @discardableResult
    static func apply(payload: [String: Any]) -> Bool {
        guard let qd = payload["questions"] as? Data,
              let qs = try? JSONDecoder().decode([Question].self, from: qd)
        else { return false }
        // 收进来的题库也要过一遍归位，不能只在启动时扫本地：
        // 只升级手表、iPhone 还是旧版时，`activate()` 会立刻把旧 iPhone 存下的
        // applicationContext 重放一遍，正好把启动时清掉的换行与空题又写回来。
        // 归位放在同步入口，两条路径就都收在一处了。
        questions = qs
        normalizeQuestions()
        return true
    }

    // MARK: - JSON helpers

    private static func load<T: Decodable>(_ key: String) -> T? {
        guard let data = d.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func save<T: Encodable>(_ value: T, _ key: String) {
        d.set(try? JSONEncoder().encode(value), forKey: key)
    }
}
