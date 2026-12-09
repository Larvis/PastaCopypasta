import AppKit
import SwiftUI
import ServiceManagement

final class Preferences: ObservableObject {
    @Published var accessibility = false
    @Published var recording = false
    @Published var shortcutMessage = ""
    @Published var loginEnabled = SMAppService.mainApp.status == .enabled
    @Published var loginMessage = ""
    @Published var language = AppLanguage.current {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: "language") }
    }
    @Published var quickPaste = UserDefaults.standard.object(forKey: "quickPaste") as? Bool ?? true {
        didSet { UserDefaults.standard.set(quickPaste, forKey: "quickPaste") }
    }
    @Published var quickPasteModifier = UserDefaults.standard.string(forKey: "quickPasteModifier")
        .flatMap(QuickPasteModifier.init) ?? .command {
        didSet { UserDefaults.standard.set(quickPasteModifier.rawValue, forKey: "quickPasteModifier") }
    }
    @Published var shortcut: Shortcut = {
        guard let data = UserDefaults.standard.data(forKey: "shortcut"),
              let value = try? PropertyListDecoder().decode(Shortcut.self, from: data) else { return .standard }
        return value
    }() {
        didSet {
            if let data = try? PropertyListEncoder().encode(shortcut) {
                UserDefaults.standard.set(data, forKey: "shortcut")
            }
        }
    }

    func setLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled { try service.register() } else { try service.unregister() }
            loginMessage = service.status == .requiresApproval
                ? T("Approve it in Login Items in macOS settings.", "Подтвердите запуск в «Объекты входа» в настройках macOS.") : ""
        } catch {
            loginMessage = error.localizedDescription
        }
        loginEnabled = service.status == .enabled
    }
}

struct SettingsView: View {
    @ObservedObject var history: ClipboardHistory
    @ObservedObject var preferences: Preferences
    @State private var confirmClear = false
    let record: () -> Void
    let resetShortcut: () -> Void
    let requestAccessibility: () -> Void
    let openPrivacy: (String) -> Void
    var languageChanged: () -> Void = {}

