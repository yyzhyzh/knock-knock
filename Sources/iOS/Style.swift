import SwiftUI
import UIKit

/// iPhone 端的外观皮。**只影响伴侣端的壳**：
/// 题目文本与手表敲击那一屏不受任何影响——PRODUCT.md 的视觉红线保护的是敲击那一刻，
/// iPhone 从不敲击，它是配置面板。
enum KnockStyle: String, CaseIterable, Identifiable {
    case terminal   // 终端
    case win98      // Windows 98

    var id: String { rawValue }

    static let storageKey = "knockStyle"
    static let fallback = KnockStyle.terminal

    var displayName: String {
        switch self {
        case .terminal: return L10n.text("style.terminal", fallback: "Terminal")
        case .win98: return L10n.text("style.windows98", fallback: "Windows 98")
        }
    }

    /// 场景明暗——决定**状态栏文字色**。
    /// 98 的窗口是最大化的，深蓝标题栏一直顶到状态栏后面，所以那里必须是白字。
    var colorScheme: ColorScheme {
        switch self {
        case .terminal, .win98: return .dark
        }
    }

    /// 内容明暗——决定键盘、滚轮、菜单这些系统控件怎么渲染。
    /// 98 的界面本体是浅色的，所以它跟场景明暗故意不一致。
    var contentScheme: ColorScheme {
        switch self {
        case .terminal: return .dark
        case .win98: return .light
        }
    }

    /// 系统 tint：只影响光标与选中高亮
    var tint: Color {
        switch self {
        case .terminal: return Palette.phosphor
        case .win98: return Palette.w98Title
        }
    }

    /// 壳的底色：面板、弹出层用它，保证浮层不漏出系统材质
    var chrome: Color {
        switch self {
        case .terminal: return Palette.crt
        case .win98: return Palette.w98Face
        }
    }

    /// 正文色
    var ink: Color {
        switch self {
        case .terminal: return Palette.phosphor
        case .win98: return .black
        }
    }

    /// 次要文字色
    var inkDim: Color {
        switch self {
        case .terminal: return Palette.phosphorDim
        case .win98: return Palette.w98Shadow
        }
    }

    func font(_ size: CGFloat) -> Font {
        switch self {
        case .terminal: return Typeface.mono(size)
        case .win98: return Typeface.w98(size - 1)
        }
    }
}

// MARK: - 配色

/// 两套皮的全部颜色。除此之外不允许出现别的色值。
enum Palette {
    // 终端
    static let crt = Color(red: 0.031, green: 0.047, blue: 0.031)     // #080C08
    static let phosphor = Color(red: 0.208, green: 1.0, blue: 0.42)   // #35FF6B
    static let phosphorDim = Color(red: 0.118, green: 0.561, blue: 0.235) // #1E8F3C
    static let phosphorFaint = Color(red: 0.094, green: 0.431, blue: 0.184) // #186E2F

    // Windows 98
    static let w98Face = Color(red: 0.753, green: 0.753, blue: 0.753)  // #C0C0C0
    static let w98Light = Color(red: 0.875, green: 0.875, blue: 0.875) // #DFDFDF
    static let w98Shadow = Color(red: 0.502, green: 0.502, blue: 0.502) // #808080
    static let w98Title = Color(red: 0.0, green: 0.0, blue: 0.510)     // #000082
    static let w98TitleEnd = Color(red: 0.063, green: 0.518, blue: 0.816) // #1084D0
}

// MARK: - 字体

/// 两套皮的字体入口。全部走 iOS 自带字体，零打包。
/// Verdana 与 Tahoma 同一设计师（Matthew Carter），是 98 界面字最接近的系统替身。
enum Typeface {
    private static func firstAvailable(_ names: [String]) -> String? {
        names.first { UIFont(name: $0, size: 12) != nil }
    }

    private static let w98Regular = firstAvailable(["Verdana"])
    private static let w98Bold = firstAvailable(["Verdana-Bold"])

    static func mono(_ size: CGFloat) -> Font {
        .system(size: size, weight: .regular, design: .monospaced)
    }

    static func w98(_ size: CGFloat, bold: Bool = false) -> Font {
        if let name = bold ? w98Bold : w98Regular {
            return .custom(name, size: size)
        }
        return .system(size: size, weight: bold ? .bold : .regular)
    }

    static func w98UIFont(_ size: CGFloat, bold: Bool = false) -> UIFont {
        if let name = bold ? w98Bold : w98Regular,
           let font = UIFont(name: name, size: size) {
            return font
        }
        return .systemFont(ofSize: size, weight: bold ? .bold : .regular)
    }
}

// MARK: - 界面文案

/// 产品内只保留功能、操作与 Knock-Knock 本身的介绍。关于页用标准的
/// “产品简介 + 开发者署名”句式留下一处 AI Slop 自嘲，不扩散到其他界面。
enum InterfaceCopy {
    /// **两套皮共用同一句话**（2026-08-11 用户定调）。
    /// 换皮是个功能键，不是壳的一部分——原来它藏成印章 / 光标 / 问号，
    /// 要长按才知道有这回事，那是把用户当谜语人。功能键就写清楚它是什么。
    /// 面板标题用同一句：按钮叫什么，点开的东西就叫什么。
    static var switchStyle: String {
        L10n.text("style.switch", fallback: "Switch Skin")
    }

    static var currentStyle: String {
        L10n.text("style.current", fallback: "● Current")
    }

