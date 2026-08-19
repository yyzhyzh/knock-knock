import Foundation

/// 双端共用的本地化入口。
///
/// 界面跟随系统语言；用户自己写下的问题是内容数据，绝不在这里翻译。
/// `fallback` 使用英文，因为英文也是未提供其他语言时的默认回退。
enum L10n {
    static func text(_ key: String, fallback: String) -> String {
        Bundle.main.localizedString(forKey: key, value: fallback, table: nil)
    }

    static func format(_ key: String, fallback: String, _ arguments: CVarArg...) -> String {
        String(format: text(key, fallback: fallback), locale: Locale.current, arguments: arguments)
    }
}
