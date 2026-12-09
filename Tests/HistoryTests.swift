// Тесты логики истории. Запуск: ./scripts/test.sh
// Работают на отдельном именованном буфере и временной папке: системный буфер и сохранённая история не затрагиваются.
import AppKit
import Carbon

var failures = 0
var passed = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String, line: Int = #line) {
    if condition() {
        passed += 1
    } else {
        failures += 1
        print("  ✗ строка \(line): \(message)")
    }
}

func test(_ name: String, _ body: () -> Void) {
    let before = failures
    body()
    print(failures == before ? "✓ \(name)" : "✗ \(name)")
}

/// История на своём буфере, своих настройках и во временной папке.
final class Fixture {
    let board = NSPasteboard(name: .init("pasta-tests-\(UUID().uuidString)"))
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pasta-tests-\(UUID().uuidString)")
    let suite = "pasta-tests-\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    var storage: URL { folder.appendingPathComponent("History.plist") }
    var clock = Date(timeIntervalSince1970: 1_800_000_000)

    func makeHistory() -> ClipboardHistory {
        let history = ClipboardHistory(board: board, storage: storage, defaults: defaults)
        history.now = { [unowned self] in self.clock }
        history.poll()
        return history
    }

    /// Имитирует копирование в другом приложении.
    func copy(_ text: String, extra: [String: String] = [:], in history: ClipboardHistory) {
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        for (type, value) in extra { item.setString(value, forType: .init(type)) }
        board.writeObjects([item])
        history.poll()
    }

    func texts(_ history: ClipboardHistory) -> [String] { history.entries.map(\.title) }

