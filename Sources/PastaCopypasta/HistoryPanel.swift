import AppKit
import SwiftUI

enum PasteMode {
    case copy, paste, pastePlain
}

enum ClipFilter: CaseIterable {
    case all, pinned, text, links, files, images

    var title: String {
        switch self {
        case .all: return T("All", "Все")
        case .pinned: return T("Pinned", "Закреплённые")
        case .text: return T("Text", "Текст")
        case .links: return T("Links", "Ссылки")
        case .files: return T("Files", "Файлы")
        case .images: return T("Images", "Фото")
        }
    }

    func includes(_ entry: ClipboardEntry) -> Bool {
        switch self {
        case .all: return true
        case .pinned: return entry.isPinned
        case .text: return entry.kind == .text || entry.kind == .richText
        case .links: return entry.kind == .link
        case .files: return entry.kind == .files
        case .images: return entry.kind == .image
        }
    }
}

final class PickerState: ObservableObject {
    @Published var query = ""
    @Published var filter: ClipFilter = .all
    @Published var highlightedID: UUID?
    @Published var quickPaste = true
    @Published var quickPasteSymbol = "⌘"

    func filtered(_ entries: [ClipboardEntry]) -> [ClipboardEntry] {
        entries.filter { entry in
            filter.includes(entry) && (
                query.isEmpty ||
                entry.title.localizedCaseInsensitiveContains(query) ||
                entry.kind.title.localizedCaseInsensitiveContains(query) ||
                entry.displayedSource?.name.localizedCaseInsensitiveContains(query) == true
            )
        }
    }

    func move(_ offset: Int, entries: [ClipboardEntry]) {
        let entries = filtered(entries)
        guard !entries.isEmpty else { return }
        if let index = entries.firstIndex(where: { $0.id == highlightedID }) {
            highlightedID = entries[min(max(index + offset, 0), entries.count - 1)].id
        } else {
            highlightedID = (offset < 0 ? entries.last : entries.first)?.id
        }
    }
}

final class HistoryPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init(content: HistoryView, anchor: NSRect?) {
        let point = anchor.map { NSPoint(x: $0.midX, y: $0.midY) } ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        let width = min(388, area.width - 20)
        let top = min(anchor?.minY ?? area.maxY, area.maxY) - 6
        let height = min(624, top - area.minY - 10)
        let left = min(max(point.x - width / 2, area.minX + 10), area.maxX - width - 10)
        super.init(contentRect: NSRect(x: left, y: top - height, width: width, height: height),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = T("Clipboard history", "История буфера")
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = 15
        material.layer?.masksToBounds = true

        let host = NSHostingView(rootView: content)
        host.translatesAutoresizingMaskIntoConstraints = false
        material.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: material.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: material.trailingAnchor),
            host.topAnchor.constraint(equalTo: material.topAnchor),
            host.bottomAnchor.constraint(equalTo: material.bottomAnchor)
        ])
        contentView = material
    }
}

struct HistoryView: View {
    @ObservedObject var history: ClipboardHistory
    @ObservedObject var state: PickerState
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var searchFocused: Bool
    let choose: (UUID, PasteMode) -> Void
    let openSettings: () -> Void
    let quit: () -> Void
    /// Первое нажатие на корзину просит подтверждения, второе очищает. Без диалога: панель не теряет фокус.
    @State private var confirmingClear = false

