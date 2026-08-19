import SwiftUI
import UIKit

// MARK: - CRT

/// 2pt 透明 + 1pt 暗线平铺出的扫描线。生成一次，之后只是贴图。
private let scanlineTile: UIImage = {
    let size = CGSize(width: 1, height: 3)
    return UIGraphicsImageRenderer(size: size).image { context in
        UIColor(white: 0, alpha: 0.28).setFill()
        context.fill(CGRect(x: 0, y: 2, width: 1, height: 1))
    }
}()

/// 底 + 扫描线。扫描线盖在最上层但不吃点击。
private struct CRTBackground: View {
    var body: some View {
        Palette.crt.ignoresSafeArea()
    }
}

private struct Scanlines: View {
    var body: some View {
        Image(uiImage: scanlineTile)
            .resizable(resizingMode: .tile)
            .allowsHitTesting(false)
            .ignoresSafeArea()
    }
}

/// 1Hz 方块光标。用 TimelineView 而不是动画，省一个 @State。
private struct Caret: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            Rectangle()
                .fill(Palette.phosphor)
                .frame(width: 8, height: 15)
                .opacity(Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0 ? 1 : 0)
        }
    }
}

private struct TermGroup: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Typeface.mono(10.5))
            .tracking(1.5)
            .foregroundStyle(Palette.phosphorDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 16)
            .padding(.bottom, 2)
    }
}

// MARK: - 主界面

struct TerminalRoot: View {
    @ObservedObject var model: Model
    @ObservedObject var session: PhoneSession
    let onSwitchStyle: () -> Void

    // 焦点由共用的 UIKit QuestionEditor 自己驱动；这里仅保存当前题目 id。
    // 若继续用 @FocusState（但不挂 SwiftUI `.focused`），系统会把手动设置的值立即回落为 nil，
    // 导致点「new」只插入空行却不拉起键盘。
    @State private var focused: UUID?
    @State private var aboutShown = false