    deinit {
        board.releaseGlobally()
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
}

test("Повторное копирование не создаёт дубль и поднимает запись наверх") {
    let f = Fixture()
    let history = f.makeHistory()
    f.copy("A", in: history)
    let firstID = history.entries.first?.id
    f.copy("B", in: history)
    f.copy("A", in: history)
    check(f.texts(history) == ["A", "B"], "ожидалось [A, B], получено \(f.texts(history))")
    check(history.entries.first?.id == firstID, "у повторной записи сохраняется прежний id")
    check(history.selectedID == firstID, "текущей становится поднятая запись")
}

test("Одно и то же копирование подряд — одна запись") {
    let f = Fixture()
    let history = f.makeHistory()
    f.copy("A", in: history)
    f.copy("A", in: history)
    f.copy("A", in: history)
    check(history.entries.count == 1, "ожидалась 1 запись, получено \(history.entries.count)")
}

test("После выбора старой записи новое копирование снова становится текущим") {
    let f = Fixture()
    let history = f.makeHistory()
    f.copy("A", in: history)
    f.copy("B", in: history)
    let a = history.entries.first { $0.title == "A" }!.id
    check(history.select(a) != nil, "запись кладётся в буфер")
    check(history.selectedID == a, "выбранная запись текущая")
    history.poll()
    check(f.texts(history) == ["B", "A"], "выбор из истории не создаёт новую запись: \(f.texts(history))")
    f.copy("C", in: history)
    check(f.texts(history).first == "C", "новое копирование наверху")
    check(history.selectedID == history.entries.first?.id, "указатель на новой записи")
}

test("Лимит записей не трогает закреплённые") {
    let f = Fixture()
    let history = f.makeHistory()
    f.copy("старое", in: history)
    history.togglePin(history.entries[0].id)
    history.limit = 3
    for i in 1...5 { f.copy("\(i)", in: history) }
    check(f.texts(history) == ["5", "4", "3", "старое"], "получено \(f.texts(history))")
}

test("Автоочистка удаляет старые записи, кроме закреплённых") {
    let f = Fixture()
    let history = f.makeHistory()
    history.retentionDays = 7
    f.copy("закреплённая", in: history)
    history.togglePin(history.entries[0].id)
    f.copy("старая", in: history)
    f.clock += 8 * 86_400
    f.copy("свежая", in: history)
    history.cleanup()
    check(f.texts(history) == ["свежая", "закреплённая"], "получено \(f.texts(history))")

    history.retentionDays = 0
    f.clock += 400 * 86_400
    history.cleanup()
    check(history.entries.count == 2, "при «Всегда» ничего не удаляется")
}

test("Закрепление переживает повторное копирование") {
    let f = Fixture()
    let history = f.makeHistory()
    f.copy("A", in: history)
    history.togglePin(history.entries[0].id)
    f.copy("B", in: history)
    f.copy("A", in: history)
    check(history.entries.first?.isPinned == true, "закрепление сохранилось")
}

test("Очистка истории оставляет закреплённые") {
    let f = Fixture()
    let history = f.makeHistory()
    f.copy("A", in: history)
    history.togglePin(history.entries[0].id)
    f.copy("B", in: history)
    history.clear()
    check(f.texts(history) == ["A"], "получено \(f.texts(history))")
}

test("Скрытое содержимое (пароли) не записывается") {
    let f = Fixture()
    let history = f.makeHistory()
    f.copy("secret", extra: ["org.nspasteboard.ConcealedType": ""], in: history)
    f.copy("temp", extra: ["org.nspasteboard.TransientType": ""], in: history)
    check(history.entries.isEmpty, "получено \(f.texts(history))")
}

test("Копирование из исключённых приложений не записывается") {
    let f = Fixture()
    let history = f.makeHistory()
    f.copy("из 1Password", extra: [ClipboardSource.marker: "com.1password.1password"], in: history)
    f.copy("из Заметок", extra: [ClipboardSource.marker: "com.apple.Notes"], in: history)
    check(f.texts(history) == ["из Заметок"], "по умолчанию исключён 1Password: \(f.texts(history))")

    history.exclude("com.apple.Notes")
    check(history.entries.isEmpty, "при исключении удаляются уже записанные незакреплённые записи")
    f.copy("ещё из Заметок", extra: [ClipboardSource.marker: "com.apple.Notes"], in: history)
    check(history.entries.isEmpty, "новые записи из исключённого приложения не появляются")

    history.include("com.apple.Notes")
    f.copy("снова можно", extra: [ClipboardSource.marker: "com.apple.Notes"], in: history)
    check(f.texts(history) == ["снова можно"], "после удаления из исключений запись идёт")
}

test("Вставка без форматирования кладёт только текст") {
    let f = Fixture()
    let history = f.makeHistory()
    f.board.clearContents()
    let item = NSPasteboardItem()
    item.setString("жирный", forType: .string)
    item.setData(Data("{\\rtf1 \\b жирный}".utf8), forType: .rtf)
    f.board.writeObjects([item])
    history.poll()
    let id = history.entries[0].id
    history.select(id, plainText: true)
    // macOS сама добавляет к тексту устаревший синоним NSStringPboardType — проверяем отсутствие форматирования.
    check(f.board.types?.contains(.rtf) == false && f.board.string(forType: .string) == "жирный",
          "в буфере только текст: \(f.board.types ?? [])")
    history.select(id)
    check(f.board.types?.contains(.rtf) == true, "обычная вставка сохраняет форматирование")
    history.poll()
    check(history.entries.count == 1, "выбор не создаёт новых записей")
}

test("История и закрепления сохраняются на диск") {
    let f = Fixture()
    let history = f.makeHistory()
    f.copy("A", in: history)
    history.togglePin(history.entries[0].id)
    f.copy("B", in: history)
    history.flush()
    let reloaded = ClipboardHistory(board: f.board, storage: f.storage, defaults: f.defaults)
    check(f.texts(reloaded) == ["B", "A"], "получено \(f.texts(reloaded))")
    check(reloaded.entries.last?.isPinned == true, "закрепление восстановилось")
}

test("Старая история без поля закрепления открывается") {
    struct OldEntry: Codable { let id: UUID; let date: Date; let items: [ClipboardEntry.Item] }
    struct OldSnapshot: Codable { var entries: [OldEntry]; var selectedID: UUID? }
    let f = Fixture()
    try! FileManager.default.createDirectory(at: f.folder, withIntermediateDirectories: true)
    let old = OldEntry(id: UUID(), date: Date(), items: [.init(formats: ["public.utf8-plain-text": Data("старое".utf8)])])
    try! PropertyListEncoder().encode(OldSnapshot(entries: [old], selectedID: old.id)).write(to: f.storage)
    let history = ClipboardHistory(board: f.board, storage: f.storage, defaults: f.defaults)
    check(history.storageError == nil, "ошибка чтения: \(history.storageError ?? "")")
    check(f.texts(history) == ["старое"] && history.entries[0].isPinned == false, "получено \(f.texts(history))")
}

test("Мониторинг буфера включён по умолчанию и выключается") {
    let f = Fixture()
    let history = f.makeHistory()
    check(history.monitoring && !history.paused, "по умолчанию мониторинг включён")
    history.monitoring = false
    f.copy("не записывать", in: history)
    check(history.entries.isEmpty && history.paused, "при выключенном мониторинге ничего не записывается")
    history.monitoring = true
    f.copy("записать", in: history)
    check(f.texts(history) == ["записать"], "после включения запись идёт: \(f.texts(history))")
}

test("Горячие клавиши не зависят от раскладки") {
    // Сочетание, записанное в русской раскладке, хранит «М», но клавиша физически V.
    let recordedInRussian = Shortcut(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | shiftKey), key: "М")
    check(recordedInRussian.label == "⌃⇧V", "подпись: \(recordedInRussian.label)")
    check(Shortcut.standard.label == "⌃⇧V", "сочетание по умолчанию: \(Shortcut.standard.label)")
    check(Shortcut.digit(for: UInt16(kVK_ANSI_1)) == 1 && Shortcut.digit(for: UInt16(kVK_ANSI_9)) == 9, "⌘1 и ⌘9")
    check(Shortcut.digit(for: UInt16(kVK_ANSI_0)) == nil, "⌘0 не вставляет")
    check(Shortcut.latinKey(for: UInt32(kVK_ANSI_P)) == "P", "⌘P — физическая P (в русской раскладке «З»)")
}

