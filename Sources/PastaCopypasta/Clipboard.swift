import AppKit
import ImageIO

struct ClipboardSource: Codable {
    static let marker = "org.nspasteboard.source"
    private static let iconCache = NSCache<NSString, NSImage>()

    let bundleID: String
    let name: String
    let inferred: Bool
    var bundlePath: String?

    var icon: NSImage? {
        let key = bundleID as NSString
        if let image = Self.iconCache.object(forKey: key) { return image }
        let recordedBundle = bundlePath.flatMap { Bundle(path: $0) }
        let registeredURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        guard let url = registeredURL ?? (recordedBundle?.bundleIdentifier == bundleID ? recordedBundle?.bundleURL : nil)
        else { return nil }
        let bundle = Bundle(url: url)
        let iconName = (bundle?.object(forInfoDictionaryKey: "CFBundleIconFile") as? NSString)?.deletingPathExtension
        let iconURL = iconName.flatMap { bundle?.url(forResource: $0, withExtension: "icns") }
        let image = iconURL.flatMap(NSImage.init(contentsOf:)) ?? NSWorkspace.shared.icon(forFile: url.path)
        Self.iconCache.setObject(image, forKey: key)
        return image
    }

    static func identify(in items: [ClipboardEntry.Item], foreground: NSRunningApplication?) -> Self? {
        if let data = items.lazy.compactMap({ $0.formats[marker] }).first {
            guard let id = String(data: data, encoding: .utf8), !id.isEmpty else { return nil }
            let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first
            let url = app?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            let name = app?.localizedName ?? url?.deletingPathExtension().lastPathComponent ?? id
            return Self(bundleID: id, name: name, inferred: false, bundlePath: url?.path)
        }
        guard !items.contains(where: { $0.formats["com.apple.is-remote-clipboard"] != nil }),
              let foreground, foreground.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let id = foreground.bundleIdentifier, let name = foreground.localizedName else { return nil }
        return Self(bundleID: id, name: name, inferred: true, bundlePath: foreground.bundleURL?.path)
    }
}

struct ClipboardEntry: Codable, Identifiable {
    struct Item: Codable, Equatable {
        let formats: [String: Data]
    }

    let id: UUID
    let date: Date
    let items: [Item]
    var source: ClipboardSource?
    /// nil в старых сохранённых историях.
    var pinned: Bool?

    var isPinned: Bool { pinned == true }

    var plainText: String? {
        for type in [NSPasteboard.PasteboardType.string, .URL] {
            if let data = firstItem[type.rawValue], let string = String(data: data, encoding: .utf8) {
                return string
            }
        }
        return nil
    }

    var byteCount: Int {
        items.reduce(0) { sum, item in sum + item.formats.values.reduce(0) { $0 + $1.count } }
    }

    var displayedSource: ClipboardSource? {
        source ?? ClipboardSource.identify(in: items, foreground: nil)
    }

    private var firstItem: [String: Data] { items.first?.formats ?? [:] }

    private var imageData: Data? {
        firstItem[NSPasteboard.PasteboardType.png.rawValue] ??
            firstItem[NSPasteboard.PasteboardType.tiff.rawValue]
    }