    var body: some View {
        Form {
            Section {
                Picker(T("Language", "Язык"), selection: $preferences.language) {
                    ForEach(AppLanguage.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .onChange(of: preferences.language) { _ in languageChanged() }
            }

            Section(T("Shortcut", "Сочетание клавиш")) {
                HStack {
                    Button(preferences.recording ? T("Press a shortcut…", "Нажмите сочетание…") : preferences.shortcut.label, action: record)
                        .help(T("Ctrl, Option or Cmd + a letter or digit. Esc cancels.", "Ctrl, Option или Cmd + буква или цифра. Esc отменяет запись."))
                    Button(T("Default", "По умолчанию"), action: resetShortcut)
                }
                if !preferences.shortcutMessage.isEmpty {
                    Text(preferences.shortcutMessage).foregroundStyle(.secondary)
                }
                Toggle(T("Paste an item by its number", "Вставка записи по номеру"), isOn: $preferences.quickPaste)
                if preferences.quickPaste {
                    Picker(T("Keys", "Клавиши"), selection: $preferences.quickPasteModifier) {
                        ForEach(QuickPasteModifier.allCases, id: \.self) { Text("\($0.symbol)1 … \($0.symbol)9").tag($0) }
                    }
                }
                Text(T("In the open history: ⌥Enter — plain text, ⌘P — pin, ⌘⌫ — delete. Shortcuts work in any keyboard layout.", "В открытой истории: ⌥Enter — без форматирования, ⌘P — закрепить, ⌘⌫ — удалить. Клавиши работают в любой раскладке."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(T("History", "История")) {
                Toggle(T("Clipboard monitoring", "Мониторинг буфера"), isOn: $history.monitoring)
                Picker(T("Maximum items", "Максимум записей"), selection: $history.limit) {
                    ForEach([25, 50, 100, 250, 500], id: \.self) { Text("\($0)").tag($0) }
                }
                Picker(T("Keep items", "Хранить записи"), selection: $history.retentionDays) {
                    ForEach(ClipboardHistory.retentionChoices, id: \.self) { days in
                        Text(Self.retentionLabel(days)).tag(days)
                    }
                }
                Text(T("Pinned items are never removed by age or by the limit.", "Закреплённые записи не удаляются ни по сроку, ни по лимиту."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button(T("Clear history…", "Очистить историю…"), role: .destructive) { confirmClear = true }
            }

            Section(T("Don’t record from apps", "Не записывать из приложений")) {
                Text(T("Content an app marks as concealed (passwords) is never recorded. Nothing at all is recorded from the apps below.", "Содержимое, помеченное приложением как скрытое (пароли), не записывается никогда. Здесь — приложения, из которых не записывается ничего."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(history.excludedApps, id: \.self) { bundleID in
                    HStack {
                        AppLabel(bundleID: bundleID)
                        Spacer()
                        Button {
                            history.include(bundleID)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(T("Remove from excluded apps", "Убрать из исключений"))
                    }
                }
                HStack {
                    Button(T("Add App…", "Добавить приложение…"), action: chooseApp)
                    Button(T("Default List", "Стандартный список")) { history.resetExcludedApps() }
                }
            }

            Section(T("macOS Access", "Доступ macOS")) {
                LabeledContent(T("Accessibility", "Универсальный доступ"), value: preferences.accessibility ? T("Allowed", "Разрешён") : T("Needed for ↵", "Требуется для ↵"))
                HStack {
                    Button(T("Request Access", "Запросить доступ"), action: requestAccessibility)
                    Button(T("Open Settings", "Открыть настройки")) { openPrivacy("Privacy_Accessibility") }
                }
                LabeledContent(T("Clipboard", "Буфер обмена"), value: history.accessStatus)
                if #available(macOS 15.4, *) {
                    HStack {
                        Button(T("Check Access", "Проверить доступ")) { history.poll(force: true) }
                        Button(T("Open Settings", "Открыть настройки")) { openPrivacy("Privacy_Pasteboard") }
                    }
                }
            }

            Section(T("Startup", "Запуск")) {
                Toggle(T("Open at login", "При входе в систему"), isOn: Binding(
                    get: { preferences.loginEnabled },
                    set: { preferences.setLogin($0) }
                ))
                if !preferences.loginMessage.isEmpty {
                    Text(preferences.loginMessage).foregroundStyle(.secondary)
                }
            }

            Section {
                LabeledContent(T("Version", "Версия"), value: Self.version)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 440, minHeight: 600)
        .alert(T("Clear the clipboard history?", "Очистить историю буфера?"), isPresented: $confirmClear) {
            Button(T("Clear", "Очистить"), role: .destructive) { history.clear() }
            Button(T("Cancel", "Отмена"), role: .cancel) {}
        } message: {
            Text(T("Pinned items will stay.", "Закреплённые записи останутся."))
        }
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        return (info?["CFBundleVersion"] as? String).map { "\(short) (\($0))" } ?? short
    }

    static func retentionLabel(_ days: Int) -> String {
        switch days {
        case 0: return T("Forever", "Всегда")
        case 1: return T("1 day", "1 день")
        default: return T("\(days) days", "\(days) дней")
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = T("Exclude", "Исключить")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier { history.exclude(id) }
        }
    }
}

/// Значок и название приложения по bundle ID; если оно не установлено — сам ID.
private struct AppLabel: View {
    let bundleID: String

    var body: some View {
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        HStack(spacing: 8) {
            if let url {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .frame(width: 18, height: 18)
                Text(FileManager.default.displayName(atPath: url.path)
                    .replacingOccurrences(of: ".app", with: ""))
            } else {
                Image(systemName: "app.dashed").frame(width: 18, height: 18).foregroundStyle(.secondary)
                Text(ClipboardHistory.knownAppNames[bundleID] ?? bundleID)
                    .foregroundStyle(.secondary)
                    .help(T("\(bundleID) — not installed", "\(bundleID) — не установлено"))
            }
        }
    }
}
