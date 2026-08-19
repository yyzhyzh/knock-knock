import Foundation
import UserNotifications

/// 本地通知：随机时刻 × 随机题。只在手表端调用（手表是调度的唯一源头，避免双端重复敲）。
enum Notifier {
    struct ScheduleResult {
        var errorDescription: String?
    }

    /// 所有敲击共用一个 category：自定义长看界面（WKNotificationScene）要求编译期固定的
    /// category 字符串——题目身份走 userInfo。通知不带任何 action，整屏只有问题本身。
    static let category = "knock"
    static let questionIDKey = "questionID"

    /// 系统 pending 上限 64，留余量
    private static let maxPending = 60

    /// 全量重排必须串行：scenePhase（主线程）、授权回调、WCSession delegate（非主队列）
    /// 三个入口可能并发进入；不串行会出现"两边都先清空再各排一批"的重复计划。
    private static let queue = DispatchQueue(label: "com.zh.knock.notifier")

    static func bootstrap(completion: ((ScheduleResult) -> Void)? = nil) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            guard granted else {
                completion?(ScheduleResult(errorDescription: error?.localizedDescription))
                return
            }
            reschedule(completion: completion)
        }
    }

    /// 全量重排。题库或节奏变化、进前台补充时调用；串行队列内执行，幂等。
    static func reschedule(completion: ((ScheduleResult) -> Void)? = nil) {
        queue.async {
            completion?(performReschedule())
        }
    }

    /// 幂等靠两层保证：
    /// 1. identifier 按计划时刻稳定生成（计划本身确定性）——同 id 的 add 是替换语义，
    ///    即使两轮操作在通知中心层面交错，也不可能留下两套请求；
    /// 2. diff 式更新（只删过期 id、覆盖写想要的 id）+ 信号量等待本轮完全落地，
    ///    下一轮才开始，避免"后到的全量删除清空前一轮"。
    private static func performReschedule() -> ScheduleResult {
        let center = UNUserNotificationCenter.current()
        let questions = Store.validQuestions
        guard !questions.isEmpty else {
            // 信号量等清理落地才返回：否则"空题库→立刻加回题"时，本轮晚到的删除
            // 会命中下一轮按确定性时刻重生成的相同 id，误删新计划。
            let cleared = DispatchSemaphore(value: 0)
            center.getPendingNotificationRequests { pending in
                let obsolete = pending.map(\.identifier)
                if !obsolete.isEmpty {
                    center.removePendingNotificationRequests(withIdentifiers: obsolete)
                }
                cleared.signal()
            }
            cleared.wait()
            // 撤销未来计划：plannedTimes 只留已到时的部分，
            // 否则被撤销的未来时刻过期后会被当成"已敲"，吃掉日后的配额
            Store.plannedTimes = Store.plannedTimes.filter { $0 <= Date() }
            return ScheduleResult(errorDescription: nil)
        }

        // 注册唯一的 category（顺带清掉早期遗留的每题 category）；action 恒为空——
        // 通知整屏只有问题，没有按钮。
        center.setNotificationCategories([
            UNNotificationCategory(identifier: category, actions: [], intentIdentifiers: []),
        ])

        // 已实际触发的敲击 = 旧计划中已到时的部分。
        // 历史窗口 = 今天整个自然日 ∪ 近 24 小时（取更早的边界）：
        // DST 回拨的 25 小时日也不漏当天早间的敲击（守当日配额），
        // 午夜后也保留昨晚尾部作为间隔链条起点（守 90 分钟间隔）。
        let now = Date()
        let horizon = min(Calendar.current.startOfDay(for: now), now.addingTimeInterval(-24 * 3600))
        let fired = Store.plannedTimes.filter { $0 <= now && $0 >= horizon }

        let capped = Scheduler.capped(Scheduler.plan(from: now, history: fired), limit: maxPending)
        var wanted: [String: UNNotificationRequest] = [:]
        var dateFor: [String: Date] = [:]
        for date in capped {
            // 按时刻种子选题：同一时刻永远配同一题，题库变化才会重配
            var rng = SeededGenerator(seed: UInt64(bitPattern: Int64(date.timeIntervalSince1970)))
            guard let question = questions.randomElement(using: &rng) else { break }

            // 组件带上排程时的时区，钉死绝对时刻：否则跨时区后触发器按新时区墙上时钟漂移，
            // 与 plannedTimes 里的绝对时刻错位，配额/间隔账本就乱了。
            // 时区变更由 NSSystemTimeZoneDidChange 监听触发立即重排（见 watch AppDelegate）。
            var comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            comps.timeZone = Calendar.current.timeZone
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let id = "knock-\(Int(date.timeIntervalSince1970))"
            wanted[id] = UNNotificationRequest(identifier: id, content: content(for: question), trigger: trigger)
            dateFor[id] = date
        }

        let done = DispatchSemaphore(value: 0)
        let adds = DispatchGroup()
        let lock = NSLock()
        var scheduled: [Date] = []
        var scheduleError: String?
        center.getPendingNotificationRequests { pending in
            let obsolete = pending.map(\.identifier).filter { wanted[$0] == nil }
            if !obsolete.isEmpty {
                center.removePendingNotificationRequests(withIdentifiers: obsolete)
            }
            for (id, request) in wanted {
                adds.enter()
                center.add(request) { error in
                    lock.lock()
                    if error == nil, let date = dateFor[id] {
                        scheduled.append(date)
                    } else if scheduleError == nil {
                        scheduleError = error?.localizedDescription
                    }
                    lock.unlock()
                    adds.leave()
                }
            }
            done.signal()
        }
        // 在专用串行队列上阻塞（不在主线程）：等本轮全部 add 真正落地后才放行下一轮，
        // 否则下一轮 getPending 看不见在途请求，会留下新旧两套计划
        done.wait()
        adds.wait()

        // 只把真正排进系统的记为计划：授权被拒时 add 全失败，plannedTimes 不积累
        // "幻影历史"——否则恢复授权后，那些从未响过的时刻会白白吃掉配额和间隔。
        Store.plannedTimes = (fired + scheduled).sorted()
        return ScheduleResult(errorDescription: scheduleError)
    }

    /// 敲击内容的唯一构造点。
    private static func content(for question: Question) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        // 短看第一眼与通知中心列表里唯一可控的一行字。拟声词是敲击声本身，
        // 不是 app 开口说话（声音规范：app 无人格），也让 Knock-Knock 在通知堆里一眼可辨。
        content.title = L10n.text("notification.title", fallback: "Knock, knock.")
        content.body = question.text
        content.categoryIdentifier = category
        content.userInfo = [questionIDKey: question.id.uuidString]
        // 到达的声音/触感是系统统一的（watchOS 不支持自定义通知声音），不必再折腾
        content.sound = .default
        return content
    }
}