    var thumbnail: NSImage? {
        guard let data = imageData,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 768
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    var fileNames: [String] {
        items.compactMap { item in
            guard let data = item.formats[NSPasteboard.PasteboardType.fileURL.rawValue],
                  let string = String(data: data, encoding: .utf8),
                  let url = URL(string: string) else { return nil }
            return url.lastPathComponent
        }
    }

    enum Kind {
        case files, link, image, richText, text, data

        var title: String {
            switch self {
            case .files: return T("Files", "Файлы")
            case .link: return T("Link", "Ссылка")
            case .image: return T("Image", "Изображение")
            case .richText: return T("Rich text", "Форматированный текст")
            case .text: return T("Text", "Текст")
            case .data: return T("App data", "Данные приложения")
            }
        }
    }

    var kind: Kind {
        if firstItem[NSPasteboard.PasteboardType.fileURL.rawValue] != nil { return .files }
        if firstItem[NSPasteboard.PasteboardType.URL.rawValue] != nil { return .link }
        if firstItem[NSPasteboard.PasteboardType.png.rawValue] != nil ||
            firstItem[NSPasteboard.PasteboardType.tiff.rawValue] != nil { return .image }
        if firstItem[NSPasteboard.PasteboardType.rtf.rawValue] != nil ||
            firstItem[NSPasteboard.PasteboardType.html.rawValue] != nil { return .richText }
        if firstItem[NSPasteboard.PasteboardType.string.rawValue] != nil { return .text }
        return .data
    }

    var title: String {
        let files = fileNames
        if !files.isEmpty { return files.joined(separator: ", ") }
        for type in [NSPasteboard.PasteboardType.string, .URL] {
            if let data = firstItem[type.rawValue],
               let string = String(data: data, encoding: .utf8),
               !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return string
            }
        }
        return kind.title
    }
}

final class ClipboardHistory: ObservableObject {
    private struct Snapshot: Codable {
        var entries: [ClipboardEntry]
        var selectedID: UUID?
    }

    @Published private(set) var entries: [ClipboardEntry] = []
    @Published private(set) var selectedID: UUID?
    @Published private(set) var storageError: String?
    @Published private(set) var captureNotice: String?
    @Published private(set) var accessStatus = ""
    /// Растёт только при записи нового копирования: по нему мигает значок в строке меню.
    @Published private(set) var captureCount = 0

