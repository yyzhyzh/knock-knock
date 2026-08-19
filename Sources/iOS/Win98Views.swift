import SwiftUI

// MARK: - 立体边

/// L 型描边：上+左 或 下+右。98 的所有立体感都由两层 L 叠出来。
private struct LEdge: Shape {
    let bottomRight: Bool

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: 0.5, dy: 0.5)
        var path = Path()
        if bottomRight {
            path.move(to: CGPoint(x: r.maxX, y: r.minY))
            path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        } else {
            path.move(to: CGPoint(x: r.minX, y: r.maxY))
            path.addLine(to: CGPoint(x: r.minX, y: r.minY))
            path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        }
        return path
    }
}

extension View {
    /// raised = 凸（按钮、窗体、状态格）；否则凹（输入框、列表框）
    func w98Bevel(raised: Bool) -> some View {
        let outerTopLeft = raised ? Color.white : Palette.w98Shadow
        let outerBottomRight = raised ? Color.black : Color.white
        let innerTopLeft = raised ? Palette.w98Light : Color.black
        let innerBottomRight = raised ? Palette.w98Shadow : Palette.w98Light
        return self
            .overlay {
                ZStack {
                    LEdge(bottomRight: false).stroke(innerTopLeft, lineWidth: 1).padding(1)
                    LEdge(bottomRight: true).stroke(innerBottomRight, lineWidth: 1).padding(1)
                    LEdge(bottomRight: false).stroke(outerTopLeft, lineWidth: 1)
                    LEdge(bottomRight: true).stroke(outerBottomRight, lineWidth: 1)
                }
                .allowsHitTesting(false)
            }
    }
}

// MARK: - 构件

/// 标题栏。窗口是最大化的，所以蓝渐变要一直顶到 iOS 状态栏后面。
///
/// 做法是让**背景**单独往上溢出（`bleedTop`），标题栏本身仍在安全区里正常布局——
/// 别用 GeometryReader 手算 safeAreaInsets 再拿 padding 顶：那条路上顶部能对、
/// 底部会拿到 0，按钮压到 home indicator，还会在屏幕最上沿甩出一个鬼影按钮。
struct W98TitleBar: View {
    let title: String
    var buttons: [String] = ["_", "□", "×"]
    /// × 关窗。给浮层用（关于框、风格面板）——98 的窗口右上角必须能关，
    /// 只靠下滑关 sheet 是 iOS 的手势，不是这套皮的语言。
    var onClose: (() -> Void)?
    var bleedTop = false

    var body: some View {
        HStack(spacing: 6) {
            appIcon
            Text(title)
                .font(Typeface.w98(12, bold: true))
                .foregroundStyle(.white)
            Spacer()
            HStack(spacing: 2) {
                ForEach(buttons, id: \.self) { label in
                    titleButton(label)
                }
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background {
            let gradient = LinearGradient(colors: [Palette.w98Title, Palette.w98TitleEnd],
                                          startPoint: .leading, endPoint: .trailing)
            if bleedTop {
                gradient.ignoresSafeArea(edges: .top)
            } else {
                gradient
            }
        }
    }

    private var appIcon: some View {
        Rectangle()
            .fill(.black)
            .frame(width: 15, height: 15)
            .overlay { Rectangle().stroke(.white, lineWidth: 1) }
            .overlay(alignment: .topLeading) {
                Rectangle().fill(.white).frame(width: 3, height: 9).offset(x: 6, y: 3)
            }
    }

    /// 「×」在有 onClose 时是真的关窗，其余是窗框本身，不接受点击
    @ViewBuilder private func titleButton(_ label: String) -> some View {
        let cap = Text(label)
            .font(Typeface.w98(9, bold: true))
            .foregroundStyle(.black)
            .frame(width: 17, height: 15)
            .background(Palette.w98Face)
            .w98Bevel(raised: true)

        if label == "×", let onClose {
            Button(action: onClose) { cap }.buttonStyle(.plain)
        } else {
            cap
        }
    }
}

/// GroupBox：凹陷细框 + 压在框线上的标题
struct W98Group<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.top, 12)
            .padding(.bottom, 11)
            .overlay {
                ZStack {
                    LEdge(bottomRight: false).stroke(Palette.w98Shadow, lineWidth: 1)
                    LEdge(bottomRight: true).stroke(.white, lineWidth: 1)
                }
            }
            .overlay(alignment: .topLeading) {
                Text(title)
                    .font(Typeface.w98(11))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 4)
                    .background(Palette.w98Face)
                    .offset(x: 8, y: -6)
            }
            .padding(.top, 6)
    }
}

