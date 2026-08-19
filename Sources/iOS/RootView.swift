import SwiftUI

/// 主屏只有题目；产品介绍与手表诊断收进两套皮各自的关于页。
///
/// **编辑一屏到底。** 2026-08-11 把编辑页整个删了：一条题就是一个输入位，
/// 点它就写；系统键盘的完成键、点空白或拖动列表都能结束编辑。原来那一屏推出来的界面，除了同一句话什么都没有——
/// 一个字段不值得一个界面。关于页是说明浮层，不参与编辑导航。
///
/// 所以这里只做三件事：装数据、按当前皮分发到对应实现、承载风格面板。
/// `phoneSession` 供两套关于页展示同一份手表诊断。
/// 具体长相在 TerminalViews / Win98Views，两套各写各的——
/// 它们的结构差异（命令行 / 98 列表框）不是同一套布局换颜色能表达的。
struct RootView: View {
    @StateObject private var model = Model()
    @ObservedObject private var phoneSession = PhoneSession.shared
    @AppStorage(KnockStyle.storageKey) private var styleRaw = KnockStyle.fallback.rawValue

    @State private var pickerShown = false

    private var style: KnockStyle { KnockStyle(rawValue: styleRaw) ?? .fallback }

    var body: some View {
        skin
            // 换皮 = 整棵视图树被替换，正在写的那条空行来不及走失焦回调就没了。
            // 在这里兜一次底，否则那条空题会一直留在库里同步给手表，还占 50 条上限。
            .onChange(of: styleRaw) { _, _ in model.dropEmptyDrafts() }
            // 旧版本默认是 `paper`。删除宣纸后第一次启动立即把旧偏好落到新的默认皮，
            // 而不是只在内存里临时 fallback、让无效值一直留在 UserDefaults。
            .onAppear {
                if KnockStyle(rawValue: styleRaw) == nil {
                    styleRaw = KnockStyle.fallback.rawValue
                }
            }
            // 场景明暗管状态栏字色，内容明暗管键盘/滚轮——98 皮两者故意不同
            .preferredColorScheme(style.colorScheme)
            .environment(\.colorScheme, style.contentScheme)
            .tint(style.tint)
            .sheet(isPresented: $pickerShown) {
                StylePicker(current: style) { picked in
                    styleRaw = picked.rawValue
                }
                .presentationDetents([.height(StylePicker.height)])
                .presentationBackground(style.chrome)
                .environment(\.colorScheme, style.contentScheme)
            }
    }

    @ViewBuilder private var skin: some View {
        switch style {
        case .terminal:
            TerminalRoot(model: model,
                         session: phoneSession,
                         onSwitchStyle: { pickerShown = true })
        case .win98:
            Win98Root(model: model,
                      session: phoneSession,
                      onSwitchStyle: { pickerShown = true })
        }
    }
}
