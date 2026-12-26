import SwiftUI
import AppKit
import SnapAILogic

enum CommandScope: String, CaseIterable {
    case all = "全部", actions = "动作", models = "模型", recent = "最近记录"
}

struct CommandPaletteItem: Identifiable {
    var scope: CommandScope = .all
    var id: String
    var title: String
    var subtitle: String
    var systemImage: String
    var keywords: String
    var shortcutText: String? = nil
    var perform: () -> Void

    private var searchableKeywords: String {
        MarkdownExportSafety.keywords([
            keywords,
            CommandPaletteMatcher.shortcutSearchKeywords(shortcutText)
        ], maxLength: 1_600)
    }

    static func indexed(_ items: [CommandPaletteItem]) -> [CommandPaletteItem] {
        let ids = CommandIdentifier.uniqued(items.map(\.id))
        return zip(items, ids).map { item, id in
            var copy = item
            copy.id = id
            copy.keywords = item.searchableKeywords
            return copy
        }
    }
}

final class CommandPaletteModel: ObservableObject {
    @Published var query = "" {
        didSet { if oldValue != query { filter() } }
    }
    @Published var scope = CommandScope.all {
        didSet { if oldValue != scope { filter() } }
    }
    @Published private(set) var selectedIndex = 0
    @Published private(set) var filteredItems: [CommandPaletteItem] = []
    private var items: [CommandPaletteItem] = []

    func replaceItems(_ items: [CommandPaletteItem]) {
        self.items = CommandPaletteItem.indexed(items)
        filter()
    }

    func moveSelection(delta: Int) {
        let last = max(0, filteredItems.count - 1)
        selectedIndex += min(last - selectedIndex, max(-selectedIndex, delta))
    }

    var selectedItem: CommandPaletteItem? {
        filteredItems.isEmpty ? nil : filteredItems[selectedIndex]
    }

    private func filter() {
        selectedIndex = 0
        let candidates = scope == .all ? items : items.filter { $0.scope == scope }
        filteredItems = CommandPaletteMatcher.ranked(candidates, query: query) { item in
            (item.title, item.subtitle, item.keywords)
        }
    }
}

@MainActor
final class CommandPaletteController: NSObject, NSWindowDelegate {
    private var panel: FloatingPanel?
    private let itemProvider: () -> [CommandPaletteItem]
    private let searchHistory: (HistoryFilterCriteria) -> Void
    private let model = CommandPaletteModel()
    private var keyMonitor: Any?

    init(searchHistory: @escaping (HistoryFilterCriteria) -> Void,
         itemProvider: @escaping () -> [CommandPaletteItem]) {
        self.searchHistory = searchHistory
        self.itemProvider = itemProvider
        super.init()
    }