    private var entries: [ClipboardEntry] { state.filtered(history.entries) }
    private var highlightedEntry: ClipboardEntry? { entries.first { $0.id == state.highlightedID } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if entries.isEmpty {
                emptyState
            } else {
                entryList
            }
            Divider()
            footer
        }
        .background(
            colorScheme == .dark
                ? Color(white: 0.13).opacity(0.96)
                : Color(white: 0.97).opacity(0.96),
            in: RoundedRectangle(cornerRadius: 15)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 15)
                .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .onAppear { searchFocused = true }
        .onChange(of: state.query) { _ in
            state.highlightedID = entries.first?.id
        }
        .onChange(of: state.filter) { _ in
            state.highlightedID = entries.first?.id
        }
        .onChange(of: history.selectedID) { id in
            guard state.query.isEmpty, state.filter == .all else { return }
            state.highlightedID = id ?? entries.first?.id
        }
        .onChange(of: history.entries.first?.date) { _ in
            if (state.query.isEmpty && state.filter == .all) || highlightedEntry == nil {
                state.highlightedID = entries.first?.id
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(T("Clipboard history", "История буфера"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Menu {
                    Toggle(T("Clipboard monitoring", "Мониторинг буфера"), isOn: $history.monitoring)
                    Button(T("Settings…", "Настройки…"), action: openSettings)
                    Divider()
                    Button(T("Quit", "Выйти"), action: quit)
                } label: {
                    Image(systemName: "gearshape")
                        .accessibilityLabel(T("Settings menu", "Меню настроек"))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(T("Search history", "Поиск по истории"), text: $state.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .accessibilityLabel(T("Search history", "Поиск по истории"))
                if !state.query.isEmpty {
                    Button {
                        state.query = ""
                        searchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(T("Clear search", "Очистить поиск"))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 31)
            .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(ClipFilter.allCases, id: \.self) { filter in
                        Button {
                            state.filter = filter
                        } label: {
                            Text(filter.title)
                                .font(.caption.weight(state.filter == filter ? .semibold : .regular))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    .primary.opacity(state.filter == filter ? 0.10 : 0),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                        .accessibilityAddTraits(state.filter == filter ? .isSelected : [])
                    }
                }
            }
        }
        .padding(13)
    }

    private var entryList: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 7) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                        Button {
                            state.highlightedID = entry.id
                        } label: {
                            ClipRow(
                                entry: entry,
                                selected: entry.id == state.highlightedID,
                                inClipboard: entry.id == history.selectedID,
                                number: state.quickPaste && index < 9 ? index + 1 : nil,
                                numberSymbol: state.quickPasteSymbol
                            )
                        }
                        .buttonStyle(.plain)
                        .focusable(false)
                        .contextMenu { menu(for: entry) }
                        .id(entry.id)
                    }
                }
                .padding(10)
            }
            .onAppear {
                if let id = state.highlightedID { scroll.scrollTo(id) }
            }
            .onChange(of: state.highlightedID) { id in
                if let id { scroll.scrollTo(id) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder
    private func menu(for entry: ClipboardEntry) -> some View {
        Button(T("Paste", "Вставить")) { choose(entry.id, .paste) }
        if entry.plainText != nil {
            Button(T("Paste as plain text", "Вставить без форматирования")) { choose(entry.id, .pastePlain) }
        }
        Button(T("Copy", "Скопировать")) { choose(entry.id, .copy) }
        Divider()
        Button(entry.isPinned ? T("Unpin", "Открепить") : T("Pin", "Закрепить")) { history.togglePin(entry.id) }
        Button(T("Delete", "Удалить"), role: .destructive) { history.remove(entry.id) }
    }

    private var emptyState: some View {
        let isEmptyHistory = history.entries.isEmpty && state.query.isEmpty
        return VStack(spacing: 8) {
            Image(systemName: isEmptyHistory ? "clipboard" : "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text(isEmptyHistory ? T("History is empty", "История пуста") : T("Nothing found", "Ничего не найдено"))
                .font(.headline)
            if isEmptyHistory && !history.paused {
                Text(T("Copy some text, an image or files.", "Скопируйте текст, изображение или файлы."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var clearButton: some View {
        Group {
            if confirmingClear {
                Button(T("Clear all?", "Очистить всё?"), role: .destructive) {
                    history.clear()
                    confirmingClear = false
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .help(T("Pinned items will stay.", "Закреплённые записи останутся."))
            } else {
                Button {
                    confirmingClear = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { confirmingClear = false }
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .help(T("Clear history (pinned items stay)", "Очистить историю (закреплённые останутся)"))
                .accessibilityLabel(T("Clear history", "Очистить историю"))
                .disabled(!history.entries.contains { !$0.isPinned })
            }
        }
        .controlSize(.small)
        .focusable(false)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            clearButton
            if let message = history.storageError ?? history.captureNotice {
                Text(message).lineLimit(1).help(message)
            } else if history.paused {
                Text(T("Monitoring is off", "Мониторинг выключен"))
            } else {
                Text(T("Items: \(entries.count)", "Записей: \(entries.count)"))
                    .monospacedDigit()
            }
            Spacer(minLength: 4)
            Button {
                if let id = highlightedEntry?.id { choose(id, .copy) }
            } label: {
                Label(T("Copy", "Скопировать"), systemImage: "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(highlightedEntry == nil)
            Button(T("Paste", "Вставить")) {
                if let id = highlightedEntry?.id { choose(id, .paste) }
            }
            .buttonStyle(.borderedProminent)
            .tint(.gray)
            .controlSize(.small)
            .help(T("⌘V or Enter; ⌥Enter — plain text", "⌘V или Enter; ⌥Enter — без форматирования"))
            .disabled(highlightedEntry == nil)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 13)
        .frame(height: 37)
    }
}

private struct ClipRow: View {
    let entry: ClipboardEntry
    let selected: Bool
    let inClipboard: Bool
    let number: Int?
    var numberSymbol = "⌘"

    private var icon: String {
        switch entry.kind {
        case .image: return "photo"
        case .files: return "folder"
        case .link: return "link"
        default: return "text.alignleft"
        }
    }

    var body: some View {
        let files = entry.fileNames
        let source = entry.displayedSource
        HStack(alignment: .top, spacing: 10) {
            Group {
                if let image = source?.icon {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
                }
            }
            .frame(width: 28, height: 28)
            .help(source.map { $0.inferred ? T("Probable source: \($0.name)", "Вероятный источник: \($0.name)") : $0.name } ?? entry.kind.title)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(source?.name ?? entry.kind.title)
                        .fontWeight(.medium)
                        .lineLimit(1)
                    if !files.isEmpty {
                        Text("· \(files.count)")
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if entry.isPinned {
                        Image(systemName: "pin.fill")
                            .accessibilityLabel(T("Pinned", "Закреплено"))
                    }
                    Text(entry.date, style: .time)
                        .monospacedDigit()
                    if inClipboard {
                        Image(systemName: "checkmark.circle")
                            .accessibilityLabel(T("On the system clipboard", "В системном буфере"))
                    }
                    if let number {
                        Text("\(numberSymbol)\(number)")
                            .monospacedDigit()
                            .padding(.horizontal, 4)
                            .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                            .accessibilityLabel(T("Quick paste: \(numberSymbol)\(number)", "Быстрая вставка: \(numberSymbol)\(number)"))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                if !files.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(files.prefix(3).enumerated()), id: \.offset) { _, name in
                            Text(name)
                                .font(.callout)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if files.count > 3 {
                            Text(T("\(files.count - 3) more", "Ещё \(files.count - 3)"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if let image = entry.thumbnail {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 116)
                        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                        .accessibilityLabel(T("Image preview", "Превью изображения"))
                } else {
                    Text(entry.title.prefix(500))
                        .font(.callout)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(selected ? 0.11 : 0.045), in: RoundedRectangle(cornerRadius: 8))
        .overlay(alignment: .leading) {
            if selected {
                Capsule()
                    .fill(.primary.opacity(0.45))
                    .frame(width: 2)
                    .padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
