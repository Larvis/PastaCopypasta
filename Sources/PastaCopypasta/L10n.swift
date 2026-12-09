import Foundation

/// Язык интерфейса: как в системе, английский или русский.
enum AppLanguage: String, CaseIterable {
    case system, english, russian

    static var current: AppLanguage {
        UserDefaults.standard.string(forKey: "language").flatMap(AppLanguage.init) ?? .system
    }

    static var isRussian: Bool {
        switch current {
        case .russian: return true
        case .english: return false
        case .system: return Locale.preferredLanguages.first?.hasPrefix("ru") == true
        }
    }

    var title: String {
        switch self {
        case .system: return T("System", "Системный")
        case .english: return "English"
        case .russian: return "Русский"
        }
    }
}

/// Строка интерфейса на текущем языке: T("English", "Русский").
func T(_ english: String, _ russian: String) -> String {
    AppLanguage.isRussian ? russian : english
}