    func show() {
        model.query = ""
        model.scope = .all
        model.replaceItems(itemProvider())
        let view = CommandPaletteView(model: model, onClose: { [weak self] in self?.hide() },
                                      onSearchHistory: { [weak self] in self?.openHistory() },
                                      onRun: { [weak self] item in self?.run(item) })
        let panel: FloatingPanel
        if let existing = self.panel, let hostingView = existing.contentView as? NSHostingView<CommandPaletteView> {
            panel = existing
            hostingView.rootView = view
        } else {
            let hosting = NSHostingView(rootView: view)
            hosting.safeAreaRegions = []
            panel = self.panel ?? FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 580, height: 420))
            panel.minSize = NSSize(width: 500, height: 340)
            panel.contentView = hosting
            panel.delegate = self
            self.panel = panel
        }
        panel.title = "SnapAI 命令面板"
        panel.center()
        FloatingPanelPresentation.present(panel)
        NSApp.activate(ignoringOtherApps: true)
        installKeyMonitor()
        DispatchQueue.main.async { [weak self] in
            guard let hosting = self?.panel?.contentView else { return }
            if let textField = hosting.firstSubview(ofType: NSTextField.self) {
                hosting.window?.makeFirstResponder(textField)
            }
        }
    }

    private func openHistory() {
        let query = model.query.trimmingCharacters(in: .whitespacesAndNewlines)
        hide()
        searchHistory(HistoryFilterCriteria(query: query))
    }

    private func run(_ item: CommandPaletteItem) {
        hide()
        item.perform()
    }

    func hide() {
        removeKeyMonitor()
        model.replaceItems([])
        FloatingPanelPresentation.dismiss(panel) { [weak self] in
            self?.panel?.releaseContentWhenIdle()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            if let editor = self.panel?.firstResponder as? NSTextView, editor.hasMarkedText() {
                return event
            }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags == .command && (event.keyCode == 36 || event.keyCode == 76) {
                self.openHistory()
                return nil
            }
            if flags == .command,
               let digit = Int(event.charactersIgnoringModifiers ?? ""), (1...CommandScope.allCases.count).contains(digit) {
                self.model.scope = CommandScope.allCases[digit - 1]
                return nil
            }
            guard flags.isEmpty else { return event }
            switch event.keyCode {
            case 53: // esc
                self.hide()
                return nil
            case 125: // down
                self.model.moveSelection(delta: 1)
                return nil
            case 126: // up
                self.model.moveSelection(delta: -1)
                return nil
            case 36, 76: // return / keypad return
                if let item = self.model.selectedItem { self.run(item) }
                return nil
            default:
                break
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
    }
}

private extension NSView {
    func firstSubview<T: NSView>(ofType type: T.Type) -> T? {
        if let match = self as? T { return match }
        for subview in subviews {
            if let match = subview.firstSubview(ofType: type) {
                return match
            }
        }
        return nil
    }
}

struct CommandPaletteView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: CommandPaletteModel
    var onClose: () -> Void
    let onSearchHistory: () -> Void
    let onRun: (CommandPaletteItem) -> Void
    @State private var hoveredID: String?
    @FocusState private var searching: Bool

    private var filteredItems: [CommandPaletteItem] { model.filteredItems }
    private var selectedIndex: Int { model.selectedIndex }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("搜索动作、切换模型、历史记录或设置…", text: $model.query)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .accessibilityLabel("搜索动作、模型、历史记录或设置")
                    .font(.system(size: 16))
                    .onSubmit {
                        if let item = model.selectedItem { onRun(item) }
                    }
                if !model.query.isEmpty {
                    Button {
                        model.query = ""
                        searching = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索")
                }
                Button(action: onClose) { SnapAIKeycap(text: "Esc") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭命令面板")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            HStack {
                Picker("搜索范围", selection: $model.scope) {
                    ForEach(CommandScope.allCases, id: \.self) { scope in
                        Text(scope.rawValue).tag(scope)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
                .help("按 ⌘1 至 ⌘4 切换搜索范围")
                .onChange(of: model.scope) { searching = true }
                SnapAIKeycap(text: "⌘1–4").accessibilityHidden(true)
                Spacer()
                Text("\(filteredItems.count) 项")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)

            SnapAIFormDivider(inset: 0)

            if filteredItems.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(model.query.isEmpty ? "这个范围内暂无可用项目" : "没有找到匹配项")
                        .font(SnapAIUI.Typography.sectionTitle)
                    if model.scope != .all {
                        Button("搜索全部命令") { model.scope = .all }
                    } else if !model.query.isEmpty {
                        Button("清除搜索") {
                            model.query = ""
                            searching = true
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, item in
                                paletteRow(item, isSelected: index == selectedIndex)
                                    .id(item.id)
                            }
                        }
                        .padding(8)
                    }
                    .snapAIScrollEdge()
                    .onChange(of: selectedIndex) {
                        scrollToSelection(with: proxy)
                    }
                    .onChange(of: model.scope) { scrollToSelection(with: proxy) }
                    .onChange(of: model.query) {
                        scrollToSelection(with: proxy)
                    }
                }
            }

            SnapAIFormDivider(inset: 0)

            HStack(spacing: 6) {
                if model.selectedItem != nil {
                    SnapAIKeycap(text: "↑↓")
                    Text("选择").padding(.trailing, 8)
                    SnapAIKeycap(text: "↩")
                    Text("执行")
                }
                Spacer()
                Button(action: onSearchHistory) {
                    HStack(spacing: 6) {
                        Label("搜索全部历史", systemImage: "clock.arrow.circlepath")
                        SnapAIKeycap(text: "⌘↩")
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("在全部历史记录中查找当前关键词（⌘↩）")
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(minWidth: 500, maxWidth: .infinity, minHeight: 340, maxHeight: .infinity)
        .snapAIFloatingPanelSurface()
    }

    private func paletteRow(_ item: CommandPaletteItem, isSelected: Bool) -> some View {
        Button {
            onRun(item)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .frame(width: 26, height: 26)
                    .background(
                        isSelected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if isSelected { Image(systemName: "return").foregroundStyle(.secondary).accessibilityHidden(true) }
                if let shortcutText = item.shortcutText, !shortcutText.isEmpty {
                    SnapAIKeycap(text: shortcutText)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .contentShape(Rectangle())
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.accentColor.opacity(0.16))
                } else if hoveredID == item.id {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SnapAIUI.Surface.control)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hoveredID = item.id }
            else if hoveredID == item.id { hoveredID = nil }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func scrollToSelection(with proxy: ScrollViewProxy) {
        guard filteredItems.indices.contains(selectedIndex) else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.08)) {
            proxy.scrollTo(filteredItems[selectedIndex].id, anchor: .center)
        }
    }
}
