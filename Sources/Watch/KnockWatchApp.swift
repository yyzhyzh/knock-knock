import SwiftUI
import WatchKit
import UserNotifications

@main
struct KnockWatchApp: App {
    @WKApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .onChange(of: scenePhase) { _, phase in
            // 进前台就滚动补充未来 14 天的敲击
            if phase == .active {
                Notifier.reschedule { result in
                    WatchSession.shared.reportDiagnostics(scheduleResult: result)
                }
            }
        }

        // 敲击的自定义长看界面，按 category 匹配 Notifier 排的通知
        WKNotificationScene(controller: NotificationController.self, category: Notifier.category)
    }
}

final class AppDelegate: NSObject, WKApplicationDelegate, UNUserNotificationCenterDelegate {
    private var timeZoneObserver: NSObjectProtocol?

    func applicationDidFinishLaunching() {
        UNUserNotificationCenter.current().delegate = self
        // 必须在 bootstrap 之前：只开手表不开 iPhone 的升级用户，
        // 否则会拿旧版本存下的自定义节奏直接重排
        Store.normalizeSettings()
        Store.normalizeQuestions()
        Store.localizeBundledDefaults()
        WatchSession.shared.activate()
        Notifier.bootstrap { result in
            WatchSession.shared.reportDiagnostics(scheduleResult: result)
        }
        // 跨时区立即重排：新时区的活跃窗口即刻生效，触发器与 plannedTimes 账本保持对齐
        timeZoneObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemTimeZoneDidChange, object: nil, queue: nil
        ) { _ in
            Notifier.reschedule { result in
                WatchSession.shared.reportDiagnostics(scheduleResult: result)
            }
        }
    }

    /// 前台也照常提示
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    // 不实现 didReceive：通知上没有任何 action（回应功能已移除），
    // 点开/划掉都不需要记录——看见即完成。
}
