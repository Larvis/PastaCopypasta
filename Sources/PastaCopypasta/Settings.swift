import AppKit
import SwiftUI
import ServiceManagement

final class Preferences: ObservableObject {
    @Published var accessibility = false
    @Published var recording = false
    @Published var shortcutMessage = ""
    @Published var loginEnabled = SMAppService.mainApp.status == .enabled
    @Published var loginMessage = ""
    @Published var quickPaste = UserDefaults.standard.object(forKey: "quickPaste") as? Bool ?? true {
        didSet { UserDefaults.standard.set(quickPaste, forKey: "quickPaste") }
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
                ? "Подтвердите запуск в «Объекты входа» в настройках macOS." : ""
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

    var body: some View {
        Form {
            Section("Сочетание клавиш") {
                HStack {
                    Button(preferences.recording ? "Нажмите сочетание…" : preferences.shortcut.label, action: record)
                        .help("Ctrl, Option или Cmd + буква или цифра. Esc отменяет запись.")
                    Button("По умолчанию", action: resetShortcut)
                }
                if !preferences.shortcutMessage.isEmpty {
                    Text(preferences.shortcutMessage).foregroundStyle(.secondary)
                }
                Toggle("⌘1–⌘9 вставляют запись по номеру", isOn: $preferences.quickPaste)
                Text("В открытой истории: ⌥Enter — без форматирования, ⌘P — закрепить, ⌘⌫ — удалить. Клавиши работают в любой раскладке.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("История") {
                Toggle("Мониторинг буфера", isOn: $history.monitoring)
                Picker("Максимум записей", selection: $history.limit) {
                    ForEach([25, 50, 100, 250, 500], id: \.self) { Text("\($0)").tag($0) }
                }
                Picker("Хранить записи", selection: $history.retentionDays) {
                    ForEach(ClipboardHistory.retentionChoices, id: \.self) { days in
                        Text(Self.retentionLabel(days)).tag(days)
                    }
                }
                Text("Закреплённые записи не удаляются ни по сроку, ни по лимиту.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Очистить историю…", role: .destructive) { confirmClear = true }
            }

            Section("Не записывать из приложений") {
                Text("Содержимое, помеченное приложением как скрытое (пароли), не записывается никогда. Здесь — приложения, из которых не записывается ничего.")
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
                        .accessibilityLabel("Убрать из исключений")
                    }
                }
                HStack {
                    Button("Добавить приложение…", action: chooseApp)
                    Button("Стандартный список") { history.resetExcludedApps() }
                }
            }

            Section("Доступ macOS") {
                LabeledContent("Универсальный доступ", value: preferences.accessibility ? "Разрешён" : "Требуется для ↵")
                HStack {
                    Button("Запросить доступ", action: requestAccessibility)
                    Button("Открыть настройки") { openPrivacy("Privacy_Accessibility") }
                }
                LabeledContent("Буфер обмена", value: history.accessStatus)
                if #available(macOS 15.4, *) {
                    HStack {
                        Button("Проверить доступ") { history.poll(force: true) }
                        Button("Открыть настройки") { openPrivacy("Privacy_Pasteboard") }
                    }
                }
            }

            Section("Запуск") {
                Toggle("При входе в систему", isOn: Binding(
                    get: { preferences.loginEnabled },
                    set: { preferences.setLogin($0) }
                ))
                if !preferences.loginMessage.isEmpty {
                    Text(preferences.loginMessage).foregroundStyle(.secondary)
                }
            }

            Section {
                LabeledContent("Версия", value: Self.version)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 440, minHeight: 600)
        .alert("Очистить историю буфера?", isPresented: $confirmClear) {
            Button("Очистить", role: .destructive) { history.clear() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Закреплённые записи останутся.")
        }
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        return (info?["CFBundleVersion"] as? String).map { "\(short) (\($0))" } ?? short
    }

    static func retentionLabel(_ days: Int) -> String {
        switch days {
        case 0: return "Всегда"
        case 1: return "1 день"
        default: return "\(days) дней"
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.prompt = "Исключить"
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
                    .help("\(bundleID) — не установлено")
            }
        }
    }
}
