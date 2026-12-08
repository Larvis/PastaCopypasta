import AppKit
import SwiftUI

enum PasteMode {
    case copy, paste, pastePlain
}

enum ClipFilter: String, CaseIterable {
    case all = "Все"
    case pinned = "Закреплённые"
    case text = "Текст"
    case links = "Ссылки"
    case files = "Файлы"
    case images = "Фото"

    func includes(_ entry: ClipboardEntry) -> Bool {
        switch self {
        case .all: return true
        case .pinned: return entry.isPinned
        case .text: return entry.kind == "Текст" || entry.kind == "Форматированный текст"
        case .links: return entry.kind == "Ссылка"
        case .files: return entry.kind == "Файлы"
        case .images: return entry.kind == "Изображение"
        }
    }
}

final class PickerState: ObservableObject {
    @Published var query = ""
    @Published var filter: ClipFilter = .all
    @Published var highlightedID: UUID?
    @Published var pasteNotice: String?
    @Published var quickPaste = true

    func filtered(_ entries: [ClipboardEntry]) -> [ClipboardEntry] {
        entries.filter { entry in
            filter.includes(entry) && (
                query.isEmpty ||
                entry.title.localizedCaseInsensitiveContains(query) ||
                entry.kind.localizedCaseInsensitiveContains(query) ||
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
        title = "История буфера"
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
            if let message = state.pasteNotice {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 8)
            }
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
                Text("История буфера")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Menu {
                    Button(history.paused ? "Возобновить запись" : "Приостановить запись") {
                        history.paused.toggle()
                    }
                    Button("Настройки…", action: openSettings)
                    Divider()
                    Button("Завершить PastaCopypasta", action: quit)
                } label: {
                    Image(systemName: "gearshape")
                        .accessibilityLabel("Меню настроек")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Поиск по истории", text: $state.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .accessibilityLabel("Поиск по истории")
                if !state.query.isEmpty {
                    Button {
                        state.query = ""
                        searchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Очистить поиск")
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
                            Text(filter.rawValue)
                                .font(.caption.weight(state.filter == filter ? .semibold : .regular))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(
                                    .primary.opacity(state.filter == filter ? 0.10 : 0),
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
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
                                number: state.quickPaste && index < 9 ? index + 1 : nil
                            )
                        }
                        .buttonStyle(.plain)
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
        Button("Вставить") { choose(entry.id, .paste) }
        if entry.plainText != nil {
            Button("Вставить без форматирования") { choose(entry.id, .pastePlain) }
        }
        Button("Скопировать") { choose(entry.id, .copy) }
        Divider()
        Button(entry.isPinned ? "Открепить" : "Закрепить") { history.togglePin(entry.id) }
        Button("Удалить", role: .destructive) { history.remove(entry.id) }
    }

    private var emptyState: some View {
        let isEmptyHistory = history.entries.isEmpty && state.query.isEmpty
        return VStack(spacing: 8) {
            Image(systemName: isEmptyHistory ? "clipboard" : "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text(isEmptyHistory ? "История пуста" : "Ничего не найдено")
                .font(.headline)
            if isEmptyHistory && !history.paused {
                Text("Скопируйте текст, изображение или файлы.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let message = history.storageError ?? history.captureNotice {
                Text(message).lineLimit(1).help(message)
            } else if history.paused {
                Text("Запись на паузе")
            } else {
                Text("Записей: \(entries.count)")
                    .monospacedDigit()
            }
            Spacer(minLength: 4)
            Button {
                if let id = highlightedEntry?.id { choose(id, .copy) }
            } label: {
                Label("Скопировать", systemImage: "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(highlightedEntry == nil)
            Button("Вставить") {
                if let id = highlightedEntry?.id { choose(id, .paste) }
            }
            .buttonStyle(.borderedProminent)
            .tint(.gray)
            .controlSize(.small)
            .help("⌘V или Enter; ⌥Enter — без форматирования")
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

    private var icon: String {
        switch entry.kind {
        case "Изображение": return "photo"
        case "Файлы": return "folder"
        case "Ссылка": return "link"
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
            .help(source.map { $0.inferred ? "Вероятный источник: \($0.name)" : $0.name } ?? entry.kind)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(source?.name ?? entry.kind)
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
                            .accessibilityLabel("Закреплено")
                    }
                    Text(entry.date, style: .time)
                        .monospacedDigit()
                    if inClipboard {
                        Image(systemName: "checkmark.circle")
                            .accessibilityLabel("В системном буфере")
                    }
                    if let number {
                        Text("⌘\(number)")
                            .monospacedDigit()
                            .padding(.horizontal, 4)
                            .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
                            .accessibilityLabel("Быстрая вставка: Command \(number)")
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
                            Text("Ещё \(files.count - 3)")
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
                        .accessibilityLabel("Превью изображения")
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
