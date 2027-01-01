import SnapAILogic
import SwiftUI

struct ProviderModelCatalogSheet: View {
    let providerID: String
    @ObservedObject var settings: AppSettings
    @ObservedObject var modelLoader: ModelLoader
    @ObservedObject var tester: ConnectionTester
    let onChange: () -> Void
    let commit: () -> Void
    let onEditModel: (AIModelEntry) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var filter: ProviderModelFilter = .all
    @State private var manualModelID = ""
    @State private var collapsedFamilies: Set<String> = []
    @State private var confirmVerification = false
    @FocusState private var searchFocused: Bool

    private var provider: AIProvider? {
        settings.providers.first(where: { $0.id == providerID })
    }

    var body: some View {
        if let provider {
            let groups = ProviderModelCatalog.groupedModels(for: provider, query: searchText, filter: filter)
            let filteredFlat = groups.flatMap(\.models)
            let recommended = ProviderModelCatalog.recommendedModels(from: provider.models.map(\.name), provider: provider)
            let recommendedDisabled = recommended.filter { name in
                provider.models.first(where: { $0.name == name })?.enabled == false
            }

            VStack(alignment: .leading, spacing: 0) {
                headerBar(provider)
                SnapAIFormDivider(inset: 0)
                controlsBar(provider, filteredModels: filteredFlat, recommendedToEnable: recommendedDisabled)
                SnapAIFormDivider(inset: 0)
                if let summary = tester.catalogSummary(for: provider) {
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 18).padding(.vertical, 8)
                }

                if let error = modelLoader.errors[provider.id] {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(SnapAIUI.StatusColor.error)
                        Text(error)
                            .font(SnapAIUI.Typography.metaText)
                            .foregroundStyle(SnapAIUI.StatusColor.error)
                            .lineLimit(2)
                        Spacer()
                        Button("重试") {
                            modelLoader.load(providerID: provider.id, settings: settings, onChange: onChange)
                        }
                        .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(SnapAIUI.StatusColor.error.opacity(0.08))
                    SnapAIFormDivider(inset: 0)
                }

                if provider.models.isEmpty {
                    emptyCatalogView(provider)
                } else if groups.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.tertiary)
                        Text("没有符合筛选条件的模型")
                            .font(SnapAIUI.Typography.sectionTitle)
                        Button("重置筛选") {
                            searchText = ""
                            filter = .all
                        }
                        .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(groups) { group in
                                familyGroupCard(provider, group: group)
                            }
                        }
                        .padding(16)
                    }
                    .snapAIScrollEdge()
                }

                SnapAIFormDivider(inset: 0)
                footerBar(provider)
            }
            .frame(width: 680, height: 600)
            .background(SnapAIVisualEffect(material: .underWindowBackground).allowsHitTesting(false).ignoresSafeArea())
            .onAppear { searchFocused = true }
            .confirmationDialog("检查模型访问权限", isPresented: $confirmVerification, titleVisibility: .visible) {
                Button("检查当前筛选（\(filteredFlat.count) 个）") {
                    tester.verifyModels(providerID: providerID, names: filteredFlat.map(\.name),
                                        settings: settings, onChange: commit)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("先读取服务商模型目录，再逐个发送极小的 hi 请求，可能产生费用。不发送草稿或历史。")
            }
        } else {
            EmptyView()
        }
    }

    private func headerBar(_ provider: AIProvider) -> some View {
        HStack(spacing: 12) {
            ProviderIconView(provider: provider, size: 32, allowsWebsiteRequest: !settings.prefersLocalModelRoutes)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(provider.name) · 模型目录")
                    .font(SnapAIUI.Typography.windowTitle)
                    .lineLimit(1)
                Text("共 \(provider.models.count) 个模型，已启用 \(provider.enabledModelNames.count) 个（按模型系列自动分组）")
                    .font(SnapAIUI.Typography.metaText)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !provider.isAppleOnDevice {
                Button {
                    modelLoader.load(providerID: provider.id, settings: settings, onChange: onChange)
                } label: {
                    if modelLoader.isLoading(provider.id) {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("拉取中…")
                        }
                    } else {
                        Label("从接口刷新", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                .disabled(modelLoader.isLoading(provider.id) || (provider.requiresAPIKey && provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
            Button("完成") { dismiss() }
                .buttonStyle(SnapAIPrimaryButtonStyle(compact: true))
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private func controlsBar(_ provider: AIProvider,
                             filteredModels: [AIModelEntry],
                             recommendedToEnable: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                TextField("搜索模型 ID 或系列（如 claude、gpt-4.1、flash、r1）…", text: $searchText)
                    .accessibilityLabel("搜索模型 ID 或系列")
                    .textFieldStyle(.plain)
                    .font(SnapAIUI.Typography.bodyText)
                    .focused($searchFocused)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空模型搜索")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .snapAIGlassField(radius: 8)

            HStack(spacing: 6) {
                ForEach(ProviderModelFilter.allCases) { item in
                    Button(item.rawValue) { filter = item }
                        .buttonStyle(SnapAIChipButtonStyle(active: filter == item))
                }
                Spacer(minLength: 8)
                if !recommendedToEnable.isEmpty && !provider.isAppleOnDevice {
                    Button {
                        enableModels(recommendedToEnable, in: provider.id)
                    } label: {
                        Label("启用推荐 (\(recommendedToEnable.count))", systemImage: "sparkles")
                    }
                    .buttonStyle(SnapAIPrimaryButtonStyle(compact: true))
                    .help("一键启用推荐模型：\(recommendedToEnable.joined(separator: "、"))")
                }
                if !filteredModels.isEmpty && !provider.isAppleOnDevice {
                    Menu {
                        Button("启用当前筛选全部 (\(filteredModels.count))") {
                            setModelsEnabled(filteredModels.map(\.name), enabled: true, in: provider.id)
                        }
                        Button("停用当前筛选全部") {
                            setModelsEnabled(filteredModels.map(\.name), enabled: false, in: provider.id)
                        }
                    } label: {
                        Label("批量操作", systemImage: "checklist")
                    }
                    .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
    }

    private func emptyCatalogView(_ provider: AIProvider) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text("暂无模型目录")
                .font(SnapAIUI.Typography.sectionTitle)
            Text("点击右上角「从接口刷新」自动获取服务商支持的模型，或在底部输入框手动添加模型 ID。")
                .font(SnapAIUI.Typography.metaText)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func familyGroupCard(_ provider: AIProvider, group: ProviderModelGroup) -> some View {
        let isCollapsed = collapsedFamilies.contains(group.name)
        let enabledInGroup = group.models.filter(\.enabled).count
        let allEnabled = enabledInGroup == group.models.count && !group.models.isEmpty

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    if isCollapsed { collapsedFamilies.remove(group.name) }
                    else { collapsedFamilies.insert(group.name) }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 12)
                        Text(group.name)
                            .font(SnapAIUI.Typography.sectionTitle)
                            .foregroundStyle(.primary)
                        Text("\(enabledInGroup)/\(group.models.count)")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(enabledInGroup > 0 ? Color.accentColor : .secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background((enabledInGroup > 0 ? Color.accentColor : Color.secondary).opacity(0.11), in: Capsule())
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()

                if !provider.isAppleOnDevice {
                    Button(allEnabled ? "停用本组" : "全选本组") {
                        setModelsEnabled(group.models.map(\.name), enabled: !allEnabled, in: provider.id)
                    }
                    .buttonStyle(.link)
                    .font(SnapAIUI.Typography.metaText)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            if !isCollapsed {
                SnapAIFormDivider(inset: 0)
                VStack(spacing: 0) {
                    ForEach(Array(group.models.enumerated()), id: \.element.id) { index, entry in
                        catalogModelRow(provider, entry: entry)
                        if index < group.models.count - 1 {
                            SnapAIFormDivider(inset: 12)
                        }
                    }
                }
            }
        }
        .snapAIGlassCard(radius: 9)
    }

    private func catalogModelRow(_ provider: AIProvider, entry: AIModelEntry) -> some View {
        let capability = ModelCapabilityRegistry.capability(for: entry.name, provider: provider)
        let isDefault = provider.id == settings.activeProvider?.id && entry.name == settings.model
        let hasPricing = entry.metadata.inputUSDPerMillionTokens != nil && entry.metadata.outputUSDPerMillionTokens != nil

        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { SettingsPageBinding.modelValue(settings, providerID: provider.id, modelName: entry.name, keyPath: \.enabled) },
                set: { newValue in
                    guard SettingsPageBinding.setModelValue(settings, providerID: provider.id, modelName: entry.name, keyPath: \.enabled, to: newValue) else { return }
                    commit()
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
            .disabled(provider.isAppleOnDevice)
            .accessibilityLabel("启用模型 \(entry.name)")

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(entry.name)
                        .font(.system(size: 12.5, weight: entry.enabled ? .medium : .regular, design: .monospaced))
                        .foregroundStyle(entry.enabled ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if isDefault {
                        Text("当前默认")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(SnapAIUI.StatusColor.success)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1)
                            .background(SnapAIUI.StatusColor.success.opacity(0.12), in: Capsule())
                    }
                }
                ModelCapabilityBadgesRow(capability: capability,
                                         hasOverrides: entry.metadata.hasCapabilityOverrides,
                                         hasPricing: hasPricing)
                let current = entry.verification.flatMap { $0.isCurrent(for: provider) ? $0 : nil }
                Text(current.map { check in
                    check.status.title + (check.httpStatus.map { " · HTTP \($0)" } ?? "")
                } ?? "未验证模型权限")
                    .font(.caption).foregroundStyle(current?.status == .denied ? SnapAIUI.StatusColor.error : .secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !isDefault && entry.enabled && provider.isEnabled {
                Button("设为默认") {
                    settings.activate(providerID: provider.id, model: entry.name, recordManualPreference: true)
                    onChange()
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
            }

            Button {
                onEditModel(entry)
            } label: {
                Image(systemName: entry.metadata.hasCapabilityOverrides || hasPricing ? "slider.horizontal.3" : "info.circle")
                    .font(.system(size: 12.5))
                    .foregroundStyle(entry.metadata.hasCapabilityOverrides || hasPricing ? Color.accentColor : .secondary)
            }
            .buttonStyle(.plain)
            .help("编辑模型能力与单价")
            .accessibilityLabel("编辑模型 \(entry.name) 的能力与价格")

            if !provider.isAppleOnDevice {
                Button {
                    removeModel(entry.name, from: provider.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("从目录移除模型")
                .accessibilityLabel("移除模型 \(entry.name)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func footerBar(_ provider: AIProvider) -> some View {
        HStack(spacing: 10) {
            if tester.isTesting(providerID) {
                Button("取消检查") { tester.cancel(providerID: providerID) }
                    .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
            } else {
                Button("检查模型权限") { confirmVerification = true }
                    .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                    .disabled(!provider.isEnabled || ProviderModelCatalog.groupedModels(
                        for: provider, query: searchText, filter: filter).isEmpty
                        || (provider.requiresAPIKey && provider.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
            if !provider.isAppleOnDevice {
                TextField("手动添加模型 ID（回车立即添加并启用）", text: $manualModelID)
                    .accessibilityLabel("手动添加模型 ID")
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .onSubmit { addManualModel(to: provider.id) }
                Button {
                    addManualModel(to: provider.id)
                } label: {
                    Label("添加", systemImage: "plus")
                }
                .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
                .disabled(manualModelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                Text("Apple 本机模型由系统管理")
                    .font(SnapAIUI.Typography.metaText)
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func addManualModel(to providerID: String) {
        let name = manualModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = settings.providers.firstIndex(where: { $0.id == providerID }) else { return }
        if let existingIdx = settings.providers[index].models.firstIndex(where: { $0.name == name }) {
            settings.providers[index].models[existingIdx].enabled = true
        } else {
            settings.providers[index].models.insert(AIModelEntry(name: name, enabled: true), at: 0)
        }
        manualModelID = ""
        settings.normalizeActive()
        commit()
    }

    private func enableModels(_ names: [String], in providerID: String) {
        setModelsEnabled(names, enabled: true, in: providerID)
    }

    private func setModelsEnabled(_ names: [String], enabled: Bool, in providerID: String) {
        guard let index = settings.providers.firstIndex(where: { $0.id == providerID }) else { return }
        let targets = Set(names)
        for idx in settings.providers[index].models.indices where targets.contains(settings.providers[index].models[idx].name) {
            settings.providers[index].models[idx].enabled = enabled
        }
        settings.normalizeActive()
        commit()
    }

    private func removeModel(_ name: String, from providerID: String) {
        guard let index = settings.providers.firstIndex(where: { $0.id == providerID }) else { return }
        settings.providers[index].models.removeAll { $0.name == name }
        settings.normalizeActive()
        commit()
    }
}

/// 复用的模型能力微徽标行（用于服务商详情页与模型目录弹窗）。
struct ModelCapabilityBadgesRow: View {
    let capability: ModelCapability
    var hasOverrides: Bool = false
    var hasPricing: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            if capability.supportsVision {
                badge(text: "视觉", icon: "eye", tint: .blue)
            }
            if capability.supportsReasoning {
                badge(text: "推理", icon: "brain", tint: .purple)
            }
            if capability.contextTokens >= 16_000 {
                badge(text: ProviderModelCatalog.formattedContextTokens(capability.contextTokens),
                      icon: "text.alignleft",
                      tint: .secondary)
            }
            if hasPricing {
                badge(text: "已配单价", icon: "dollarsign.circle", tint: SnapAIUI.StatusColor.success)
            }
            if hasOverrides {
                badge(text: "自定义能力", icon: "slider.horizontal.3", tint: .accentColor)
            }
        }
    }

    private func badge(text: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .semibold))
            Text(text)
                .font(.system(size: 9.5, weight: .medium))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(tint.opacity(0.11), in: Capsule())
    }
}
