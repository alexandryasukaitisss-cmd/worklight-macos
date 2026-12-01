import Foundation

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case ru
    case en

    static let defaultsKey = "appLanguage"

    var id: String { rawValue }

    static var current: AppLanguage {
        let raw = UserDefaults.standard.string(forKey: defaultsKey) ?? AppLanguage.system.rawValue
        return AppLanguage(rawValue: raw) ?? .system
    }

    var isRussian: Bool {
        switch self {
        case .ru: true
        case .en: false
        case .system: Locale.preferredLanguages.first?.hasPrefix("ru") == true
        }
    }

    var title: String {
        switch self {
        case .system: L("System", "Системный")
        case .ru: "Русский"
        case .en: "English"
        }
    }
}

func L(_ en: String, _ ru: String) -> String {
    AppLanguage.current.isRussian ? ru : en
}