struct W98Button: View {
    let title: String
    var isDefault = false
    var minWidth: CGFloat = 70
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Typeface.w98(11))
                .foregroundStyle(.black)
                .frame(minWidth: minWidth)
                .padding(.vertical, 5)
                .padding(.horizontal, 12)
                .background(Palette.w98Face)
                .w98Bevel(raised: true)
                .overlay {
                    if isDefault {
                        // 虚线焦点框必须让出点击：Rectangle().strokeBorder 的命中区是整个矩形，
                        // 盖在按钮上会把点吃掉——「确定」点不动就是这么来的
                        Rectangle()
                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [1, 1]))
                            .foregroundStyle(.black)
                            .padding(4)
                            .allowsHitTesting(false)
                    }
                }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 主界面

struct Win98Root: View {
    @ObservedObject var model: Model
    @ObservedObject var session: PhoneSession
    let onSwitchStyle: () -> Void

    /// 选中**不等于**正在编辑：键盘收了以后这一行仍然是选中的（98 的列表选中态本来就常驻），
    /// 「删除」按钮才有东西可删。若直接拿 focused 当选中，点「删除」的瞬间输入框失焦、
    /// 目标先变成 nil，按钮就永远删不掉东西。
    ///
    /// 读它一律走下面的 `selectedID`：这条题可能已经被 `dropEmptyDrafts` 回收掉了
    /// （选中一条、清空它、收键盘），那时 `selected` 还指着它，「删除」会亮着但点了没反应。
    @State private var selected: UUID?
    @State private var aboutShown = false
    // UIKit QuestionEditor 接管第一响应者；普通状态保存目标 id，避免无 `.focused`
    // 绑定的 @FocusState 在新增一问后立即回落，造成蓝行选中了却不能直接输入。
    @State private var focused: UUID?

    /// 窗口里只剩一个分组，所以它铺满：最大化的 98 窗口里，列表框本来就该长到窗底。
    /// 原来底下还有节奏 / 智能 / 手表三组和一条状态栏，2026-08-10 全撤——
    /// 那些控件永远是灰的，留着只会让人以为有东西可点。
    var body: some View {
        VStack(spacing: 0) {
            W98TitleBar(title: InterfaceCopy.Win98.windowTitle,
                        buttons: ["_", "□", "×"],
                        bleedTop: true)
            menuBar
            questionGroup
                .padding(.horizontal, 8)
                .padding(.top, 4)
                .padding(.bottom, 10)
        }
        .background(Palette.w98Face.ignoresSafeArea())
        .onChange(of: focused) { _, new in
            if let new { selected = new }
            model.dropEmptyDrafts(except: new)
        }
        .dismissesQuestionKeyboardOnTap()
        .fullScreenCover(isPresented: $aboutShown) {
            W98About(session: session)
        }
    }

    /// 文件 / 编辑曾把主屏已有的新增、删除又复制一遍，既增加入口又没有独立价值。
    /// 菜单栏只留真正通往说明页的「帮助」。
    private var menuBar: some View {
        HStack(spacing: 14) {
            Menu(L10n.text("win98.help", fallback: "Help")) {
                Button(L10n.text("win98.about.menu", fallback: "About Knock-Knock…")) {
                    aboutShown = true
                }
            }
            Spacer()
            // 换皮按钮收在菜单栏右端——98 的工具栏本来就贴在菜单栏下面/旁边，
            // 它不该跟「新增 / 删除」挤在一起：那两个是对选中那条题动手的
            StyleButton(style: .win98, action: onSwitchStyle)
        }
        .font(Typeface.w98(11))
        .foregroundStyle(.black)
        .menuStyle(.button)
        .buttonStyle(.plain)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .overlay(alignment: .bottom) {
            VStack(spacing: 0) {
                Rectangle().fill(Palette.w98Shadow).frame(height: 1)
                Rectangle().fill(.white).frame(height: 1)
            }
        }
    }

    // MARK: 题目

    private var questionGroup: some View {
        W98Group(title: L10n.format("win98.questions", fallback: "Questions (%d / %d)",
                                    model.questions.count, Question.maxCount)) {
            VStack(spacing: 0) {
                listBox
                HStack(spacing: 6) {
                    Spacer()
                    W98Button(title: L10n.text("win98.add", fallback: "Add"), minWidth: 56) { add() }
                        .opacity(model.canAddQuestion ? 1 : 0.5)
                        .disabled(!model.canAddQuestion)
                    W98Button(title: L10n.text("win98.delete", fallback: "Delete"), minWidth: 56) {
                        removeSelected()
                    }
                        .opacity(selectedID == nil ? 0.5 : 1)
                        .disabled(selectedID == nil)
                }
                .padding(.top, 8)
            }
        }
    }

