import Foundation
import WatchConnectivity
import UserNotifications

/// 手表端接收 iPhone 同步来的题库，落库后按内置节奏立刻重排通知。
final class WatchSession: NSObject, WCSessionDelegate {
    static let shared = WatchSession()
    private static let diagnosticsKey = "watchDiagnostics"
    private let diagnosticsQueue = DispatchQueue(label: "com.zh.knock.diagnostics")
    private var diagnosticsGeneration = 0
    private var lastScheduleError: String?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession,
                 activationDidCompleteWith activationState: WCSessionActivationState,
                 error: Error?) {
        apply(session.receivedApplicationContext)
        reportDiagnostics()
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        apply(applicationContext)
    }

    private func apply(_ context: [String: Any]) {
        guard Store.apply(payload: context) else { return }
        Notifier.reschedule { result in
            self.reportDiagnostics(scheduleResult: result)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .knockDataChanged, object: nil)
        }
    }

    /// 查询手表系统通知中心的真实状态并回传 iPhone。applicationContext 双向各自独立，
    /// 这里不会覆盖 iPhone → 手表的题库 payload。
    func reportDiagnostics(scheduleResult: Notifier.ScheduleResult? = nil) {
        diagnosticsQueue.async {
            if let scheduleResult {
                // nil 也有意义：代表最近一轮排程成功，清除旧错误。
                self.lastScheduleError = scheduleResult.errorDescription
            }
            self.diagnosticsGeneration += 1
            let generation = self.diagnosticsGeneration
            let scheduleError = self.lastScheduleError
            let center = UNUserNotificationCenter.current()
            center.getNotificationSettings { settings in
                center.getPendingNotificationRequests { requests in
                    self.publishDiagnostics(settings: settings, requests: requests,
                                            scheduleError: scheduleError, generation: generation)
                }
            }
        }
    }

    private func publishDiagnostics(settings: UNNotificationSettings,
                                    requests: [UNNotificationRequest],
                                    scheduleError: String?,
                                    generation: Int) {
        diagnosticsQueue.async {
            // 较早查询晚完成时直接丢弃，不能覆盖更新一轮重排后的真实状态。
            guard generation == self.diagnosticsGeneration else { return }
            let knocks = requests.filter { $0.identifier.hasPrefix("knock-") }
            let next = knocks.compactMap {
                ($0.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
            }.min()
            let snapshot = WatchDiagnostics(
                authorization: Self.authorization(from: settings.authorizationStatus),
                pendingCount: knocks.count,
                nextKnock: next,
                configurationRevision: Store.syncRevision,
                questionCount: Store.validQuestions.count,
                scheduleError: scheduleError,
                updatedAt: .now
            )
            guard let data = try? JSONEncoder().encode(snapshot),
                  WCSession.default.activationState == .activated else { return }
            try? WCSession.default.updateApplicationContext([Self.diagnosticsKey: data])
        }
    }

    private static func authorization(from status: UNAuthorizationStatus) -> WatchDiagnostics.Authorization {
        switch status {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized: return .authorized
        case .provisional: return .provisional
        case .ephemeral: return .ephemeral
        @unknown default: return .unknown
        }
    }
}

extension Notification.Name {
    /// 同步落库后的界面刷新信号（仅手表端进程内）
    static let knockDataChanged = Notification.Name("com.zh.knock.dataChanged")
}
