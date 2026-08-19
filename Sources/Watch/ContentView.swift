import SwiftUI
import Combine

/// 一屏 = 一个问题。黑底白字，无按钮无装饰；点一下换一题。
/// 数据同步或回前台时刷新：当前题还在就更新文本，被删了就换一题。
struct ContentView: View {
    @State private var question: Question?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let question {
                Text(question.text)
                    .font(.title3)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
            } else {
                // 声音规范：中性陈述，不指挥用户（"去 iPhone 上写"是第二人称催促，违红线）
                // 视觉规范：黑底白字，空态也不用灰色
                Text(L10n.text("watch.empty", fallback: "No questions."))
                    .font(.footnote)
                    .foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { next() }
        .onAppear { refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .knockDataChanged)) { _ in
            refresh()
        }
    }

    private func refresh() {
        let pool = Store.validQuestions
        if let current = question, let updated = pool.first(where: { $0.id == current.id }) {
            question = updated
        } else {
            question = pool.randomElement()
        }
    }

    private func next() {
        let pool = Store.validQuestions
        guard !pool.isEmpty else {
            question = nil
            return
        }
        question = pool.filter { $0.id != question?.id }.randomElement() ?? pool[0]
    }

}