    /// 列表框的行就地可改。真的 98 里改一个列表项的名字也是在原地弹出一个白底编辑框
    /// （资源管理器的重命名），不是另开一个属性窗——2026-08-11 撤掉属性窗之后，
    /// 这一版反而比原来更 98。
    private var listBox: some View {
        ScrollView {
            VStack(spacing: 0) {
                if model.questions.isEmpty {
                    Text(InterfaceCopy.Win98.empty)
                        .font(Typeface.w98(10.5))
                        .foregroundStyle(Palette.w98Shadow)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 3)
                }
                ForEach(model.questions) { question in
                    item(question)
                }
            }
            .padding(2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.white)
        .w98Bevel(raised: false)
        .scrollDismissesKeyboard(.interactively)
    }

    /// 三态：常态白底黑字 · 选中蓝底白字 · 正在改名白底黑字加一圈黑框。
    /// 改名态回到白底不是偷懒——蓝底上再放一个光标和选区，98 自己也是这么让位的。
    private func item(_ question: Question) -> some View {
        let text = model.textBinding(for: question.id)
        let editing = model.existing(focused) == question.id
        let isSelected = selectedID == question.id
        return QuestionEditor(
            text: text,
            isFocused: focusBinding(for: question.id),
            font: Typeface.w98UIFont(11),
            textColor: editing || !isSelected ? .black : .white,
            tintColor: UIColor(Palette.w98Title),
            maximumNumberOfLines: editing ? 0 : 1
        )
            // 98 的列表框本来就一行一条、长了就截断；改名时才摊开（不设上限，长度已被字节数钉死）
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.vertical, 3)
            .background(editing ? .white : (isSelected ? Palette.w98Title : .clear))
            .overlay {
                if editing {
                    Rectangle().stroke(.black, lineWidth: 1)
                }
            }
    }

    private func focusBinding(for id: UUID) -> Binding<Bool> {
        Binding {
            focused == id
        } set: { wantsFocus in
            if wantsFocus {
                focused = id
            } else if focused == id {
                focused = nil
            }
        }
    }

    private func add() {
        guard let id = model.addQuestion() else { return }
        selected = id
        focused = id
    }

    /// 删完必须清选中，否则「删除」还亮着，指向一条已经不存在的题
    private func removeSelected() {
        guard let selectedID else { return }
        model.removeQuestion(id: selectedID)
        selected = nil
    }

    private var selectedID: UUID? { model.existing(selected) }
}

// MARK: - 关于

/// 旧版把关于框锁死在 220pt，当前三行勉强能放，加入产品介绍就直接截断。
/// 现在使用大窗口，正文滚动、关闭按钮固定；两套皮只换壳，事实都来自 InterfaceCopy.About。
private struct W98About: View {
    @ObservedObject var session: PhoneSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            W98TitleBar(title: InterfaceCopy.About.title,
                        buttons: ["×"],
                        onClose: { dismiss() },
                        bleedTop: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(InterfaceCopy.About.name).font(Typeface.w98(15, bold: true))
                        Text(InterfaceCopy.About.version).font(Typeface.w98(11))
                    }
                    divider
                    VStack(alignment: .leading, spacing: 6) {
                        Text(InterfaceCopy.About.introductionTitle)
                            .font(Typeface.w98(11, bold: true))
                        Text(InterfaceCopy.About.introduction)
                            .font(Typeface.w98(11))
                            .lineSpacing(5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    divider
                    HStack(alignment: .top, spacing: 8) {
                        Text(InterfaceCopy.About.watch)
                            .foregroundStyle(Palette.w98Shadow)
                            .frame(width: 42, alignment: .leading)
                        Text(watchStatusLine(session.watchDiagnostics))
                    }
                    .font(Typeface.w98(10.5))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
            .foregroundStyle(.black)
            divider
            HStack {
                Spacer()
                W98Button(title: L10n.text("win98.ok", fallback: "OK"), isDefault: true) { dismiss() }
            }
            .padding(14)
        }
        .background(Palette.w98Face.ignoresSafeArea())
    }

    private var divider: some View {
        Rectangle().fill(Palette.w98Shadow).frame(height: 1)
            .overlay(alignment: .bottom) { Rectangle().fill(.white).frame(height: 1).offset(y: 1) }
    }
}
