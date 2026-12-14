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

    var searchableKeywords: String {
        MarkdownExportSafety.keywords([
            keywords,
            CommandPaletteMatcher.shortcutSearchKeywords(shortcutText)
        ], maxLength: 1_600)
    }

    static func uniqued(_ items: [CommandPaletteItem]) -> [CommandPaletteItem] {
        let ids = CommandIdentifier.uniqued(items.map(\.id))
        return zip(items, ids).map { item, id in
            var copy = item
            copy.id = id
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
        self.items = CommandPaletteItem.uniqued(items)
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
            (item.title, item.subtitle, item.searchableKeywords)
        }
    }
}

@MainActor
final class CommandPaletteController: NSObject, NSWindowDelegate {
    private var panel: FloatingPanel?
    private var hostingView: NSHostingView<CommandPaletteView>?
    private let itemProvider: () -> [CommandPaletteItem]
    private let model = CommandPaletteModel()
    private var escMonitor: Any?

    init(itemProvider: @escaping () -> [CommandPaletteItem]) {
        self.itemProvider = itemProvider
        super.init()
    }

    func show() {
        model.query = ""
        model.scope = .all
        model.replaceItems(itemProvider())
        let view = CommandPaletteView(model: model, onClose: { [weak self] in self?.hide() },
                                      onRun: { [weak self] item in self?.run(item) })
        let panel: FloatingPanel
        if let existing = self.panel, let hostingView {
            panel = existing
            hostingView.rootView = view
        } else {
            let hosting = NSHostingView(rootView: view)
            hosting.safeAreaRegions = []
            panel = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: 580, height: 420))
            panel.minSize = NSSize(width: 500, height: 340)
            panel.contentView = hosting
            panel.delegate = self
            self.panel = panel
            self.hostingView = hosting
        }
        panel.title = "SnapAI 命令面板"
        panel.center()
        FloatingPanelPresentation.present(panel)
        NSApp.activate(ignoringOtherApps: true)
        installEscMonitor()
        DispatchQueue.main.async { [weak self] in
            guard let hosting = self?.hostingView else { return }
            if let textField = hosting.firstSubview(ofType: NSTextField.self) {
                hosting.window?.makeFirstResponder(textField)
            }
        }
    }

    private func run(_ item: CommandPaletteItem) {
        hide()
        item.perform()
    }

    func hide() {
        removeEscMonitor()
        model.replaceItems([])
        FloatingPanelPresentation.dismiss(panel)
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
    }

    private func installEscMonitor() {
        removeEscMonitor()
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            if let editor = self.panel?.firstResponder as? NSTextView, editor.hasMarkedText() {
                return event
            }
            if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
               let digit = Int(event.charactersIgnoringModifiers ?? ""), (1...CommandScope.allCases.count).contains(digit) {
                self.model.scope = CommandScope.allCases[digit - 1]
                return nil
            }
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

    private func removeEscMonitor() {
        if let m = escMonitor { NSEvent.removeMonitor(m); escMonitor = nil }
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
    let onRun: (CommandPaletteItem) -> Void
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
                HStack(spacing: 4) {
                    SnapAIKeycap(text: "↑↓")
                    Text("选择").padding(.trailing, 8)
                }
                HStack(spacing: 4) {
                    SnapAIKeycap(text: "↩")
                    Text("执行")
                }
                Spacer()
                SnapAIKeycap(text: "⌘1–4")
                Text("切换范围")
            }
            .font(.system(size: 11))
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
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.system(size: 11))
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
                        .fill(Color.accentColor.opacity(0.13))
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func scrollToSelection(with proxy: ScrollViewProxy) {
        guard filteredItems.indices.contains(selectedIndex) else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.08)) {
            proxy.scrollTo(filteredItems[selectedIndex].id, anchor: .center)
        }
    }
}
