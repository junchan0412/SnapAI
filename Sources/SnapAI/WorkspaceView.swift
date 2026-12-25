import SwiftUI
import SnapAILogic

struct WorkspaceView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var navigation: SettingsNavigationModel
    let input: QuickInputController
    let resume: ((ConversationSession) -> Void)?
    @State private var editorID = UUID()
    @State private var tab = 0
    @State private var showLibrary = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !settings.providers.contains(where: AIRequestRouter.isProviderRequestReady) {
                    HStack(spacing: 12) {
                        Image(systemName: "network").font(.title2).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("连接第一个模型").font(.headline)
                            Text("AI 动作需要模型。Apple、微软和谷歌翻译可在动作设置中单独启用。")
                                .foregroundStyle(SnapAIUI.Surface.caption)
                        }
                        Spacer()
                        Button("配置服务商") { navigation.openProvider() }
                            .buttonStyle(SnapAIPrimaryButtonStyle(compact: true))
                    }
                    .padding(16).snapAIGlassCard()
                }
                QuickInputView(model: input.model, embedded: true, onClose: {},
                               onCapture: input.captureScreen, onHeightChange: { _ in })
                    .id(editorID)
                    .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
                HStack {
                    Button { navigation.select(.context) } label: {
                        Label(settings.activeContextProfile?.name ?? "上下文中心", systemImage: "text.book.closed").lineLimit(1)
                    }.buttonStyle(.link)
                    Spacer()
                    Text("发送将开始新会话").font(.caption).foregroundStyle(.secondary)
                }
                WorkspaceActions(settings: settings, model: input.model) { navigation.select(.actions) }
                HStack(spacing: 12) {
                    Picker("记录范围", selection: $tab) {
                        Text("最近记录").tag(0)
                        Text("收藏").tag(1)
                        Text("会话").tag(2)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 232)
                    Spacer()
                    if tab == 2 {
                        Button("新建会话") { tab = 0; editorID = UUID() }.buttonStyle(.link)
                    } else if resume != nil {
                        Button { showLibrary = true } label: { Label("恢复会话", systemImage: "bubble.left.and.bubble.right") }
                            .buttonStyle(.borderless)
                    }
                    Button { navigation.select(.history) } label: { Label("全部记录", systemImage: "arrow.right") }
                        .buttonStyle(.borderless)
                }.padding(.top, 8)
                if tab == 2 {
                    ConversationLibraryView(settings: settings, embedded: true, restore: { resume?($0) })
                } else { recentRecords }
            }
            .padding(.horizontal, 28).padding(.vertical, 22)
        }
        .sheet(isPresented: $showLibrary) {
            ConversationLibraryView(settings: settings, restore: { resume?($0) })
        }
    }

    private var recentRecords: some View {
        let entries = Array(settings.history.lazy.filter { tab != 1 || $0.isFavorite }.prefix(6))
        return VStack(spacing: 0) {
            if entries.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: tab == 1 ? "star" : "clock.arrow.circlepath").font(.title)
                    Text(tab == 1 ? "还没有收藏" : "还没有历史记录").font(.headline)
                    Text(tab == 1 ? "在历史记录中点亮星标，就能在这里快速找到回答。" : "使用开启了历史保存的动作后，最近的问答会出现在这里。")
                        .foregroundStyle(SnapAIUI.Surface.caption)
                }.frame(maxWidth: .infinity).padding(32)
            }
            ForEach(entries) { entry in
                if entry.id != entries.first?.id { SnapAIFormDivider(inset: 16) }
                Button { navigation.openRecord(entry) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: entry.isFavorite ? "star.fill" : "text.bubble")
                            .foregroundStyle(entry.isFavorite ? Color.orange : Color.secondary).frame(width: 18)
                        Text(entry.displayActionName).font(.body.weight(.medium)).frame(width: 88, alignment: .leading)
                        Text(settings.historyContentStorage == .full ? entry.preview : "仅显示记录信息")
                            .foregroundStyle(SnapAIUI.Surface.caption).frame(maxWidth: .infinity, alignment: .leading)
                        Text(entry.model).font(.callout).foregroundStyle(SnapAIUI.Surface.caption).frame(maxWidth: 140, alignment: .trailing)
                        Text(entry.dateString).font(.callout).foregroundStyle(SnapAIUI.Surface.caption).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .lineLimit(1).padding(.horizontal, 16).padding(.vertical, 14).contentShape(Rectangle())
                }.buttonStyle(WorkspaceRowStyle()).help("查看记录，不会重新发送")
            }
        }.snapAIGlassCard()
    }
}

private struct WorkspaceActions: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: QuickInputModel
    let manage: () -> Void

    var body: some View {
        let counts = settings.actionUsageCounts
        let actions = settings.enabledActions.sorted {
            let left = settings.favoriteActionIDs.contains($0.id), right = settings.favoriteActionIDs.contains($1.id)
            return left != right ? left : counts[$0.name, default: 0] > counts[$1.name, default: 0]
        }
        HStack(spacing: 10) {
            ForEach(actions.prefix(5)) { action in
                let selected = model.currentAction?.id == action.id
                Button { model.actionID = action.id } label: {
                    HStack(spacing: 6) {
                        Image(systemName: action.icon.isEmpty ? "wand.and.stars" : action.icon)
                        Text(action.name).lineLimit(1)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .foregroundStyle(selected ? Color.accentColor : Color.primary)
                    .background(selected ? SnapAIUI.Surface.selected : SnapAIUI.Surface.control, in: Capsule())
                }
                .buttonStyle(.plain).help("切换到“\(action.name)”")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
            Button("管理动作", action: manage).buttonStyle(.link).fixedSize()
        }
    }
}

private struct WorkspaceRowStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? SnapAIUI.Surface.selected : hovering ? SnapAIUI.Surface.control : .clear,
                        in: RoundedRectangle(cornerRadius: 9))
            .onHover { hovering = $0 }
    }
}