    var body: some View {
        ZStack {
            CRTBackground()
            VStack(spacing: 0) {
                header
                content
            }
            .foregroundStyle(Palette.phosphor)
            .shadow(color: Palette.phosphor.opacity(0.35), radius: 4)
            Scanlines()
        }
        .onChange(of: focused) { _, new in model.dropEmptyDrafts(except: new) }
        .dismissesQuestionKeyboardOnTap()
        .fullScreenCover(isPresented: $aboutShown) {
            TerminalAbout(session: session)
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(InterfaceCopy.Terminal.prompt)
                .font(Typeface.mono(12.5))
                .foregroundStyle(Palette.phosphor)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .layoutPriority(1)
            Spacer()
            terminalHeaderButton(InterfaceCopy.Terminal.aboutAction) {
                focused = nil
                aboutShown = true
            }
            StyleButton(style: .terminal, action: onSwitchStyle)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private func terminalHeaderButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Typeface.mono(11.5))
                .foregroundStyle(Palette.phosphor)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .overlay { Rectangle().stroke(Palette.phosphorDim, lineWidth: 1) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 只剩 QUESTIONS 一段。原来后面还有 SCHEDULE / MODEL / WATCH 三个 dump，
    /// 2026-08-10 撤了——它们是文字不是功能。终端本来就该是一条命令一段输出，不是仪表盘。
    private var content: some View {
        List {
            questionSection
            idleLine
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .environment(\.defaultMinListRowHeight, 0)
    }

    // MARK: QUESTIONS

    @ViewBuilder private var questionSection: some View {
        row {
            TermGroup(text: "\(InterfaceCopy.Terminal.groupQuestions) [\(model.questions.count)/\(Question.maxCount)]")
        }

        if model.questions.isEmpty {
            row {
                Text(InterfaceCopy.Terminal.empty)
                    .font(Typeface.mono(11.5))
                    .foregroundStyle(Palette.phosphorDim)
                    .padding(.vertical, 6)
            }
        }

        ForEach(model.questions) { question in
            row { line(question) }
                // 左滑保留（iOS 反射，会用的人一滑就到）；明写的 `rm` 在写这条题时出现在行尾
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(InterfaceCopy.Terminal.delete) { model.removeQuestion(id: question.id) }
                        .tint(Palette.phosphorFaint)
                }
        }

        if model.canAddQuestion {
            row {
                Button { focused = model.addQuestion() } label: {
                    Text(InterfaceCopy.Terminal.add)
                        .font(Typeface.mono(12))
                        .foregroundStyle(Palette.phosphorDim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 一条题就是一个输入位——终端里编辑一行文本从来不需要另开一个窗口。
    /// 写着的时候行尾长出一个 `rm`：要删的时刻正是你正看着这条题的时刻。
    private func line(_ question: Question) -> some View {
        let text = model.textBinding(for: question.id)
        let index = model.index(of: question.id)
        let editing = model.existing(focused) == question.id
        return HStack(alignment: .top, spacing: 10) {
            Text("[\(index)]")
                .foregroundStyle(editing ? Palette.phosphor : Palette.phosphorDim)

            QuestionEditor(
                text: text,
                isFocused: focusBinding(for: question.id),
                font: .monospacedSystemFont(ofSize: 12.5, weight: .regular),
                textColor: UIColor(Palette.phosphor),
                tintColor: UIColor(Palette.phosphor)
            )
            // 不设行数上限，长度已被 180 字节钉死；行数也不随聚焦变，否则整屏跟着跳。
            .frame(maxWidth: .infinity, alignment: .leading)

            if editing {
                Button { model.removeQuestion(id: question.id) } label: {
                    Text(InterfaceCopy.Terminal.delete)
                        .foregroundStyle(Palette.phosphor)
                        .padding(.leading, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Spacer(minLength: 0)
            }
        }
        .font(Typeface.mono(12.5))
        .padding(.vertical, 3)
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

    /// 输出结束后落一个待命提示符。终端不会在最后印一行标语，它只是等你下一条命令。
    private var idleLine: some View {
        row {
            HStack(spacing: 10) {
                Text(InterfaceCopy.Terminal.idlePrompt)
                    .font(Typeface.mono(12))
                    .foregroundStyle(Palette.phosphorDim)
                Caret()
                Spacer()
            }
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }
}

// MARK: - 关于

/// 关于页承载将来的正式产品介绍；内容可以变长，所以从一开始就是大窗 + 可滚动，
/// 不再复制 98 旧版 220pt 小窗的截断问题。两套皮只换壳，事实都来自 InterfaceCopy.About。
private struct TerminalAbout: View {
    @ObservedObject var session: PhoneSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            CRTBackground()
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text(InterfaceCopy.Terminal.aboutPrompt)
                        .font(Typeface.mono(12.5))
                    Spacer()
                    Button(InterfaceCopy.Terminal.aboutExit) { dismiss() }
                        .font(Typeface.mono(11.5))
                        .buttonStyle(.plain)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .overlay { Rectangle().stroke(Palette.phosphorDim, lineWidth: 1) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        TermGroup(text: "ABOUT")
                        Text(InterfaceCopy.About.name)
                            .font(Typeface.mono(18))
                        Text(InterfaceCopy.About.version)
                            .font(Typeface.mono(11.5))
                            .foregroundStyle(Palette.phosphorDim)
                            .padding(.top, 4)

                        TermGroup(text: "DESCRIPTION")
                        Text(InterfaceCopy.About.introduction)
                            .font(Typeface.mono(13))
                            .lineSpacing(6)
                            .fixedSize(horizontal: false, vertical: true)

                        TermGroup(text: "WATCH")
                        Text(watchStatusLine(session.watchDiagnostics))
                            .font(Typeface.mono(12))
                            .lineSpacing(5)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 32)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                }
            }
            .foregroundStyle(Palette.phosphor)
            .shadow(color: Palette.phosphor.opacity(0.35), radius: 4)
            Scanlines()
        }
    }
}
