import AppKit
import Combine
import ApplicationServices
import Carbon
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let history = ClipboardHistory()
    private let picker = PickerState()
    private let preferences = Preferences()
    private let hotKey = HotKey()
    private var statusItem: NSStatusItem?
    private var panel: HistoryPanel?
    private var settings: NSWindow?
    private var keyMonitor: Any?
    private var appObserver: NSObjectProtocol?
    private var permissionTimer: Timer?
    private var cleanupTimer: Timer?
    private var iconObservers: Set<AnyCancellable> = []
    private var lastExternalApp: NSRunningApplication?
    private var pasteTarget: NSRunningApplication?
    private var pasteJob: UUID?
    private var askedForAccessibility = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenu()
        remember(NSWorkspace.shared.frontmostApplication)
        appObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            self?.remember(notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
        }
        hotKey.action = { [weak self] in self?.toggleHistory() }
        registerInitialShortcut()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKey(event)
        }

        history.start()
        refreshPermissions()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.refreshPermissions() }
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
        let cleanup = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in self?.history.cleanup() }
        RunLoop.main.add(cleanup, forMode: .common)
        cleanupTimer = cleanup
        history.cleanup()

        let launchEvent = NSAppleEventManager.shared().currentAppleEvent
        let automaticLaunch = launchEvent?.paramDescriptor(forKeyword: keyAELaunchedAsLogInItem) != nil ||
            launchEvent?.paramDescriptor(forKeyword: keyAELaunchedAsServiceItem) != nil
        if !automaticLaunch,
           launchEvent?.eventID == kAEOpenApplication || lastExternalApp?.bundleIdentifier == "com.apple.finder" {
            DispatchQueue.main.async { [weak self] in self?.showHistory() }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        DispatchQueue.main.async { [weak self] in self?.showHistory() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let appObserver { NSWorkspace.shared.notificationCenter.removeObserver(appObserver) }
        history.flush()
    }

    private func setupMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        guard let button = item.button else { return }
        button.image = MenuIcon.make()
        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: .leftMouseUp)
        button.toolTip = T("PastaCopypasta — clipboard history", "PastaCopypasta — история буфера")
        button.setAccessibilityLabel("PastaCopypasta")
        button.wantsLayer = true

        // Мониторинг выключен — значок приглушён; новое копирование — один мягкий импульс.
        history.$paused
            .receive(on: RunLoop.main)
            .sink { [weak button] paused in button?.alphaValue = paused ? 0.4 : 1 }
            .store(in: &iconObservers)
        history.$captureCount
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.pulseIcon() }
            .store(in: &iconObservers)
    }

    private func pulseIcon() {
        guard let layer = statusItem?.button?.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let pulse = CAKeyframeAnimation(keyPath: "opacity")
        pulse.values = [1, 0.25, 1]
        pulse.keyTimes = [0, 0.4, 1]
        pulse.duration = 0.55
        pulse.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeIn)]
        layer.add(pulse, forKey: "pulse")
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        DispatchQueue.main.async { [weak self] in self?.toggleHistory() }
    }

    private func remember(_ app: NSRunningApplication?) {
        if let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastExternalApp = app
        }
    }

    private func toggleHistory() {
        if panel?.isVisible == true {
            dismissHistory(restoreFocus: true)
            return
        }
        showHistory()
    }

    private func showHistory() {
        if let panel, panel.isVisible {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        remember(NSWorkspace.shared.frontmostApplication)
        pasteTarget = lastExternalApp
        pasteJob = nil
        history.poll()
        history.cleanup()
        picker.quickPaste = preferences.quickPaste
        picker.quickPasteSymbol = preferences.quickPasteModifier.symbol
        settings?.orderOut(nil)
        picker.query = ""
        picker.filter = .all
        picker.highlightedID = history.selectedID ?? history.entries.first?.id
        let button = statusItem?.button
        let anchor = button.flatMap { view in
            view.window?.convertToScreen(view.convert(view.bounds, to: nil))
        }
        let panel = HistoryPanel(content: HistoryView(
            history: history, state: picker,
            choose: { [weak self] id, mode in self?.choose(id, mode: mode) },
            openSettings: { [weak self] in self?.openSettings() },
            quit: { [weak self] in self?.quit() }
        ), anchor: anchor)
        panel.delegate = self
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }

    private func dismissHistory(restoreFocus: Bool) {
        let panel = panel
        panel?.delegate = nil
        self.panel = nil
        panel?.orderOut(nil)
        if restoreFocus, NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier {
            pasteTarget?.activate(options: [])
        }
    }

    private func choose(_ id: UUID, mode: PasteMode) {
        guard let changeCount = history.select(id, plainText: mode == .pastePlain) else { return }
        // Панель закрывается сразу: и при копировании, и при вставке.
        dismissHistory(restoreFocus: true)
        guard mode != .copy, let target = pasteTarget, !target.isTerminated else { return }
        // Нажатие отправляется без предварительной проверки: ответ CGPreflightPostEventAccess
        // может устареть, пока приложение запущено. Без разрешения macOS просто проигнорирует нажатие,
        // а запись останется в буфере. Один раз за запуск показываем системный запрос доступа.
        if !AXIsProcessTrusted(), !askedForAccessibility {
            askedForAccessibility = true
            requestAccessibility()
        }
        let job = UUID()
        pasteJob = job
        sendPaste(to: target, changeCount: changeCount, job: job, attempts: 20)
    }

    private func sendPaste(to target: NSRunningApplication, changeCount: Int, job: UUID, attempts: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50)) { [weak self] in
            guard let self, self.pasteJob == job, !target.isTerminated,
                  NSPasteboard.general.changeCount == changeCount else { return }
            let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let ownPID = ProcessInfo.processInfo.processIdentifier
            guard frontmostPID == target.processIdentifier || frontmostPID == ownPID else {
                self.pasteJob = nil
                return
            }

            let key = CGKeyCode(kVK_ANSI_V)
            let pasteKeyHeld = CGEventSource.keyState(.hidSystemState, key: key)
            let incompatibleModifiers = CGEventSource.flagsState(.hidSystemState)
                .intersection([.maskControl, .maskAlternate, .maskShift])
            guard frontmostPID == target.processIdentifier, !pasteKeyHeld, incompatibleModifiers.isEmpty else {
                if attempts > 1 {
                    self.sendPaste(to: target, changeCount: changeCount, job: job, attempts: attempts - 1)
                } else {
                    self.pasteJob = nil
                }
                return
            }

            self.pasteJob = nil
            guard let source = CGEventSource(stateID: .privateState),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false),
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier
            else { return }
            down.flags = .maskCommand
            up.flags = .maskCommand
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }

    private var highlightedID: UUID? {
        guard let id = picker.highlightedID,
              picker.filtered(history.entries).contains(where: { $0.id == id }) else { return nil }
        return id
    }

    private func pasteHighlightedEntry(plain: Bool = false) {
        if let id = highlightedID { choose(id, mode: plain ? .pastePlain : .paste) }
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        if preferences.recording, settings?.isKeyWindow == true {
            if event.keyCode == kVK_Escape {
                cancelRecording()
            } else if let shortcut = Shortcut(event: event) {
                updateShortcut(shortcut)
            } else {
                preferences.shortcutMessage = T("Press Ctrl, Option or Cmd with a letter or digit. ⌘V is reserved.", "Нажмите Ctrl, Option или Cmd и букву или цифру. ⌘V зарезервировано.")
            }
            return nil
        }
        guard let panel, event.window === panel || panel.isKeyWindow else { return event }
        if Shortcut.isPaste(event) {
            if !event.isARepeat { pasteHighlightedEntry() }
            return nil
        }
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control])
        // Клавиши по физическому положению: работают в любой раскладке.
        if preferences.quickPaste, flags == preferences.quickPasteModifier.flags,
           let number = Shortcut.digit(for: event.keyCode) {
            let entries = picker.filtered(history.entries)
            if number <= entries.count, !event.isARepeat { choose(entries[number - 1].id, mode: .paste) }
            return nil
        }
        if flags == .command {
            if event.keyCode == kVK_ANSI_P {
                if let id = highlightedID { history.togglePin(id) }
                return nil
            }
            if event.keyCode == kVK_Delete, picker.query.isEmpty {
                if let id = highlightedID {
                    picker.move(1, entries: history.entries)
                    if picker.highlightedID == id { picker.move(-1, entries: history.entries) }
                    history.remove(id)
                }
                return nil
            }
            return event
        }
        if flags == .option, [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)) {
            if !event.isARepeat { pasteHighlightedEntry(plain: true) }
            return nil
        }
        guard flags.isEmpty else { return event }
        switch Int(event.keyCode) {
        case kVK_Escape:
            dismissHistory(restoreFocus: true)
        case kVK_UpArrow:
            picker.move(-1, entries: history.entries)
        case kVK_DownArrow:
            picker.move(1, entries: history.entries)
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if !event.isARepeat { pasteHighlightedEntry() }
        default:
            return event
        }
        return nil
    }

    @objc private func openSettings() {
        dismissHistory(restoreFocus: false)
        if settings == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 490, height: 680),
                                  styleMask: [.titled, .closable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = T("PastaCopypasta Settings", "Настройки PastaCopypasta")
            window.minSize = NSSize(width: 440, height: 540)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = makeSettingsView()
            window.center()
            settings = window
        }
        refreshPermissions()
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }

    private func makeSettingsView() -> NSView {
        var view = SettingsView(
            history: history, preferences: preferences,
            record: { [weak self] in self?.startRecording() },
            resetShortcut: { [weak self] in self?.updateShortcut(.standard) },
            requestAccessibility: { [weak self] in self?.requestAccessibility() },
            openPrivacy: { [weak self] pane in self?.openPrivacy(pane) }
        )
        view.languageChanged = { [weak self] in self?.applyLanguage() }
        return NSHostingView(rootView: view)
    }

    /// Перерисовывает окна на новом языке: панель истории создаётся заново при каждом открытии.
    private func applyLanguage() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let settings = self.settings else { return }
            settings.title = T("PastaCopypasta Settings", "Настройки PastaCopypasta")
            settings.contentView = self.makeSettingsView()
            self.statusItem?.button?.toolTip = T("PastaCopypasta — clipboard history", "PastaCopypasta — история буфера")
        }
    }

    private func openPrivacy(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        preferences.accessibility = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    private func refreshPermissions() {
        let trusted = CGPreflightPostEventAccess()
        if preferences.accessibility != trusted { preferences.accessibility = trusted }
    }

    private func registerInitialShortcut() {
        if !hotKey.register(preferences.shortcut) {
            preferences.shortcutMessage = T("Could not register \(preferences.shortcut.label). Choose another shortcut.", "Не удалось зарегистрировать \(preferences.shortcut.label). Выберите другое сочетание.")
        }
    }

    private func startRecording() {
        hotKey.unregister()
        preferences.recording = true
        preferences.shortcutMessage = ""
    }

    private func cancelRecording() {
        guard preferences.recording else { return }
        preferences.recording = false
        preferences.shortcutMessage = ""
        registerInitialShortcut()
    }

    private func updateShortcut(_ shortcut: Shortcut) {
        preferences.recording = false
        if hotKey.register(shortcut) {
            preferences.shortcut = shortcut
            preferences.shortcutMessage = ""
        } else {
            preferences.shortcutMessage = T("\(shortcut.label) is not available.", "Сочетание \(shortcut.label) недоступно.")
            registerInitialShortcut()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if let panel, notification.object as? NSWindow === panel {
            DispatchQueue.main.async { [weak self, weak panel] in
                guard let self, let panel, self.panel === panel, panel.isVisible, !panel.isKeyWindow else { return }
                self.dismissHistory(restoreFocus: false)
            }
        }
        if notification.object as? NSWindow === settings { cancelRecording() }
    }

    func windowWillClose(_ notification: Notification) {
        if let panel, notification.object as? NSWindow === panel {
            dismissHistory(restoreFocus: true)
        }
    }

    private func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