    /// Менеджеры паролей и связка ключей: то, что скопировано в них, не записывается.
    static let defaultExcludedApps = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "com.lastpass.LastPass",
        "com.apple.keychainaccess",
        "com.apple.Passwords"
    ]
    static let retentionChoices = [0, 1, 7, 30, 90]
    /// Названия из стандартного списка — для приложений, которые не установлены.
    static var knownAppNames: [String: String] {[
        "com.1password.1password": "1Password",
        "com.agilebits.onepassword7": "1Password 7",
        "com.bitwarden.desktop": "Bitwarden",
        "org.keepassxc.keepassxc": "KeePassXC",
        "com.lastpass.LastPass": "LastPass",
        "com.apple.keychainaccess": T("Keychain Access", "Связка ключей"),
        "com.apple.Passwords": T("Passwords", "Пароли")
    ]}

    @Published var paused: Bool {
        didSet { defaults.set(paused, forKey: "paused") }
    }

    /// «Мониторинг буфера» в интерфейсе — обратная сторона паузы.
    var monitoring: Bool {
        get { !paused }
        set { paused = !newValue }
    }

    /// Сколько незакреплённых записей хранить.
    @Published var limit: Int {
        didSet {
            defaults.set(limit, forKey: "historyLimit")
            cleanup()
        }
    }

    /// Через сколько дней удалять незакреплённые записи; 0 — не удалять.
    @Published var retentionDays: Int {
        didSet {
            defaults.set(retentionDays, forKey: "retentionDays")
            cleanup()
        }
    }

    /// Bundle ID приложений, копирование из которых не записывается.
    @Published private(set) var excludedApps: [String] {
        didSet { defaults.set(excludedApps, forKey: "excludedApps") }
    }

    var now: () -> Date = Date.init

    private let board: NSPasteboard
    private let defaults: UserDefaults
    private var observedChange: Int?
    private var timer: Timer?
    private let storage: URL
    private let writer = DispatchQueue(label: "PastaCopypasta.history")
    private let entrySizeLimit = 32 * 1024 * 1024
    private let historySizeLimit = 128 * 1024 * 1024
    private let ignoredTypes = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType"
    ]

    init(
        board: NSPasteboard = .general,
        storage: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PastaCopypasta/History.plist"),
        defaults: UserDefaults = .standard
    ) {
        self.board = board
        self.storage = storage
        self.defaults = defaults
        paused = defaults.bool(forKey: "paused")
        limit = defaults.object(forKey: "historyLimit") as? Int ?? 100
        retentionDays = defaults.object(forKey: "retentionDays") as? Int ?? 30
        excludedApps = defaults.stringArray(forKey: "excludedApps") ?? Self.defaultExcludedApps
        if let data = try? Data(contentsOf: storage) {
            do {
                let snapshot = try PropertyListDecoder().decode(Snapshot.self, from: data)
                entries = snapshot.entries
                selectedID = snapshot.selectedID
            } catch {
                storageError = T("Could not open the saved history.", "Не удалось открыть сохранённую историю.")
            }
        }
    }

    func start() {
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func flush() {
        writer.sync {}
    }

    func poll(force: Bool = false) {
        if #available(macOS 15.4, *) {
            let status: String
            switch board.accessBehavior {
            case .alwaysAllow: status = T("Allowed", "Разрешён")
            case .alwaysDeny: status = T("Denied", "Запрещён")
            case .ask: status = T("Ask every time", "Системный запрос")
            default: status = T("Not requested yet", "Первый доступ ещё не запрошен")
            }
            if accessStatus != status { accessStatus = status }
            if board.accessBehavior == .alwaysDeny && !force {
                observedChange = nil
                return
            }
        } else if accessStatus.isEmpty {
            accessStatus = T("Allowed by the system", "Поддерживается системой")
        }

        let change = board.changeCount
        let firstPoll = observedChange == nil
        guard force || change != observedChange else { return }
        if paused {
            if force { _ = board.pasteboardItems }
            if !firstPoll && change != observedChange {
                selectedID = nil
                save()
            }
            observedChange = change
            return
        }
        let foreground = firstPoll ? nil : NSWorkspace.shared.frontmostApplication
        observedChange = change
        guard let items = board.pasteboardItems, !items.isEmpty else {
            if board.changeCount == change {
                selectedID = nil
                save()
            }
            return
        }
        guard !items.contains(where: { item in
            item.types.contains { ignoredTypes.contains($0.rawValue) }
        }) else {
            selectedID = nil
            captureNotice = T("The app marked the content as concealed or transient.", "Приложение пометило содержимое как скрытое или временное.")
            save()
            return
        }
        if let app = sourceApp(of: items, foreground: foreground), excludedApps.contains(app) {
            selectedID = nil
            captureNotice = T("Copied in an excluded app — not saved.", "Скопировано в исключённом приложении — не записано.")
            save()
            return
        }

        var bytes = 0
        var snapshot: [ClipboardEntry.Item] = []
        for item in items {
            var formats: [String: Data] = [:]
            for type in item.types {
                guard let data = item.data(forType: type) else { continue }
                bytes += data.count
                if bytes <= entrySizeLimit { formats[type.rawValue] = data }
                if bytes > entrySizeLimit { break }
            }
            if bytes > entrySizeLimit { break }
            if !formats.isEmpty { snapshot.append(.init(formats: formats)) }
        }

        guard board.changeCount == change else { return }
        captureNotice = nil
        guard !snapshot.isEmpty, bytes <= entrySizeLimit else {
            selectedID = nil
            captureNotice = bytes > entrySizeLimit
                ? T("The content is larger than 32 MB.", "Содержимое превышает 32 МБ.")
                : T("The app provided no data to save.", "Приложение не предоставило данные для сохранения.")
            save()
            return
        }
        if firstPoll, entries.first(where: { $0.id == selectedID })?.items == snapshot { return }

        let existing = entries.first(where: { $0.items == snapshot })
        let id = existing?.id ?? UUID()
        entries.removeAll { $0.id == id }
        let source = ClipboardSource.identify(in: snapshot, foreground: foreground)
        entries.insert(ClipboardEntry(id: id, date: now(), items: snapshot, source: source,
                                      pinned: existing?.pinned), at: 0)
        selectedID = id
        captureCount += 1
        trim()
        save()
    }

    /// Bundle ID источника без чтения самих данных: метка источника или активное приложение.
    private func sourceApp(of items: [NSPasteboardItem], foreground: NSRunningApplication?) -> String? {
        let marker = NSPasteboard.PasteboardType(ClipboardSource.marker)
        if let id = items.lazy.compactMap({ $0.string(forType: marker) }).first, !id.isEmpty { return id }
        let remote = NSPasteboard.PasteboardType("com.apple.is-remote-clipboard")
        guard !items.contains(where: { $0.types.contains(remote) }),
              foreground?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        return foreground?.bundleIdentifier
    }

    func togglePin(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].pinned = entries[index].isPinned ? nil : true
        cleanup()
    }

    func remove(_ id: UUID) {
        entries.removeAll { $0.id == id }
        if selectedID == id { selectedID = nil }
        save()
    }

    func exclude(_ bundleID: String) {
        guard !excludedApps.contains(bundleID) else { return }
        excludedApps.append(bundleID)
        entries.removeAll { $0.source?.bundleID == bundleID && !$0.isPinned }
        trim()
        save()
    }

    func include(_ bundleID: String) {
        excludedApps.removeAll { $0 == bundleID }
    }

    func resetExcludedApps() {
        excludedApps = Self.defaultExcludedApps
    }

    /// Применяет лимит и срок хранения; вызывается по таймеру и при открытии истории.
    func cleanup() {
        let before = entries.map(\.id)
        trim()
        if entries.map(\.id) != before { save() }
    }

    /// Кладёт запись в буфер. `plainText` — только текст, без форматирования.
    @discardableResult
    func select(_ id: UUID, plainText: Bool = false) -> Int? {
        guard let entry = entries.first(where: { $0.id == id }) else { return nil }
        let items: [NSPasteboardItem]
        if plainText, let text = entry.plainText {
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            items = [item]
        } else {
            items = entry.items.map { snapshot in
                let item = NSPasteboardItem()
                for (type, data) in snapshot.formats {
                    item.setData(data, forType: NSPasteboard.PasteboardType(type))
                }
                return item
            }
        }
        board.clearContents()
        let written = board.writeObjects(items)
        observedChange = board.changeCount
        guard written else {
            selectedID = nil
            captureNotice = T("Could not write the item to the clipboard.", "Не удалось записать элемент в буфер обмена.")
            save()
            return nil
        }
        selectedID = id
        captureNotice = nil
        save()
        return observedChange
    }

    /// Очищает историю; закреплённые записи остаются.
    func clear() {
        observedChange = board.changeCount
        entries.removeAll { !$0.isPinned }
        if let selectedID, !entries.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
        captureNotice = nil
        save()
    }

    /// Закреплённые записи не удаляются ни лимитом, ни сроком хранения, ни объёмом.
    private func trim() {
        let cutoff = retentionDays > 0 ? now().addingTimeInterval(-Double(retentionDays) * 86_400) : nil
        var bytes = entries.filter(\.isPinned).reduce(0) { $0 + $1.byteCount }
        var kept = 0
        let retained = entries.filter { entry in
            if entry.isPinned { return true }
            if let cutoff, entry.date < cutoff { return false }
            guard kept < max(1, limit) else { return false }
            bytes += entry.byteCount
            guard bytes <= historySizeLimit else { return false }
            kept += 1
            return true
        }
        if retained.count < entries.count { entries = retained }
        if let selectedID, !entries.contains(where: { $0.id == selectedID }) {
            self.selectedID = nil
        }
    }

    private func save() {
        let snapshot = Snapshot(entries: entries, selectedID: selectedID)
        writer.async { [weak self, storage] in
            do {
                let encoder = PropertyListEncoder()
                encoder.outputFormat = .binary
                let data = try encoder.encode(snapshot)
                try FileManager.default.createDirectory(
                    at: storage.deletingLastPathComponent(), withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
                try data.write(to: storage, options: .atomic)
                DispatchQueue.main.async { [weak self] in
                    if self?.storageError != nil { self?.storageError = nil }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.storageError = T("Could not save the history to disk.", "Не удалось сохранить историю на диске.")
                }
            }
        }
    }
}