test("Значок мигает только при новом копировании") {
    let f = Fixture()
    let history = f.makeHistory()
    let start = history.captureCount
    f.copy("A", in: history)
    f.copy("B", in: history)
    check(history.captureCount == start + 2, "два копирования — два импульса")
    let a = history.entries.first { $0.title == "A" }!.id
    history.select(a)
    history.poll()
    history.remove(a)
    check(history.captureCount == start + 2, "выбор и удаление не мигают")
    history.monitoring = false
    f.copy("C", in: history)
    check(history.captureCount == start + 2, "при выключенном мониторинге не мигает")
}

test("Язык интерфейса переключается") {
    let saved = UserDefaults.standard.string(forKey: "language")
    UserDefaults.standard.set("english", forKey: "language")
    check(T("Paste", "Вставить") == "Paste", "английский")
    check(ClipFilter.pinned.title == "Pinned", "фильтр по-английски: \(ClipFilter.pinned.title)")
    UserDefaults.standard.set("russian", forKey: "language")
    check(T("Paste", "Вставить") == "Вставить", "русский")
    check(ClipFilter.pinned.title == "Закреплённые", "фильтр по-русски")
    let f = Fixture()
    let history = f.makeHistory()
    f.copy("ссылка", extra: [NSPasteboard.PasteboardType.URL.rawValue: "https://example.com"], in: history)
    check(ClipFilter.links.includes(history.entries[0]), "фильтр «Ссылки» не зависит от языка")
    if let saved { UserDefaults.standard.set(saved, forKey: "language") } else { UserDefaults.standard.removeObject(forKey: "language") }
}

test("Модификатор вставки по номеру") {
    check(QuickPasteModifier.command.flags == .command && QuickPasteModifier.option.flags == .option
          && QuickPasteModifier.control.flags == .control, "флаги модификаторов")
    check(QuickPasteModifier.allCases.map(\.symbol) == ["⌘", "⌥", "⌃"], "символы")
}

print("\nПроверок пройдено: \(passed), провалено: \(failures)")
exit(failures == 0 ? 0 : 1)
