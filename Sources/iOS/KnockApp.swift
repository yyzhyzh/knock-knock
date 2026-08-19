import SwiftUI

@main
struct KnockApp: App {
    init() {
        // 必须在 activate() 之前：激活完成后的首次 push 才会把归位后的节奏送到手表
        Store.normalizeSettings()
        Store.normalizeQuestions()
        Store.localizeBundledDefaults()
        PhoneSession.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            // 明暗与 tint 跟当前皮走，由 RootView 施加——这里不再全局钉死
            RootView()
        }
    }
}

/// 编辑态的唯一数据源：变更即持久化并推送到手表
final class Model: ObservableObject {
    @Published var questions = Store.questions {
        didSet { persist() }
    }
    @Published var settings = Store.settings {
        didSet { persist() }
    }

    private func persist() {
        Store.questions = questions
        Store.settings = settings
        PhoneSession.shared.push()
    }
}