    /// 两套皮肤的关于页共用同一份事实，只换外壳。
    enum About {
        static var title: String {
            L10n.text("about.title", fallback: "About Knock-Knock")
        }
        static var name: String {
            L10n.text("about.name", fallback: "Knock-Knock")
        }
        static var introductionTitle: String {
            L10n.text("about.introduction.title", fallback: "About")
        }
        static var introduction: String {
            L10n.text(
                "about.introduction",
                fallback: "Knock-Knock has only one function: to disrupt your attention at unpredictable moments throughout the day.\n\nDeveloped by frontier AI models."
            )
        }
        static var watch: String {
            L10n.text("about.watch", fallback: "Watch")
        }

        /// 版本号读 bundle，不写死——MARKETING_VERSION / CURRENT_PROJECT_VERSION 一升级，
        /// 写死的那行就变成用户看得见的假话。
        static var version: String {
            let info = Bundle.main.infoDictionary
            let short = info?["CFBundleShortVersionString"] as? String ?? "—"
            let build = info?["CFBundleVersion"] as? String ?? "—"
            return L10n.format("about.version", fallback: "Version %@ (Build %@)", short, build)
        }
    }

    enum Terminal {
        static let prompt = "knock-knock@wrist:~$ questions"
        static let idlePrompt = "knock-knock@wrist:~$"
        static let aboutPrompt = "knock-knock@wrist:~$ about"
        static let aboutAction = "about"
        static let aboutExit = "exit"

        static let groupQuestions = "QUESTIONS"

        static let empty = "// no questions"
        static let add = "[+] new"
        static let delete = "rm"
    }

    enum Win98 {
        static let windowTitle = "Knock-Knock"

        static var empty: String {
            L10n.text("win98.empty", fallback: "(The list is empty.)")
        }
    }
}

// MARK: - 换皮入口

/// 「切换皮肤」。两套皮同一句话、同一个形状——一个描边方框里写着它是什么，
/// 只有字体和颜色跟着当前皮走（98 用它自己的凸起按钮，那就是它的方框）。
///
/// 2026-08-11 用户定调，推翻原来的长按标记（终端的光标 / 98 的问号）：
/// 那是个功能键，不是壳的一部分。藏成"长按才知道"的入口，等于让用户猜谜；
/// 每套皮各用一个不同的暗号，只会让用户重复猜。
struct StyleButton: View {
    let style: KnockStyle
    let action: () -> Void

    var body: some View {
        switch style {
        case .terminal:
            outlined(font: Typeface.mono(11.5), tracking: 0,
                     ink: Palette.phosphor, border: Palette.phosphorDim)
        case .win98:
            W98Button(title: InterfaceCopy.switchStyle, minWidth: 0, action: action)
        }
    }

    private func outlined(font: Font, tracking: CGFloat, ink: Color, border: Color) -> some View {
        Button(action: action) {
            Text(InterfaceCopy.switchStyle)
                .font(font)
                .tracking(tracking)
                .foregroundStyle(ink)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .overlay { Rectangle().stroke(border, lineWidth: 1) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 风格面板

/// 从底部滑出的风格面板：面板的壳穿当前皮，两行各自穿自己的皮。
struct StylePicker: View {
    let current: KnockStyle
    let onPick: (KnockStyle) -> Void
    @Environment(\.dismiss) private var dismiss

    /// 面板高度：标题 + 两行 + 底部安全区
    static let height: CGFloat = 218

    var body: some View {
        VStack(spacing: 0) {
            header
            ForEach(KnockStyle.allCases) { style in
                row(style)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onPick(style)
                        dismiss()
                    }
            }
            Spacer(minLength: 0)
        }
        .background(chromeBackground)
    }

    /// 标题跟按钮同一句话——点了「切换皮肤」弹出来的东西就该叫「切换皮肤」
    @ViewBuilder private var header: some View {
        switch current {
        case .terminal:
            Text(InterfaceCopy.switchStyle)
                .font(Typeface.mono(11))
                .tracking(1.4)
                .foregroundStyle(Palette.phosphorDim)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 8)
        case .win98:
            W98TitleBar(title: InterfaceCopy.switchStyle, buttons: ["×"], onClose: { dismiss() })
                .padding(2)
        }
    }

    /// 每一行用它代表的那套皮的脸报名。只标出当前那一行，其余不挂任何记号——
    /// 原来挂的是各皮的长按标记（印 / _ / ?），入口改成明写按钮之后那些暗号没有意义了。
    private func row(_ style: KnockStyle) -> some View {
        HStack {
            Text(style.displayName)
                .font(rowFont(style))
            Spacer()
            if style == current {
                Text(InterfaceCopy.currentStyle)
                    .font(rowFont(style, small: true))
                    .foregroundStyle(markColor(style))
            }
        }
        .foregroundStyle(rowInk(style))
        .padding(.horizontal, 20)
        .padding(.vertical, 15)
        .background(rowBackground(style))
    }

    private func rowFont(_ style: KnockStyle, small: Bool = false) -> Font {
        style.font(small ? 11 : 15.5)
    }

    private func rowInk(_ style: KnockStyle) -> Color { style.ink }

    private func rowBackground(_ style: KnockStyle) -> Color { style.chrome }

    private func markColor(_ style: KnockStyle) -> Color {
        style.inkDim
    }

    private var chromeBackground: Color { current.chrome }
}
