import Foundation
import Combine
import WatchConnectivity

/// iPhone 端只做一件事：把最新题库推给手表。
/// payload 仍携带归位后的固定节奏，只为兼容尚未升级的旧手表 app。
final class PhoneSession: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = PhoneSession()
    private static let diagnosticsKey = "watchDiagnostics"
    private static let diagnosticsFreshness: TimeInterval = 15 * 60
    @Published private(set) var watchDiagnostics: WatchDiagnostics?
    private var pending: DispatchWorkItem?
    private var diagnosticsExpiry: DispatchWorkItem?
    private var retried = false

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }


    /// 外部入口（编辑/激活/装表触发）：每次新同步重置重试预算。
    /// pending 只允许在主线程读写——push() 会从主线程（编辑）和 WCSession 回调队列（激活完成）进入，
    /// 统一切到主线程避免数据竞争。
    func push() {
        DispatchQueue.main.async { [self] in
            retried = false
            schedule()
        }
    }

    /// 1 秒防抖 + 发送。重试路径直接走这里，不重置预算（否则失败会无限自我重试）。
    private func schedule() {
        pending?.cancel()
        let work = DispatchWorkItem { [self] in
            let session = WCSession.default
            guard session.activationState == .activated else { return }
            do {
                try session.updateApplicationContext(Store.syncPayload())
                retried = false
            } catch {
                // 重复内容会抛错（正常，忽略）；其余失败（如瞬时不可达）单次重试。
                // payload 体积已被 Question 编辑上限钉死，不会出现 payloadTooLarge；
                // 即便这次没送到，下次任何编辑/激活/装表都会自动重发（并重置预算）。
                if !retried {
                    retried = true
                    schedule()
                }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    func session(_ session: WCSession,
                 activationDidCompleteWith activationState: WCSessionActivationState,
                 error: Error?) {
        if activationState == .activated {
            receiveDiagnostics(session.receivedApplicationContext, session: session)
            push()
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        receiveDiagnostics(applicationContext, session: session)
    }

    /// 配对/手表 app 安装状态变化时重发：覆盖"先在 iPhone 配置、后装手表 app"的场景，
    /// 否则 updateApplicationContext 因 watchAppNotInstalled 静默失败，手表首启只有默认数据。
    func sessionWatchStateDidChange(_ session: WCSession) {
        clearDiagnostics()
        push()
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    private func receiveDiagnostics(_ context: [String: Any], session: WCSession) {
        guard let data = context[Self.diagnosticsKey] as? Data,
              let snapshot = try? JSONDecoder().decode(WatchDiagnostics.self, from: data),
              session.isPaired,
              session.isWatchAppInstalled,
              Date().timeIntervalSince(snapshot.updatedAt) < Self.diagnosticsFreshness else {
            clearDiagnostics()
            return
        }
        DispatchQueue.main.async {
            self.diagnosticsExpiry?.cancel()
            self.watchDiagnostics = snapshot
            let remaining = max(0, Self.diagnosticsFreshness - Date().timeIntervalSince(snapshot.updatedAt))
            let expiry = DispatchWorkItem { [weak self] in
                guard self?.watchDiagnostics?.updatedAt == snapshot.updatedAt else { return }
                self?.watchDiagnostics = nil
            }
            self.diagnosticsExpiry = expiry
            DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: expiry)
        }
    }

    private func clearDiagnostics() {
        DispatchQueue.main.async {
            self.diagnosticsExpiry?.cancel()
            self.diagnosticsExpiry = nil
            self.watchDiagnostics = nil
        }
    }
}
