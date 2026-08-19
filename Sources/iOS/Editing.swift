import SwiftUI
import UIKit

/// 两套皮共用的编辑动作。皮只换壳，数据与规则只有这一份。
///
/// 2026-08-09 起 iPhone 端**只编题**：次数、时段、周几全部内置死，不提供任何调整入口。
/// 时刻不由你定，正是这个产品的论点——给你调窗口就是让你把它驯化。
/// `Settings` 类型与 `clampWindow` 保留（手表端与 Scheduler 测试仍在用），
/// 它的默认值就是内置值。
///
/// 2026-08-10 再收一次：连"把内置值陈述出来"也不做了。节奏、说明面板、手表状态
/// 三块全部撤出主屏——它们是文字，不是功能，而一屏文字读第二遍就只剩噪音。
/// 两套皮的主屏现在只有一样东西：题目。
///
/// 2026-08-11 再收一次：**编辑页整个删了**，题目就地在列表里改。
/// 原来点一条题要推一屏新界面出来，那一屏除了同一句话什么都没有——
/// 一个字段不值得一个界面。两套皮现在都是一屏到底，键盘落在题目自己身上。
extension Model {
    var canAddQuestion: Bool { questions.count < Question.maxCount }

    /// 返回新题的 id 供调用方立刻聚焦：添一问就该直接进入输入状态，
    /// 不该先落一个空行让人再点一次（而空行就是这次改动之前用户删不掉的那两条）
    @discardableResult
    func addQuestion() -> UUID? {
        guard canAddQuestion else { return nil }
        let question = Question(text: "")
        questions.append(question)
        return question.id
    }

    func removeQuestion(id: UUID) {
        questions.removeAll { $0.id == id }
    }

