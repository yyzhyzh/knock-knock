import SwiftUI
import WatchKit
import UserNotifications

/// 敲击的长看界面。到达一瞬的声音与触感被 watchOS 焊死（所有 app 一致，连自定义
/// 通知声音都不支持），品牌体感只能做在抬腕之后——这里就是那个地方：
/// 纯黑屏上只有问题本身，界面亮起时补两记"叩、叩"触感。
final class NotificationController: WKUserNotificationHostingController<KnockNotificationView> {
    private var text = ""

    // 不覆写 sashColor / wantsSashBlur：两者在当前 watchOS 上无效（26.2 模拟器实证，
    // watchOS 9 起即有失效报告）。sash 与系统回应按钮的模糊取色记为平台例外，见已知边界。

    override var body: KnockNotificationView { KnockNotificationView(text: text) }

    override func didReceive(_ notification: UNNotification) {
        let content = notification.request.content
        // 按 userInfo 的题目身份反查当前题库——排程快照可能是几天前的，反查才新鲜；
        // 反查不中（题已删）退回排程时的正文快照。整屏只有这句话，没有任何 action。
        let question = (content.userInfo[Notifier.questionIDKey] as? String)
            .flatMap { id in Store.validQuestions.first { $0.id.uuidString == id } }
        text = question?.text ?? content.body
        notificationActions = []
    }
}

/// 与主屏同构：一屏一问，黑底白字。
struct KnockNotificationView: View {
    let text: String

    var body: some View {
        // 文字块高 ≈ 屏高 57%：卡片顶部另有系统内边距，此比例让问题落在可视区光学中心（模拟器 26.2 实测校准）。
        // 文字在可视区内居中；尾部垫块把系统"关闭"按钮（无 API 可去的强制退出件）
        // 推到折叠线下——抬腕第一眼整屏只有这句话；放下手腕即关闭，从不需要滚到它。
        VStack(spacing: 0) {
            Text(text)
                .font(.title3)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
                .frame(minHeight: WKInterfaceDevice.current().screenBounds.height * 0.57)
            Color.black
                .frame(height: WKInterfaceDevice.current().screenBounds.height * 0.35)
        }
        // 长看卡片默认是半透明模糊（表盘颜色会透进来），铺不透明黑守"纯黑"红线
        .background(Color.black.ignoresSafeArea())
        .onAppear(perform: knock)
    }

    /// 叩、叩——长看亮起时的两记短击，与到达时的系统震动错开，是 Knock-Knock 独有的节奏。
    /// play() 在通知场景可能被系统忽略（文档只保证前台生效），真机验证项见 RELEASE.md。
    private func knock() {
        WKInterfaceDevice.current().play(.start)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            WKInterfaceDevice.current().play(.start)
        }
    }
}
