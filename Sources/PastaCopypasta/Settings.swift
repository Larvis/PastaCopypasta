import AppKit
import SwiftUI
import ServiceManagement

final class Preferences: ObservableObject {
    @Published var accessibility = false
    @Published var recording = false
    @Published var shortcutMessage = ""
    @Published var loginEnabled = SMAppService.mainApp.status == .enabled
    @Published var loginMessage = ""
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
            }

            Section("История") {
                Toggle("Приостановить запись", isOn: $history.paused)
                Picker("Максимум записей", selection: $history.limit) {
                    ForEach([25, 50, 100, 250, 500], id: \.self) { Text("\($0)").tag($0) }
                }
                Button("Очистить историю…", role: .destructive) { confirmClear = true }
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
        }
        .formStyle(.grouped)
        .frame(minWidth: 440, minHeight: 540)
        .alert("Очистить историю буфера?", isPresented: $confirmClear) {
            Button("Очистить", role: .destructive) { history.clear() }
            Button("Отмена", role: .cancel) {}
        }
    }
}