    /// 把一个可能已经失效的 id 收敛回题库。**界面上任何"当前是哪一条"的判断都要过这里**，
    /// 别直接读 `@FocusState` 或 98 的 `selected`——它们都会指着一条已经不存在的题：
    /// 焦点在删掉正在写的那行时当帧不回落（手动置 nil 也不生效），
    /// 选中则会在空草稿被自动回收之后留在原地。跟着它们显示的东西
    /// （脚注、行尾的删、98 的「删除」按钮）于是赖着不走，还会点了没反应。
    /// 拿题库当裁判就没有时序问题。
    func existing(_ id: UUID?) -> UUID? {
        guard let id, questions.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    /// 按题目身份取文本绑定，不把 `ForEach($questions)` 的数组下标绑定交给 TextField。
    ///
    /// TextField 结束编辑晚于 SwiftUI 移除行：换皮、删当前题、空草稿失焦时，旧输入框仍会
    /// 最后读写一次绑定。数组投影绑定此时会用已经失效的下标，直接触发越界崩溃。
    /// UUID 绑定在题已不存在时读空串、忽略迟到写入，让旧输入框可以安全退场。
    func textBinding(for id: UUID) -> Binding<String> {
        Binding {
            self.questions.first(where: { $0.id == id })?.text ?? ""
        } set: { text in
            guard let index = self.questions.firstIndex(where: { $0.id == id }) else { return }
            var updated = self.questions
            updated[index].text = text
            self.questions = updated
        }
    }

    /// 清掉没写字的草稿，`keep` 是正在写的那条（它当然是空的，刚添出来）。
    /// 空题本来就不会被排程（`Store.validQuestions` 过滤掉了），留在列表里只是一行「……」，
    /// 除了让人想删它没有任何用处。
    ///
    /// 两处调用：焦点变化时（`keep` = 新焦点），以及**换皮时**（`keep` = nil）——
    /// 换皮会整棵替换视图树，正在写的那条空行来不及走失焦回调就没了，
    /// 那条空题会一直留在库里同步给手表，还占着 50 条上限。
    func dropEmptyDrafts(except keep: UUID? = nil) {
        questions.removeAll {
            $0.id != keep && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    func index(of id: UUID) -> Int {
        questions.firstIndex { $0.id == id } ?? 0
    }
}

// MARK: - 输入规则

/// 就地编辑题目的共用输入框。
///
/// SwiftUI 的多行 `TextField` 会先用换行替换选区，再把新字符串交给 `onChange`；
/// 到那一步已经无法判断这是回车还是粘贴。这里在 UIKit 的编辑事件发生前拦住**单独的回车**，
/// 让系统键盘右下角的原生「完成」直接收起，同时保留自动折行与多行粘贴。
struct QuestionEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let font: UIFont
    let textColor: UIColor
    let tintColor: UIColor
    var maximumNumberOfLines = 0

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.returnKeyType = .done
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        configure(view)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        configure(view)

        if view.markedTextRange == nil, view.text != text {
            let selection = view.selectedRange
            view.text = text
            view.selectedRange = NSRange(location: min(selection.location, text.utf16.count), length: 0)
        }

        if isFocused, !view.isFirstResponder {
            // 新增一问与 SwiftUI 插入行发生在同一轮更新；等视图进层级后再抢焦点。
            let coordinator = context.coordinator
            DispatchQueue.main.async { [weak view] in
                guard coordinator.parent.isFocused else { return }
                view?.becomeFirstResponder()
            }
        } else if !isFocused, view.isFirstResponder {
            view.resignFirstResponder()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize,
                     uiView: UITextView,
                     context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let fitted = uiView.sizeThatFits(
            CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        )
        return CGSize(width: width, height: max(ceil(font.lineHeight), ceil(fitted.height)))
    }

    private func configure(_ view: UITextView) {
        view.font = font
        view.textColor = textColor
        view.tintColor = tintColor
        view.textContainer.maximumNumberOfLines = maximumNumberOfLines
        view.textContainer.lineBreakMode = maximumNumberOfLines == 1 ? .byTruncatingTail : .byWordWrapping
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: QuestionEditor

        init(parent: QuestionEditor) {
            self.parent = parent
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            if !parent.isFocused { parent.isFocused = true }
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            if parent.isFocused { parent.isFocused = false }
        }

        func textView(_ textView: UITextView,
                      shouldChangeTextIn range: NSRange,
                      replacementText replacement: String) -> Bool {
            guard replacement == "\n" else { return true }
            // 在选区被换行覆盖之前结束编辑，所以按完成不会吞掉选中的文字。
            parent.isFocused = false
            textView.resignFirstResponder()
            return false
        }

        func textViewDidChange(_ textView: UITextView) {
            // 不碰中文输入法尚未上屏的拼音，组合结束后 delegate 会再进一次。
            guard textView.markedTextRange == nil else { return }
            let raw = textView.text ?? ""
            let cleaned = sanitizeQuestion(old: parent.text, new: raw) ?? raw

            if cleaned != raw {
                let rawSelection = textView.selectedRange
                let prefixLength = min(rawSelection.location, raw.utf16.count)
                let prefix = (raw as NSString).substring(to: prefixLength)
                let cleanedPrefix = sanitizeQuestion(old: "", new: prefix) ?? prefix
                textView.text = cleaned
                textView.selectedRange = NSRange(
                    location: min(cleanedPrefix.utf16.count, cleaned.utf16.count),
                    length: 0
                )
            }

            if parent.text != cleaned { parent.text = cleaned }
            textView.invalidateIntrinsicContentSize()
        }
    }
}

/// 点输入框以外的任何位置都只结束编辑，不吞掉原本那次点击。
/// 拖动列表仍由各列表自己的 `scrollDismissesKeyboard` 处理。
extension View {
    func dismissesQuestionKeyboardOnTap() -> some View {
        background(KeyboardDismissTapInstaller())
    }
}

private struct KeyboardDismissTapInstaller: UIViewRepresentable {
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WindowProbeView {
        let view = WindowProbeView()
        view.onWindowChange = { window in context.coordinator.install(on: window) }
        return view
    }

    func updateUIView(_ uiView: WindowProbeView, context: Context) {}

    static func dismantleUIView(_ uiView: WindowProbeView, coordinator: Coordinator) {
        coordinator.install(on: nil)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private weak var installedWindow: UIWindow?
        private var recognizer: UITapGestureRecognizer?

        func install(on window: UIWindow?) {
            guard installedWindow !== window else { return }
            if let recognizer { installedWindow?.removeGestureRecognizer(recognizer) }
            installedWindow = window
            guard let window else {
                recognizer = nil
                return
            }

            let recognizer = UITapGestureRecognizer(target: self, action: #selector(tapped))
            recognizer.cancelsTouchesInView = false
            recognizer.delegate = self
            window.addGestureRecognizer(recognizer)
            self.recognizer = recognizer
        }

        @objc private func tapped() {
            installedWindow?.endEditing(true)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldReceive touch: UITouch) -> Bool {
            // 点当前或另一条题时交给 UITextView 自己切焦点；其余位置才收键盘。
            var view = touch.view
            while let current = view {
                if current is UITextView { return false }
                view = current.superview
            }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }

    final class WindowProbeView: UIView {
        var onWindowChange: ((UIWindow?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindowChange?(window)
        }
    }
}

// MARK: - 手表状态

/// 手表回报的一句话状态。
///
/// 2026-08-10 起**不在任何主界面出现**——两套皮的主屏只剩题目。
/// 但它不是装饰：AGENTS.md 里"手表从未收到过任何 Knock-Knock 通知"还没结案，
/// 真机排查时它是唯一的读数，所以保留，并由两套皮的关于页共用。
func watchStatusLine(_ status: WatchDiagnostics?) -> String {
    guard let status else {
        return L10n.text(
            "watch.status.none",
            fallback: "No report yet. Open Knock-Knock on Apple Watch to update."
        )
    }
    switch status.authorization {
    case .denied:
        return L10n.text(
            "watch.status.denied",
            fallback: "Notifications are not allowed. The watch will not knock."
        )
    case .notDetermined:
        return L10n.text(
            "watch.status.not_determined",
            fallback: "Notifications have not been requested. Open Knock-Knock on Apple Watch to request access."
        )
    case .authorized, .provisional, .ephemeral:
        break
    case .unknown:
        return L10n.text("watch.status.unknown", fallback: "Notification status is unknown.")
    }
    guard status.configurationRevision == Store.syncRevision else {
        return L10n.text(
            "watch.status.not_synced",
            fallback: "Notifications are allowed. Configuration has not synced to the watch."
        )
    }
    if let error = status.scheduleError {
        return L10n.format(
            "watch.status.schedule_failed",
            fallback: "Notifications are allowed. Scheduling failed: %@",
            error
        )
    }
    guard status.pendingCount > 0 else {
        return status.questionCount == 0
            ? L10n.text(
                "watch.status.empty",
                fallback: "Notifications are allowed. The question list is empty, so nothing is scheduled."
            )
            : L10n.text(
                "watch.status.no_future",
                fallback: "Notifications are allowed. Nothing is currently scheduled."
            )
    }
    let next = status.nextKnock?.formatted(date: .abbreviated, time: .shortened)
        ?? L10n.text("watch.status.next_unknown", fallback: "Unknown")
    return L10n.format(
        "watch.status.scheduled",
        fallback: "%d scheduled · Next %@",
        status.pendingCount,
        next
    )
}
