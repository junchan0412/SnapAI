import AppKit
import SnapAILogic
import SwiftUI
import UniformTypeIdentifiers

struct ProviderSettingsSection: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var navigation: SettingsNavigationModel
    @ObservedObject var ui: AISettingsUI
    @ObservedObject var modelLoader: ModelLoader
    @ObservedObject var tester: ConnectionTester
    let onChange: () -> Void
    let commit: () -> Void
    let applyCommit: (SettingsCommitPolicy) -> Void

    private enum ListFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case enabled = "已启用"
        case attention = "待完善"
        var id: String { rawValue }
    }

    private enum EditorFocus: Hashable {
        case apiKey
        case baseURL
        case providerName
    }

    private struct ModelSelection: Identifiable {
        let providerID: String
        let entry: AIModelEntry
        var id: String { providerID + "::" + entry.id }
    }

    @State private var searchText = ""
    @State private var listFilter: ListFilter = .all
    @State private var enabledModelSearchText = ""
    @State private var showPresetStore = false
    @State private var showIconLibrary = false
    @State private var showAdvancedParams = false
    @State private var isAPIKeyVisible = false
    @State private var catalogProviderID: String?
    @State private var iconProvider: AIProvider?
    @State private var pendingDeleteProvider: AIProvider?
    @State private var editingModel: ModelSelection?
    @State private var dropTargetProviderID: String?
    @State private var selectedTestModels: [String: String] = [:]
    @State private var checkingModels = false
    @StateObject private var copyToast = SnapAITransientState<String>()
    @FocusState private var editorFocus: EditorFocus?

    private var selectedProvider: AIProvider? {
        if let id = navigation.selectedProviderID,
           let match = settings.providers.first(where: { $0.id == id }) {
            return match
        }
        return settings.activeProvider ?? settings.providers.first
    }

    private var filteredProviders: [AIProvider] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return settings.providers.filter { provider in
            switch listFilter {
            case .all: break
            case .enabled: guard provider.isEnabled else { return false }
            case .attention:
                guard provider.isEnabled && !AIRequestRouter.isProviderRequestReady(provider) else { return false }
            }
            guard !trimmed.isEmpty else { return true }
            let host = provider.displayHost ?? ""
            let models = provider.models.map(\.name).joined(separator: " ")
            let haystack = "\(provider.name) \(host) \(provider.apiProtocol.rawValue) \(models)".lowercased()
            return trimmed.split(whereSeparator: \.isWhitespace).allSatisfy { haystack.contains($0) }
        }
    }

    private var canReorderList: Bool {
        listFilter == .all && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var readyProviderCount: Int {
        settings.providers.filter(AIRequestRouter.isProviderRequestReady).count
    }

    private var attentionProviderCount: Int {
        settings.providers.filter { $0.isEnabled && !AIRequestRouter.isProviderRequestReady($0) }.count
    }

    var body: some View {
        GeometryReader { geometry in
            let masterWidth = min(280, max(236, geometry.size.width * 0.34))
            HStack(spacing: 0) {
                masterPane
                    .frame(width: masterWidth)

                Rectangle()
                    .fill(SnapAIUI.Surface.divider)
                    .frame(width: 0.75)

                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { syncSelection() }
        .onChange(of: settings.providers.map(\.id)) { syncSelection() }
        .onChange(of: navigation.selectedProviderID) {
            isAPIKeyVisible = false
            enabledModelSearchText = ""
            ui.newModelName = ""
        }
        .confirmationDialog("检查模型访问权限", isPresented: $checkingModels, titleVisibility: .visible) {
            if let provider = selectedProvider {
                Button("检查已启用模型（\(provider.enabledModelNames.count) 个）") {
                    tester.verifyModels(providerID: provider.id, names: provider.enabledModelNames,
                                        settings: settings, onChange: commit)
                }
                Button("检查整个目录（\(provider.models.count) 个）") {
                    tester.verifyModels(providerID: provider.id, names: provider.models.map(\.name),
                                        settings: settings, onChange: commit)
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("先读取服务商模型目录，再逐个发送极小的 hi 请求，可能产生费用。不发送草稿或历史。")
        }
        .sheet(isPresented: $showPresetStore) {
            ProviderPresetStoreSheet(settings: settings) { preset in
                addProviderFromPreset(preset)
            }
        }
        .sheet(isPresented: $showIconLibrary) {
            ProviderIconPicker(provider: nil, settings: settings, commit: commit)
        }
        .sheet(item: $iconProvider) { provider in
            ProviderIconPicker(provider: provider, settings: settings, commit: commit)
        }
        .sheet(isPresented: Binding(
            get: { catalogProviderID != nil },
            set: { if !$0 { catalogProviderID = nil } }
        )) {
            if let pid = catalogProviderID {
                ProviderModelCatalogSheet(
                    providerID: pid,
                    settings: settings,
                    modelLoader: modelLoader,
                    tester: tester,
                    onChange: onChange,
                    commit: commit
                ) { entry in
                    editingModel = ModelSelection(providerID: pid, entry: entry)
                }
            }
        }
        .sheet(item: $editingModel) { selection in
            if let provider = settings.providers.first(where: { $0.id == selection.providerID }) {
                ModelMetadataEditor(provider: provider, entry: selection.entry, onSave: { metadata in
                    guard SettingsPageBinding.setModelValue(settings,
                                                             providerID: provider.id,
                                                             modelName: selection.entry.name,
                                                             keyPath: \.metadata,
                                                             to: metadata) else { return }
                    commit()
                }, onSaveVerificationNote: { note in
                    _ = SettingsPageBinding.setModelValue(settings, providerID: provider.id,
                                                         modelName: selection.entry.name,
                                                         keyPath: \.verificationNote, to: note)
                    commit()
                })
            }
        }
        .confirmationDialog(
            "删除服务商「\(pendingDeleteProvider?.name ?? "")」",
            isPresented: Binding(get: { pendingDeleteProvider != nil },
                                 set: { if !$0 { pendingDeleteProvider = nil } }),
            titleVisibility: .visible,
            presenting: pendingDeleteProvider
        ) { provider in
            Button("删除", role: .destructive) { deleteProvider(provider.id) }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("将同时清除该服务商保存在本机加密存储中的 API Key 与敏感请求头，此操作不可撤销。")
        }
    }

    // MARK: - 左侧服务商列表栏

    private var masterPane: some View {
        VStack(spacing: 0) {
            providerSummaryCard
            SnapAIFormDivider(inset: 0)
            masterSearchAndFilter
            SnapAIFormDivider(inset: 0)

            if settings.providers.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "network")
                        .font(.system(size: 22, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("暂无服务商")
                        .font(SnapAIUI.Typography.bodyText.weight(.medium))
                        .foregroundStyle(.secondary)
                    Button {
                        showPresetStore = true
                    } label: {
                        Label("从预设添加", systemImage: "plus")
                    }
                    .buttonStyle(SnapAIPrimaryButtonStyle(compact: true))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(16)
            } else if filteredProviders.isEmpty {
                VStack(spacing: 8) {
                    Text("没有匹配的服务商")
                        .font(SnapAIUI.Typography.metaText)
                        .foregroundStyle(.secondary)
                    Button("显示全部") {
                        searchText = ""
                        listFilter = .all
                    }
                    .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(16)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filteredProviders) { provider in
                            masterProviderRow(provider)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .snapAIScrollEdge()
            }

            SnapAIFormDivider(inset: 0)
            masterFooterBar
        }
        .background(Color.primary.opacity(0.015))
    }

    private var providerSummaryCard: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("服务商")
                        .font(SnapAIUI.Typography.sectionTitle)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Text("\(readyProviderCount)/\(settings.providers.count)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(readyProviderCount == settings.providers.count && !settings.providers.isEmpty
                                         ? SnapAIUI.StatusColor.success : SnapAIUI.StatusColor.warning)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background((readyProviderCount == settings.providers.count && !settings.providers.isEmpty
                                     ? SnapAIUI.StatusColor.success : SnapAIUI.StatusColor.warning).opacity(0.12),
                                    in: Capsule())
                        .fixedSize(horizontal: true, vertical: false)
                }
                Text(canReorderList ? "拖动调整自动回退优先级" : "筛选中暂停拖拽排序")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                if tester.isTestingAny {
                    tester.cancelAll()
                } else {
                    tester.testAllEnabled(settings: settings)
                }
            } label: {
                if tester.isTestingAny {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "bolt.horizontal.circle")
                }
            }
            .buttonStyle(SnapAIIconButtonStyle(size: 26))
            .help(tester.isTestingAny ? "停止全部连通性检测" : "一键检测所有已启用服务商的连通性")
            .accessibilityLabel(tester.isTestingAny ? "停止全部连通性检测" : "一键检测所有已启用服务商")
            .disabled(settings.providers.filter(\.isEnabled).isEmpty)

            Button {
                showIconLibrary = true
            } label: {
                Image(systemName: "square.grid.2x2")
            }
            .buttonStyle(SnapAIIconButtonStyle(size: 26))
            .help("管理本机图标库")
            .accessibilityLabel("管理图标库")

            Button {
                showPresetStore = true
            } label: {
                Image(systemName: "plus")
            }
            .buttonStyle(SnapAIPrimaryButtonStyle(compact: true))
            .help("从预设商店添加新服务商")
            .accessibilityLabel("添加服务商")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var masterSearchAndFilter: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField("搜索服务商、域名或模型…", text: $searchText)
                    .accessibilityLabel("搜索服务商、域名或模型")
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索")
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .snapAIGlassField(radius: 7)

            HStack(spacing: 5) {
                ForEach(ListFilter.allCases) { item in
                    let label = item == .attention && attentionProviderCount > 0
                        ? "\(item.rawValue) (\(attentionProviderCount))"
                        : item.rawValue
                    Button(label) { listFilter = item }
                        .buttonStyle(SnapAIChipButtonStyle(active: listFilter == item))
                        .controlSize(.small)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func masterProviderRow(_ provider: AIProvider) -> some View {
        let isSelected = selectedProvider?.id == provider.id
        let isDefault = settings.activeProviderID == provider.id && provider.isEnabled
        let readiness = AIRequestRouter.providerReadiness(provider)

        return HStack(spacing: 6) {
            if canReorderList {
                SettingsDragHandle(name: provider.name, id: provider.id, contentType: .snapAISettingsProvider)
                    .frame(width: 16, height: 28)
                    .opacity(0.65)
            }

            Button {
                navigation.selectedProviderID = provider.id
            } label: {
                HStack(spacing: 9) {
                    ProviderIconView(provider: provider,
                                     size: 28,
                                     allowsWebsiteRequest: !settings.prefersLocalModelRoutes)

                    VStack(alignment: .leading, spacing: 2.5) {
                        HStack(spacing: 5) {
                            Text(provider.name.isEmpty ? "未命名服务商" : provider.name)
                                .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(provider.isEnabled ? .primary : .secondary)
                                .lineLimit(1)
                            if isDefault {
                                Text("默认")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                            }
                        }

                        HStack(spacing: 4) {
                            if tester.isTesting(provider.id) {
                                ProgressView().controlSize(.mini).scaleEffect(0.65)
                                Text("测活中…")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            } else {
                                Circle()
                                    .fill(statusDotColor(provider, readiness: readiness))
                                    .frame(width: 5.5, height: 5.5)
                                Text(compactStatusText(provider, readiness: readiness))
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(statusTextColor(provider, readiness: readiness))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                    }
                    Spacer(minLength: 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("选择服务商 \(provider.name)")
            .accessibilityAddTraits(isSelected ? .isSelected : [])

            Toggle("", isOn: bindingForProvider(provider.id, \.isEnabled))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityLabel("启用服务商 \(provider.name)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? SnapAIUI.Surface.selected : .clear)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.32) : .clear, lineWidth: 0.9)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .modifier(SettingsReorderDropModifier(
            id: provider.id,
            items: $settings.providers,
            contentType: .snapAISettingsProvider,
            dropTargetID: $dropTargetProviderID,
            commit: commit
        ))
        .contextMenu {
            if provider.isEnabled, let firstModel = provider.enabledModelNames.first {
                Button("设为默认服务商") {
                    settings.activate(providerID: provider.id, model: firstModel, recordManualPreference: true)
                    onChange()
                }
            }
            Button("测试连接") {
                navigation.selectedProviderID = provider.id
                tester.test(providerID: provider.id, model: selectedTestModels[provider.id], settings: settings)
            }
            Button("克隆服务商") {
                duplicateProvider(provider)
            }
            Button("更换图标…") {
                iconProvider = provider
            }
            Divider()
            Button(provider.isEnabled ? "停用" : "启用") {
                guard SettingsPageBinding.setProviderValue(settings, providerID: provider.id, keyPath: \.isEnabled, to: !provider.isEnabled) else { return }
                commit()
            }
            Button("删除服务商…", role: .destructive) {
                pendingDeleteProvider = provider
            }
            .disabled(settings.providers.count <= 1)
        }
    }

    private var masterFooterBar: some View {
        Button {
            showPresetStore = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(Color.accentColor)
                Text("添加服务商…")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Text("\(settings.providers.count)/\(AppSettings.importedProviderLimit)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(settings.providers.count >= AppSettings.importedProviderLimit)
    }

    // MARK: - 右侧详情工作区

    @ViewBuilder
    private var detailPane: some View {
        if let provider = selectedProvider {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    detailHeroCard(provider)
                    detailDiagnosticBanner(provider)
                    detailConnectionCard(provider)
                    detailEnabledModelsCard(provider)
                    detailAdvancedCard(provider)
                    detailFooterRow(provider)
                }
                .padding(SnapAIUI.edgePadding)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .snapAIScrollEdge()
            .overlay(alignment: .bottomTrailing) {
                if let toast = copyToast.value {
                    Label(toast, systemImage: "checkmark.circle.fill")
                        .font(SnapAIUI.Typography.metaText.weight(.medium))
                        .foregroundStyle(SnapAIUI.StatusColor.success)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .snapAIGlassCard(radius: 8)
                        .padding(16)
                        .transition(.opacity)
                }
            }
        } else {
            emptyDetailOnboardingView
        }
    }

    private var emptyDetailOnboardingView: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Label("配置你的第一个 AI 服务商", systemImage: "network")
                    .font(SnapAIUI.Typography.windowTitle)
                Text("支持 OpenAI 兼容、Anthropic 原生、Google Gemini 原生以及 Ollama / LM Studio / Apple 本机模型。")
                    .font(SnapAIUI.Typography.bodyText)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                ForEach([AIProvider.Preset.openAI, .anthropic, .gemini, .deepseek, .ollama]) { preset in
                    let desc = ProviderCatalog.descriptor(for: preset)
                    Button {
                        addProviderFromPreset(preset)
                    } label: {
                        VStack(spacing: 8) {
                            ProviderBrandBadgeView(descriptor: desc, size: 34)
                            Text(desc.title)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .padding(.horizontal, 8)
                        .snapAIGlassCard(radius: 10)
                    }
                    .buttonStyle(.plain)
                }
            }

            Button {
                showPresetStore = true
            } label: {
                Label("浏览全部 16 个服务商预设…", systemImage: "square.grid.2x2")
            }
            .buttonStyle(SnapAIPrimaryButtonStyle())
        }
        .padding(28)
        .frame(maxWidth: 640, maxHeight: .infinity, alignment: .center)
    }

    private func detailHeroCard(_ provider: AIProvider) -> some View {
        let readiness = AIRequestRouter.providerReadiness(provider)
        let isDefault = settings.activeProviderID == provider.id && provider.isEnabled
        let descriptor = ProviderCatalog.descriptor(for: provider)

        return HStack(alignment: .center, spacing: 14) {
            Button {
                iconProvider = provider
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    ProviderIconView(provider: provider,
                                     size: 42,
                                     allowsWebsiteRequest: !settings.prefersLocalModelRoutes)
                    Image(systemName: "pencil.circle.fill")
                        .font(.system(size: 13))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .offset(x: 3, y: 3)
                }
            }
            .buttonStyle(.plain)
            .help("点击更换服务商图标或网站 favicon")
            .accessibilityLabel("更换 \(provider.name) 的图标")

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    TextField("服务商名称", text: bindingForProvider(provider.id, \.name, policy: .deferredSave), onCommit: commit)
                        .textFieldStyle(.plain)
                        .font(.system(size: 16, weight: .semibold))
                        .focused($editorFocus, equals: .providerName)
                        .fixedSize(horizontal: true, vertical: false)
                        .frame(minWidth: 72, maxWidth: 220, alignment: .leading)
                        .accessibilityLabel("服务商名称")

                    if isDefault {
                        SnapAISemanticPill(title: "当前默认", systemImage: "star.fill", tone: .info)
                    }
                    SnapAISemanticPill(
                        title: provider.protocolDisplayBadge,
                        systemImage: provider.isAppleOnDevice ? "apple.logo" : "arrow.left.arrow.right",
                        tone: .neutral
                    )
                }

                HStack(spacing: 6) {
                    Circle()
                        .fill(statusDotColor(provider, readiness: readiness))
                        .frame(width: 6.5, height: 6.5)
                    Text(detailedHeroStatusText(provider, readiness: readiness))
                        .font(SnapAIUI.Typography.metaText)
                        .foregroundStyle(statusTextColor(provider, readiness: readiness))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    if let host = provider.displayHost, !provider.isAppleOnDevice {
                        Text("·").foregroundStyle(.tertiary)
                        Text(host)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 8) {
                Toggle("启用", isOn: bindingForProvider(provider.id, \.isEnabled))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .accessibilityLabel("启用服务商 \(provider.name)")

                Menu {
                    if provider.isEnabled, let firstModel = provider.enabledModelNames.first, !isDefault {
                        Button("设为默认服务商", systemImage: "star") {
                            settings.activate(providerID: provider.id, model: firstModel, recordManualPreference: true)
                            onChange()
                        }
                    }
                    Button("克隆此服务商", systemImage: "doc.on.doc") {
                        duplicateProvider(provider)
                    }
                    .disabled(settings.providers.count >= AppSettings.importedProviderLimit)
                    Button("更换图标…", systemImage: "photo") {
                        iconProvider = provider
                    }
                    if let keyURLString = descriptor?.apiKeyHelpURL, let url = URL(string: keyURLString) {
                        Divider()
                        Button("前往官网获取 API Key ↗", systemImage: "key") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Divider()
                    Button("删除服务商…", systemImage: "trash", role: .destructive) {
                        pendingDeleteProvider = provider
                    }
                    .disabled(settings.providers.count <= 1)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 15))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("更多服务商操作")
            }
        }
        .padding(14)
        .snapAIGlassCard(radius: 12)
    }

    @ViewBuilder
    private func detailDiagnosticBanner(_ provider: AIProvider) -> some View {
        let readiness = AIRequestRouter.providerReadiness(provider)
        if case .failure(let error) = tester.results[provider.id] {
            let diagnostic = ProviderConnectionErrorDiagnostic.classify(error, provider: provider)
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "xmark.octagon.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(SnapAIUI.StatusColor.error)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(diagnostic.categoryTitle)
                        .font(SnapAIUI.Typography.bodyText.weight(.semibold))
                        .foregroundStyle(SnapAIUI.StatusColor.error)
                    Text(diagnostic.suggestion)
                        .font(SnapAIUI.Typography.metaText)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(diagnostic.sanitizedDetail)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 8)
                Button("重试") {
                    tester.test(providerID: provider.id, model: selectedTestModels[provider.id], settings: settings)
                }
                .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
            }
            .padding(12)
            .background(SnapAIUI.StatusColor.error.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(SnapAIUI.StatusColor.error.opacity(0.24), lineWidth: 0.75)
            }
        } else if provider.isEnabled && !readiness.isReady {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(SnapAIUI.StatusColor.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text(readiness.displayText)
                        .font(SnapAIUI.Typography.bodyText.weight(.semibold))
                        .foregroundStyle(SnapAIUI.StatusColor.warning)
                    Text(AIRequestRouter.providerRecoverySuggestion(provider))
                        .font(SnapAIUI.Typography.metaText)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if readiness == .missingAPIKey {
                    Button("填写密钥") { editorFocus = .apiKey }
                        .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                } else if readiness == .invalidBaseURL || readiness == .remoteHTTP {
                    Button("检查端点") { editorFocus = .baseURL }
                        .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                } else if readiness == .noEnabledModels && !provider.isAppleOnDevice {
                    Button(provider.models.isEmpty ? "拉取模型" : "挑选模型") {
                        if provider.models.isEmpty {
                            fetchModels(for: provider)
                        } else {
                            catalogProviderID = provider.id
                        }
                    }
                    .buttonStyle(SnapAIPrimaryButtonStyle(compact: true))
                }
            }
            .padding(12)
            .background(SnapAIUI.StatusColor.warning.opacity(0.09),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(SnapAIUI.StatusColor.warning.opacity(0.24), lineWidth: 0.75)
            }
        }
    }

    private func detailConnectionCard(_ provider: AIProvider) -> some View {
        let preview = AIClient.resolvedEndpointPreview(for: provider, model: selectedTestModels[provider.id])
        let descriptor = ProviderCatalog.descriptor(for: provider)

        return SnapAISectionGroup("连接配置", subtitle: provider.isAppleOnDevice ? "由当前 macOS 系统端侧模型提供支持" : "协议、密钥、端点、UA 与连通性测试") {
            EmptyView()
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if !provider.isAppleOnDevice {
                    // 协议选择
                    HStack(alignment: .center, spacing: 12) {
                        Text("接口协议")
                            .font(SnapAIUI.Typography.bodyText.weight(.medium))
                            .frame(width: 78, alignment: .leading)
                        Picker("", selection: Binding(
                            get: { SettingsPageBinding.providerValue(settings, providerID: provider.id, keyPath: \.apiProtocol) },
                            set: { newProto in
                                guard SettingsPageBinding.setProviderValue(settings, providerID: provider.id, keyPath: \.apiProtocol, to: newProto) else { return }
                                tester.clearResult(for: provider.id)
                                commit()
                            }
                        )) {
                            ForEach(APIProtocol.allCases) { proto in
                                Text(proto.rawValue).tag(proto)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .accessibilityLabel("接口协议")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)

                    if provider.apiProtocol == .openAI {
                        SnapAIFormDivider()

                        HStack(alignment: .center, spacing: 12) {
                            Text("接口模式")
                                .font(SnapAIUI.Typography.bodyText.weight(.medium))
                                .frame(width: 78, alignment: .leading)
                            Picker("", selection: Binding(
                                get: { SettingsPageBinding.providerValue(settings, providerID: provider.id, keyPath: \.openAIAPIMode) },
                                set: { newMode in
                                    guard SettingsPageBinding.setProviderValue(settings, providerID: provider.id, keyPath: \.openAIAPIMode, to: newMode) else { return }
                                    tester.clearResult(for: provider.id)
                                    commit()
                                }
                            )) {
                                ForEach(OpenAIAPIMode.allCases) { mode in
                                    Text(mode.displayName).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .frame(maxWidth: 260)
                            .accessibilityLabel("OpenAI 接口模式")

                            Text(provider.openAIAPIMode.endpointPath)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }

                    SnapAIFormDivider()

                    // API Key 行
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 12) {
                            Text("API Key")
                                .font(SnapAIUI.Typography.bodyText.weight(.medium))
                                .frame(width: 78, alignment: .leading)

                            HStack(spacing: 6) {
                                Group {
                                    if isAPIKeyVisible {
                                        TextField(
                                            provider.requiresAPIKey ? provider.apiProtocol.defaultAPIKeyPlaceholder : "本机服务可留空免密",
                                            text: apiKeyBinding(for: provider.id),
                                            onCommit: commit
                                        )
                                    } else {
                                        SecureField(
                                            provider.requiresAPIKey ? provider.apiProtocol.defaultAPIKeyPlaceholder : "本机服务可留空免密",
                                            text: apiKeyBinding(for: provider.id),
                                            onCommit: commit
                                        )
                                    }
                                }
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5, design: .monospaced))
                                .focused($editorFocus, equals: .apiKey)
                                .accessibilityLabel("API Key")

                                if !provider.apiKey.isEmpty {
                                    Button {
                                        isAPIKeyVisible.toggle()
                                    } label: {
                                        Image(systemName: isAPIKeyVisible ? "eye.slash" : "eye")
                                            .font(.system(size: 12))
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .help(isAPIKeyVisible ? "隐藏 API Key" : "显示 API Key")
                                    .accessibilityLabel(isAPIKeyVisible ? "隐藏 API Key" : "显示 API Key")

                                    Button {
                                        guard SettingsPageBinding.setProviderValue(settings, providerID: provider.id, keyPath: \.apiKey, to: "") else { return }
                                        tester.clearResult(for: provider.id)
                                        commit()
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("清空 API Key")
                                    .accessibilityLabel("清空 API Key")
                                } else {
                                    Button {
                                        if let pasted = NSPasteboard.general.string(forType: .string)?
                                            .trimmingCharacters(in: .whitespacesAndNewlines),
                                           !pasted.isEmpty {
                                            guard SettingsPageBinding.setProviderValue(settings, providerID: provider.id, keyPath: \.apiKey, to: pasted) else { return }
                                            tester.clearResult(for: provider.id)
                                            commit()
                                        }
                                    } label: {
                                        Label("粘贴", systemImage: "doc.on.clipboard")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    .buttonStyle(.plain)
                                    .help("从剪贴板粘贴 API Key")
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .snapAIGlassField(radius: 7)
                        }

                        HStack(spacing: 6) {
                            Spacer().frame(width: 84)
                            Image(systemName: "lock.shield")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            Text(provider.requiresAPIKey
                                 ? "本机 AES-GCM 加密保存，不进入导出与同步"
                                 : "本机回环默认免密，若启用鉴权可在此填写")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let keyURLString = descriptor?.apiKeyHelpURL, let url = URL(string: keyURLString) {
                                Button("获取 API Key ↗") {
                                    NSWorkspace.shared.open(url)
                                }
                                .buttonStyle(.link)
                                .font(.system(size: 11, weight: .medium))
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)

                    SnapAIFormDivider()

                    // API 端点行 + 实时最终请求 URL 预览
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 12) {
                            Text("API 端点")
                                .font(SnapAIUI.Typography.bodyText.weight(.medium))
                                .frame(width: 78, alignment: .leading)

                            HStack(spacing: 6) {
                                TextField(provider.apiProtocol.defaultBaseURLPlaceholder,
                                          text: baseURLBinding(for: provider.id),
                                          onCommit: commit)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5, design: .monospaced))
                                    .focused($editorFocus, equals: .baseURL)
                                    .accessibilityLabel("API 端点")

                                if let defaultURL = descriptor?.baseURL,
                                   !defaultURL.isEmpty,
                                   provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines) != defaultURL {
                                    Button("恢复预设") {
                                        guard SettingsPageBinding.setProviderValue(settings, providerID: provider.id, keyPath: \.baseURL, to: defaultURL) else { return }
                                        SettingsPageBinding.setProviderValue(settings, providerID: provider.id, keyPath: \.preserveExactBaseURL, to: false)
                                        tester.clearResult(for: provider.id)
                                        commit()
                                    }
                                    .buttonStyle(.link)
                                    .font(.system(size: 11))
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .snapAIGlassField(radius: 7)

                            Toggle("保持原路径", isOn: Binding(
                                get: { SettingsPageBinding.providerValue(settings, providerID: provider.id, keyPath: \.preserveExactBaseURL) },
                                set: { newValue in
                                    guard SettingsPageBinding.setProviderValue(settings, providerID: provider.id, keyPath: \.preserveExactBaseURL, to: newValue) else { return }
                                    tester.clearResult(for: provider.id)
                                    commit()
                                }
                            ))
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                            .font(.system(size: 11))
                            .fixedSize()
                            .help("关闭时自动补全 /v1（Gemini 为 /v1beta）；开启或在地址末尾加 # 可原样保留自定义路径")
                        }

                        // 实时最终 URL 完整预览
                        HStack(alignment: .center, spacing: 6) {
                            Spacer().frame(width: 84)
                            if preview.isValid {
                                Circle()
                                    .fill(SnapAIUI.StatusColor.success)
                                    .frame(width: 5.5, height: 5.5)
                                Text("实际请求：\(preview.chatEndpointURL)")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                                Button {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(preview.chatEndpointURL, forType: .string)
                                    copyToast.show("已复制请求地址", autoDismiss: 2.0)
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("复制最终请求地址")
                                .accessibilityLabel("复制最终请求地址")
                            } else if let msg = preview.validationMessage {
                                Circle()
                                    .fill(SnapAIUI.StatusColor.warning)
                                    .frame(width: 5.5, height: 5.5)
                                Text(msg)
                                    .font(.system(size: 11))
                                    .foregroundStyle(SnapAIUI.StatusColor.warning)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)

                    SnapAIFormDivider()
                    providerUserAgentSection(provider)
                    SnapAIFormDivider()
                }

                // 连通性检测行
                connectionTestRow(provider)
                let validChecks = provider.models.compactMap { entry in
                    entry.verification.flatMap { $0.isCurrent(for: provider) ? $0 : nil }
                }
                Text("配置检查：密钥\(provider.requiresAPIKey ? (provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "缺失" : "已填写，非鉴权结果") : "非必需") · 端点\(preview.isValid ? "格式有效" : "格式无效") · 启用 \(provider.enabledModelNames.count) 个模型 · 当前配置已验证 \(validChecks.count)/\(provider.models.count) 个，拒绝 \(validChecks.filter { $0.status == .denied }.count) 个")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, 14).padding(.bottom, 11)
                if let summary = tester.catalogSummary(for: provider) {
                    Text(summary).font(.caption)
                        .foregroundStyle(.secondary).padding(.horizontal, 14).padding(.bottom, 11)
                }
            }
        }
    }

    private func connectionTestRow(_ provider: AIProvider) -> some View {
        let models = ProviderModelCatalog.enabledFirst(provider.models)
        let selectedTestModel = selectedTestModels[provider.id]
        let activeTestLabel: String = {
            if provider.isAppleOnDevice { return AppleOnDeviceModel.modelName }
            if let chosen = selectedTestModel, !chosen.isEmpty { return chosen }
            if let first = provider.enabledModelNames.first { return first }
            return "自动探测端点 (/models)"
        }()
        let canTest = !tester.isTesting(provider.id)
            && (provider.isAppleOnDevice || !provider.requiresAPIKey || !provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

        return HStack(spacing: 10) {
            Text("连通性")
                .font(SnapAIUI.Typography.bodyText.weight(.medium))
                .frame(width: 78, alignment: .leading)

            if !provider.isAppleOnDevice {
                Menu {
                    Button {
                        selectedTestModels[provider.id] = nil
                    } label: {
                        if selectedTestModel == nil {
                            Label(provider.enabledModelNames.first.map { "自动（\($0)）" } ?? "自动探测端点 (/models)", systemImage: "checkmark")
                        } else {
                            Text(provider.enabledModelNames.first.map { "自动（\($0)）" } ?? "自动探测端点 (/models)")
                        }
                    }
                    if !models.isEmpty {
                        Divider()
                        ForEach(models) { entry in
                            let title = entry.enabled ? entry.name : "\(entry.name)（未启用）"
                            Button {
                                selectedTestModels[provider.id] = entry.name
                            } label: {
                                if selectedTestModel == entry.name {
                                    Label(title, systemImage: "checkmark")
                                } else {
                                    Text(title)
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "cpu")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                        Text(activeTestLabel)
                            .font(.system(size: 11.5, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 180, alignment: .leading)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                .help("选择用于连通性测试的模型；尚未启用模型时将自动检测 /models 验证密钥")
            }

            if tester.isTesting(provider.id) {
                Button {
                    tester.cancel(providerID: provider.id)
                } label: {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("取消测试")
                    }
                }
                .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
            } else {
                Button {
                    tester.test(providerID: provider.id, model: selectedTestModels[provider.id], settings: settings)
                } label: {
                    Label("测试连接", systemImage: "bolt.horizontal")
                }
                .buttonStyle(SnapAIPrimaryButtonStyle(compact: true))
                .disabled(!canTest)
            }

            if case .success(let outcome) = tester.results[provider.id] {
                Label(outcome.summaryText, systemImage: "checkmark.circle.fill")
                    .font(SnapAIUI.Typography.metaText.weight(.medium))
                    .foregroundStyle(SnapAIUI.StatusColor.success)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Button("检查模型权限") { checkingModels = true }
                .disabled(tester.isTesting(provider.id) || provider.models.isEmpty || !canTest)
                .help("逐模型检查调用权限，不把 /models 连通当成模型可用")

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    // MARK: - 已启用模型区域（Cherry Studio 风格：清爽精选 + 目录管理弹窗）

    private func detailEnabledModelsCard(_ provider: AIProvider) -> some View {
        let enabledEntries = provider.models.filter(\.enabled)
        let query = enabledModelSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let visibleEnabled = query.isEmpty
            ? enabledEntries
            : enabledEntries.filter { $0.name.lowercased().contains(query) }
        let recommendedToEnable = ProviderModelCatalog.recommendedModels(from: provider.models.map(\.name), provider: provider)
            .filter { name in provider.models.first(where: { $0.name == name })?.enabled == false }

        return SnapAISectionGroup(
            "已启用模型",
            subtitle: "\(enabledEntries.count) 个已启用 · 目录共 \(provider.models.count) 个"
        ) {
            HStack(spacing: 8) {
                if !provider.isAppleOnDevice {
                    Button {
                        if modelLoader.isLoading(provider.id) {
                            modelLoader.cancel(for: provider.id)
                        } else {
                            fetchModels(for: provider)
                        }
                    } label: {
                        if modelLoader.isLoading(provider.id) {
                            HStack(spacing: 5) {
                                ProgressView().controlSize(.mini)
                                Text("拉取中")
                            }
                        } else {
                            Label("拉取模型", systemImage: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                    .disabled(!modelLoader.isLoading(provider.id) && provider.requiresAPIKey && provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Button {
                        catalogProviderID = provider.id
                    } label: {
                        Label("管理目录 (\(provider.models.count))", systemImage: "list.bullet.rectangle")
                    }
                    .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                }
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                if let err = modelLoader.errors[provider.id] {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(SnapAIUI.StatusColor.error)
                        Text(err)
                            .font(SnapAIUI.Typography.metaText)
                            .foregroundStyle(SnapAIUI.StatusColor.error)
                            .lineLimit(2)
                        Spacer()
                        Button("关闭") { modelLoader.clearError(for: provider.id) }
                            .buttonStyle(.plain)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(SnapAIUI.StatusColor.error.opacity(0.06))
                    SnapAIFormDivider(inset: 0)
                }

                if enabledEntries.count > 5 {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                        TextField("筛选已启用模型…", text: $enabledModelSearchText)
                            .accessibilityLabel("筛选已启用模型")
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                        if !enabledModelSearchText.isEmpty {
                            Button { enabledModelSearchText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("清除已启用模型筛选")
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    SnapAIFormDivider(inset: 0)
                }

                if enabledEntries.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        if provider.models.isEmpty {
                            Text("尚未配置模型。点击右上角「拉取模型」自动获取，或在下方手动输入模型 ID。")
                                .font(SnapAIUI.Typography.metaText)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("目录中已拉取 \(provider.models.count) 个模型，但尚未启用任何模型。")
                                .font(SnapAIUI.Typography.metaText)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                if !recommendedToEnable.isEmpty {
                                    Button {
                                        enableModels(recommendedToEnable, in: provider.id)
                                    } label: {
                                        Label("一键启用推荐 (\(recommendedToEnable.count))", systemImage: "sparkles")
                                    }
                                    .buttonStyle(SnapAIPrimaryButtonStyle(compact: true))
                                    .help(recommendedToEnable.joined(separator: "、"))
                                }
                                Button("打开模型目录挑选…") {
                                    catalogProviderID = provider.id
                                }
                                .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                            }
                        }
                    }
                    .padding(14)
                } else if visibleEnabled.isEmpty {
                    Text("没有匹配「\(enabledModelSearchText)」的已启用模型")
                        .font(SnapAIUI.Typography.metaText)
                        .foregroundStyle(.secondary)
                        .padding(14)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(visibleEnabled.enumerated()), id: \.element.id) { idx, entry in
                            enabledModelRow(provider, entry: entry)
                            if idx < visibleEnabled.count - 1 {
                                SnapAIFormDivider(inset: 14)
                            }
                        }
                    }
                }

                if !provider.isAppleOnDevice {
                    SnapAIFormDivider(inset: 0)
                    HStack(spacing: 8) {
                        TextField("快速添加模型 ID（回车立即启用）", text: $ui.newModelName, onCommit: {
                            addModel(to: provider.id)
                        })
                        .accessibilityLabel("快速添加模型 ID")
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .font(.system(size: 12, design: .monospaced))

                        Button {
                            addModel(to: provider.id)
                        } label: {
                            Label("添加", systemImage: "plus")
                        }
                        .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                        .accessibilityLabel("为服务商 \(provider.name) 添加模型")
                        .disabled(ui.newModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private func enabledModelRow(_ provider: AIProvider, entry: AIModelEntry) -> some View {
        let capability = ModelCapabilityRegistry.capability(for: entry.name, provider: provider)
        let isCurrentDefault = provider.id == settings.activeProvider?.id && entry.name == settings.model
        let hasPricing = entry.metadata.inputUSDPerMillionTokens != nil && entry.metadata.outputUSDPerMillionTokens != nil

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3.5) {
                HStack(spacing: 6) {
                    Text(entry.name)
                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if isCurrentDefault {
                        Text("当前默认")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(SnapAIUI.StatusColor.success)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(SnapAIUI.StatusColor.success.opacity(0.12), in: Capsule())
                    }
                }
                ModelCapabilityBadgesRow(capability: capability,
                                         hasOverrides: entry.metadata.hasCapabilityOverrides,
                                         hasPricing: hasPricing)
                let currentVerification = entry.verification.flatMap { $0.isCurrent(for: provider) ? $0 : nil }
                Text(currentVerification?.status.title
                     ?? "未验证模型权限")
                    .font(.caption).foregroundStyle(currentVerification?.status == .denied ? .red : .secondary)
                if let verification = entry.verification {
                    if let status = verification.httpStatus {
                        Text("HTTP \(status)" + (status == 401 ? " · 密钥鉴权拒绝" : status == 403 ? " · 模型/账号权限拒绝" : status == 404 ? " · 检查模型 ID 与端点路径" : ""))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Text((currentVerification == nil ? "历史验证（已失效）：" : "验证：") + verification.checkedAt.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if !entry.verificationNote.isEmpty {
                    Text(entry.verificationNote).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !isCurrentDefault && provider.isEnabled {
                Button("设为默认") {
                    settings.activate(providerID: provider.id, model: entry.name, recordManualPreference: true)
                    onChange()
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5))
            }

            Button {
                editingModel = ModelSelection(providerID: provider.id, entry: entry)
            } label: {
                Image(systemName: entry.metadata.hasCapabilityOverrides || hasPricing ? "slider.horizontal.3" : "info.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(entry.metadata.hasCapabilityOverrides || hasPricing ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .help("编辑模型能力覆盖与单价")
            .accessibilityLabel("编辑模型 \(entry.name) 的能力与价格")

            if !provider.isAppleOnDevice {
                Button {
                    guard SettingsPageBinding.setModelValue(settings,
                                                             providerID: provider.id,
                                                             modelName: entry.name,
                                                             keyPath: \.enabled,
                                                             to: false) else { return }
                    commit()
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("停用此模型（保留在模型目录中）")
                .accessibilityLabel("停用模型 \(entry.name)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - 高级参数与自定义请求头

    private func detailAdvancedCard(_ provider: AIProvider) -> some View {
        let customCount = provider.customHeaders.filter(\.isUsableForRequest).count
        let subtitleParts = [
            provider.temperature.map { String(format: "Temp %.2f", $0) },
            provider.maxTokens.map { "Max \($0)" },
            provider.requestTimeout.map { "超时 \(Int($0))s" },
            customCount > 0 ? "\(customCount) 个自定义请求头" : nil
        ].compactMap { $0 }

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    showAdvancedParams.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: showAdvancedParams ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("高级连接参数与请求头")
                            .font(SnapAIUI.Typography.sectionTitle)
                            .foregroundStyle(.primary)
                        Text(subtitleParts.isEmpty ? "沿用默认温度、输出上限与超时设置" : subtitleParts.joined(separator: " · "))
                            .font(SnapAIUI.Typography.metaText)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showAdvancedParams {
                SnapAIFormDivider(inset: 0)
                VStack(alignment: .leading, spacing: 14) {
                    providerParams(provider)
                    if !provider.isAppleOnDevice {
                        SnapAIFormDivider(inset: 0)
                        ProviderCustomHeadersEditor(providerID: provider.id,
                                                    settings: settings,
                                                    commit: commit,
                                                    applyCommit: applyCommit)
                    }
                }
                .padding(14)
            }
        }
        .snapAIGlassCard()
    }

    private func providerUserAgentSection(_ provider: AIProvider) -> some View {
        let issue = AIProvider.customUserAgentValidationIssue(provider.customUserAgent)
        let hasHeader = provider.customHeaders.contains {
            $0.isUsableForRequest && $0.trimmedName.lowercased() == "user-agent"
        }
        let current = ProviderUserAgentPreset.presets.first { $0.value == provider.customUserAgent }
        let binding = Binding<String>(
            get: { SettingsPageBinding.providerValue(settings, providerID: provider.id, keyPath: \.customUserAgent) },
            set: { value in
                guard SettingsPageBinding.setProviderValue(settings, providerID: provider.id,
                                                           keyPath: \.customUserAgent, to: value) else { return }
                tester.cancel(providerID: provider.id)
                tester.clearResult(for: provider.id)
                applyCommit(.deferredSave)
            }
        )
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("User-Agent")
                    .font(SnapAIUI.Typography.bodyText.weight(.medium))
                    .frame(width: 78, alignment: .leading)
                HStack(spacing: 5) {
                    TextField("留空使用系统默认 UA", text: binding, onCommit: commit)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, design: .monospaced))
                        .accessibilityLabel("自定义 User-Agent")
                    if !provider.customUserAgent.isEmpty {
                        Button {
                            binding.wrappedValue = ""
                            commit()
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("恢复系统默认 User-Agent")
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .snapAIGlassField(radius: 7)
                Menu {
                    ForEach(ProviderUserAgentPreset.presets) { preset in
                        Button {
                            binding.wrappedValue = preset.value
                            commit()
                        } label: {
                            if current == preset {
                                Label(preset.title, systemImage: "checkmark")
                            } else {
                                Text(preset.title)
                            }
                        }
                    }
                } label: {
                    Label(current?.title ?? "自定义", systemImage: "text.badge.checkmark")
                }
                .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                .fixedSize()
                .accessibilityLabel("User-Agent 常用预设")
                .accessibilityValue(current?.title ?? "自定义")
                .help("选择 UA 预设，可在左侧修改。用于对话、连接测试和拉取模型。")
            }
            if let issue {
                Text(issue).font(.caption2).foregroundStyle(SnapAIUI.StatusColor.warning)
            }
            if hasHeader {
                Text("高级设置中的 User-Agent 请求头会覆盖这里的值。请先停用该请求头。")
                    .font(.caption2).foregroundStyle(SnapAIUI.StatusColor.warning)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    @ViewBuilder
    private func providerParams(_ provider: AIProvider) -> some View {
        let tempBinding = Binding<Double>(
            get: { SettingsPageBinding.providerValue(settings, providerID: provider.id, keyPath: \.temperature) ?? settings.temperature },
            set: { newVal in
                guard SettingsPageBinding.setProviderValue(settings,
                                                            providerID: provider.id,
                                                            keyPath: \.temperature,
                                                            to: AppSettings.sanitizedImportedProviderTemperature(newVal)) else { return }
                commit()
            }
        )
        let hasTemp = provider.temperature != nil
        let maxTokBinding = Binding<String>(
            get: { provider.maxTokens.map(String.init) ?? "" },
            set: { str in
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                let parsed = trimmed.isEmpty ? nil : AppSettings.sanitizedImportedMaxTokens(Int(trimmed))
                guard SettingsPageBinding.setProviderValue(settings, providerID: provider.id, keyPath: \.maxTokens, to: parsed) else { return }
                commit()
            }
        )
        let timeoutBinding = Binding<String>(
            get: { provider.requestTimeout.map { "\(Int($0))" } ?? "" },
            set: { str in
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                let parsed = trimmed.isEmpty ? nil : AppSettings.sanitizedImportedRequestTimeout(Double(trimmed))
                guard SettingsPageBinding.setProviderValue(settings, providerID: provider.id, keyPath: \.requestTimeout, to: parsed) else { return }
                commit()
            }
        )

        VStack(alignment: .leading, spacing: 10) {
            Toggle("单独覆盖该服务商的 Temperature", isOn: Binding(
                get: { hasTemp },
                set: { on in
                    let value = on ? AppSettings.sanitizedImportedProviderTemperature(settings.temperature) : nil
                    guard SettingsPageBinding.setProviderValue(settings, providerID: provider.id, keyPath: \.temperature, to: value) else { return }
                    commit()
                }
            ))
            .font(SnapAIUI.Typography.metaText)

            if hasTemp {
                HStack(spacing: 10) {
                    Slider(value: tempBinding, in: 0...1, step: 0.05)
                    Text(String(format: "%.2f", provider.temperature ?? 0))
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }

            HStack(spacing: 18) {
                HStack(spacing: 6) {
                    Text("最大输出 Tokens")
                        .font(SnapAIUI.Typography.metaText)
                        .foregroundStyle(.secondary)
                    TextField("默认 2048", text: maxTokBinding)
                        .accessibilityLabel("最大输出 Tokens")
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(width: 88)
                }

                HStack(spacing: 6) {
                    Text("请求超时（秒）")
                        .font(SnapAIUI.Typography.metaText)
                        .foregroundStyle(.secondary)
                    TextField("默认 60", text: timeoutBinding)
                        .accessibilityLabel("请求超时，单位为秒")
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                        .frame(width: 76)
                }
            }

            Text("注：推理/长思考模型首字响应较慢，建议将超时调至 120–300 秒。")
                .font(.caption2)
                .foregroundStyle(.secondary)

            if provider.apiProtocol == .openAI && !provider.isAppleOnDevice {
                if provider.openAIAPIMode == .chatCompletions {
                    Toggle("流式请求返回实际 Token 用量（stream_options）", isOn: bindingForProvider(provider.id, \.streamUsageEnabled))
                        .font(SnapAIUI.Typography.metaText)

                    HStack(spacing: 8) {
                        Text("输出长度字段名")
                            .font(SnapAIUI.Typography.metaText)
                            .foregroundStyle(.secondary)
                        Picker("", selection: bindingForProvider(provider.id, \.outputTokenParameterMode)) {
                            ForEach(OutputTokenParameterMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .accessibilityLabel("输出长度字段名")
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .controlSize(.small)
                        .frame(width: 260)
                    }
                } else {
                    Toggle("发送最大输出长度限制（max_output_tokens）", isOn: Binding(
                        get: { SettingsPageBinding.providerValue(settings, providerID: provider.id, keyPath: \.outputTokenParameterMode) != .omitted },
                        set: { sendLimit in
                            let mode: OutputTokenParameterMode = sendLimit ? .maxTokens : .omitted
                            guard SettingsPageBinding.setProviderValue(settings, providerID: provider.id, keyPath: \.outputTokenParameterMode, to: mode) else { return }
                            commit()
                        }
                    ))
                    .font(SnapAIUI.Typography.metaText)
                }
            }
        }
    }

    private func detailFooterRow(_ provider: AIProvider) -> some View {
        HStack(spacing: 10) {
            Button {
                duplicateProvider(provider)
            } label: {
                Label("克隆此服务商", systemImage: "doc.on.doc")
            }
            .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
            .disabled(settings.providers.count >= AppSettings.importedProviderLimit)

            Spacer()

            Button(role: .destructive) {
                pendingDeleteProvider = provider
            } label: {
                Label("删除服务商", systemImage: "trash")
                    .font(SnapAIUI.Typography.metaText.weight(.medium))
                    .foregroundStyle(settings.providers.count <= 1 ? Color.secondary : SnapAIUI.StatusColor.error)
            }
            .buttonStyle(.plain)
            .disabled(settings.providers.count <= 1)
            .help("删除该服务商及其本机加密保存的 API Key 与敏感请求头")
        }
        .padding(.top, 2)
    }

    // MARK: - 状态展示与辅助绑定

    private func compactStatusText(_ provider: AIProvider,
                                   readiness: AIRequestRouter.ProviderReadiness) -> String {
        if !provider.isEnabled { return "已停用" }
        if let result = tester.results[provider.id] {
            switch result {
            case .success(let outcome): return outcome.compactBadgeText
            case .failure: return "连接失败"
            }
        }
        if readiness.isReady {
            return "\(provider.enabledModelNames.count) 个启用模型 · 配置有效（权限另验）"
        }
        return readiness.displayText
    }

    private func detailedHeroStatusText(_ provider: AIProvider,
                                        readiness: AIRequestRouter.ProviderReadiness) -> String {
        if !provider.isEnabled { return "已停用（不参与路由）" }
        if tester.isTesting(provider.id) { return "正在测试连通性…" }
        if let result = tester.results[provider.id] {
            switch result {
            case .success(let outcome): return outcome.summaryText
            case .failure(let error): return ProviderConnectionErrorDiagnostic.classify(error, provider: provider).categoryTitle
            }
        }
        return readiness.isReady ? "配置有效 · \(provider.enabledModelNames.count) 个模型（调用权限需另验）" : readiness.displayText
    }

    private func statusDotColor(_ provider: AIProvider,
                                readiness: AIRequestRouter.ProviderReadiness) -> Color {
        if !provider.isEnabled { return .secondary.opacity(0.6) }
        if let result = tester.results[provider.id] {
            switch result {
            case .success: return SnapAIUI.StatusColor.success
            case .failure: return SnapAIUI.StatusColor.error
            }
        }
        return readiness.isReady ? SnapAIUI.StatusColor.success : SnapAIUI.StatusColor.warning
    }

    private func statusTextColor(_ provider: AIProvider,
                                 readiness: AIRequestRouter.ProviderReadiness) -> Color {
        if !provider.isEnabled { return .secondary }
        if let result = tester.results[provider.id] {
            switch result {
            case .success: return SnapAIUI.StatusColor.success
            case .failure: return SnapAIUI.StatusColor.error
            }
        }
        return readiness.isReady ? .secondary : SnapAIUI.StatusColor.warning
    }

    private func apiKeyBinding(for id: String) -> Binding<String> {
        Binding(
            get: { SettingsPageBinding.providerValue(settings, providerID: id, keyPath: \.apiKey) },
            set: { newValue in
                guard SettingsPageBinding.setProviderValue(settings, providerID: id, keyPath: \.apiKey, to: newValue) else { return }
                tester.clearResult(for: id)
                applyCommit(.deferredSave)
            }
        )
    }

    private func baseURLBinding(for id: String) -> Binding<String> {
        Binding(
            get: { SettingsPageBinding.providerValue(settings, providerID: id, keyPath: \.baseURL) },
            set: { newValue in
                guard SettingsPageBinding.setProviderValue(settings, providerID: id, keyPath: \.baseURL, to: newValue) else { return }
                tester.clearResult(for: id)
                applyCommit(.deferredSave)
            }
        )
    }

    private func bindingForProvider<V>(_ id: String,
                                       _ keyPath: WritableKeyPath<AIProvider, V>,
                                       policy: SettingsCommitPolicy = .fullReload) -> Binding<V> {
        Binding(
            get: { SettingsPageBinding.providerValue(settings, providerID: id, keyPath: keyPath) },
            set: { newValue in
                guard SettingsPageBinding.setProviderValue(settings, providerID: id, keyPath: keyPath, to: newValue) else { return }
                applyCommit(policy)
            }
        )
    }

    private func bindingForModel<V>(_ providerID: String,
                                    _ modelName: String,
                                    _ keyPath: WritableKeyPath<AIModelEntry, V>) -> Binding<V> {
        Binding(
            get: {
                SettingsPageBinding.modelValue(settings,
                                               providerID: providerID,
                                               modelName: modelName,
                                               keyPath: keyPath)
            },
            set: { newValue in
                guard SettingsPageBinding.setModelValue(settings,
                                                        providerID: providerID,
                                                        modelName: modelName,
                                                        keyPath: keyPath,
                                                        to: newValue) else { return }
                commit()
            }
        )
    }

    // MARK: - 业务操作

    private func syncSelection() {
        if let current = navigation.selectedProviderID,
           settings.providers.contains(where: { $0.id == current }) {
            return
        }
        navigation.selectedProviderID = settings.activeProvider?.id ?? settings.providers.first?.id
    }

    private func addProviderFromPreset(_ preset: AIProvider.Preset) {
        guard settings.providers.count < AppSettings.importedProviderLimit else { return }
        var provider = AIProvider.preset(preset)
        provider.name = ProviderCatalog.uniqueProviderName(base: provider.name,
                                                           existingNames: settings.providers.map(\.name))
        settings.providers.append(provider)
        settings.normalizeActive()
        commit()

        listFilter = .all
        searchText = ""
        navigation.selectedProviderID = provider.id
        isAPIKeyVisible = false
        if preset == .blank {
            editorFocus = .baseURL
        } else if provider.requiresAPIKey {
            editorFocus = .apiKey
        }
    }

    private func duplicateProvider(_ provider: AIProvider) {
        guard settings.providers.count < AppSettings.importedProviderLimit else { return }
        let copy = provider.duplicated(existingNames: settings.providers.map(\.name))
        if let index = settings.providers.firstIndex(where: { $0.id == provider.id }) {
            settings.providers.insert(copy, at: index + 1)
        } else {
            settings.providers.append(copy)
        }
        settings.normalizeActive()
        commit()
        navigation.selectedProviderID = copy.id
        copyToast.show("已克隆为「\(copy.name)」", autoDismiss: 2.2)
    }

    private func fetchModels(for provider: AIProvider) {
        modelLoader.load(providerID: provider.id, settings: settings, onChange: onChange) { outcome in
            if !outcome.hadEnabledModelsBefore && outcome.totalCount > 0 {
                catalogProviderID = outcome.providerID
            } else if outcome.addedCount > 0 {
                copyToast.show("已同步 \(outcome.totalCount) 个模型（新增 \(outcome.addedCount) 个）", autoDismiss: 2.5)
            } else {
                copyToast.show("模型目录已是最新（共 \(outcome.totalCount) 个）", autoDismiss: 2.2)
            }
        }
    }

    private func enableModels(_ names: [String], in providerID: String) {
        guard let index = settings.providers.firstIndex(where: { $0.id == providerID }) else { return }
        let targets = Set(names)
        for idx in settings.providers[index].models.indices where targets.contains(settings.providers[index].models[idx].name) {
            settings.providers[index].models[idx].enabled = true
        }
        settings.normalizeActive()
        commit()
    }

    private func addModel(to providerID: String) {
        let name = ui.newModelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              let idx = settings.providers.firstIndex(where: { $0.id == providerID }) else { return }
        if let existing = settings.providers[idx].models.firstIndex(where: { $0.name == name }) {
            settings.providers[idx].models[existing].enabled = true
        } else {
            settings.providers[idx].models.insert(AIModelEntry(name: name, enabled: true), at: 0)
        }
        ui.newModelName = ""
        settings.normalizeActive()
        commit()
    }

    private func deleteProvider(_ id: String) {
        modelLoader.cancel(for: id)
        tester.cancel(providerID: id)
        tester.clearResult(for: id)
        modelLoader.clearError(for: id)

        let deletedIndex = settings.providers.firstIndex(where: { $0.id == id })
        settings.providers.removeAll { $0.id == id }
        LocalSecretStore.deleteProviderSecrets(providerID: id)
        settings.normalizeActive()
        commit()

        if navigation.selectedProviderID == id {
            if let deletedIndex, deletedIndex < settings.providers.count {
                navigation.selectedProviderID = settings.providers[deletedIndex].id
            } else {
                navigation.selectedProviderID = settings.providers.last?.id
            }
        }
    }
}
