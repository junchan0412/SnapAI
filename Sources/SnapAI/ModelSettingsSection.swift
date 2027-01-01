import SnapAILogic
import SwiftUI

struct ModelSettingsSection: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var navigation: SettingsNavigationModel
    @ObservedObject var ui: AISettingsUI
    @ObservedObject var modelLoader: ModelLoader
    @ObservedObject var tester: ConnectionTester
    let onChange: () -> Void
    let commit: () -> Void
    let applyCommit: (SettingsCommitPolicy) -> Void

    private var readyProviderCount: Int {
        settings.providers.filter(AIRequestRouter.isProviderRequestReady).count
    }

    private var totalEnabledModelCount: Int {
        settings.providers.filter(\.isEnabled).reduce(0) { $0 + $1.enabledModelNames.count }
    }

    private var providerWarningSummary: String? {
        let issues = settings.providers.filter { $0.isEnabled && !AIRequestRouter.isProviderRequestReady($0) }
        guard !issues.isEmpty else { return nil }
        return issues.prefix(2).map {
            "\($0.name.isEmpty ? "未命名服务商" : $0.name)：\(AIRequestRouter.providerReadiness($0).displayText)"
        }.joined(separator: "；")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SnapAIUI.looseSpacing) {
                aiOverviewCard
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), alignment: .top)],
                          alignment: .leading, spacing: SnapAIUI.looseSpacing) {
                    RoutingPreviewView(settings: settings)
                    LatestRequestRouteView(journal: settings.requestJournal)
                }
                providerOverviewCard
                usageCard
            }
            .padding(SnapAIUI.edgePadding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .snapAIScrollEdge()
    }

    private var aiOverviewCard: some View {
        SnapAISectionGroup("默认模型与路由策略") {
            HStack(spacing: 6) {
                SnapAIStatusPill(title: settings.autoRouteEnabled ? "智能路由" : "固定模型",
                                 systemImage: settings.autoRouteEnabled ? "point.3.connected.trianglepath.dotted" : "cpu",
                                 tint: settings.autoRouteEnabled ? .accentColor : .secondary,
                                 filled: settings.autoRouteEnabled)
                if settings.fallbackEnabled {
                    SnapAIStatusPill(title: "自动回退开启",
                                     systemImage: "arrow.triangle.2.circlepath",
                                     tint: SnapAIUI.StatusColor.success,
                                     filled: true)
                }
            }
        } content: {
            SnapAISettingRow(
                title: "当前工作模型",
                subtitle: currentModelDetailText,
                icon: "cpu",
                iconTint: .accentColor
            ) {
                HStack(spacing: 8) {
                    providerMenu
                    modelMenu
                }
            }

            SnapAIFormDivider()

            SnapAISettingRow(
                title: "输出随机性 (Temperature)",
                subtitle: "数值越低回答越严谨稳定，越高越富有发散性。",
                icon: "thermometer.medium",
                iconTint: .orange
            ) {
                HStack(spacing: 8) {
                    Slider(value: $settings.temperature, in: 0...1, step: 0.05) { editing in
                        if !editing { commit() }
                    }
                    .frame(width: 140)
                    .accessibilityLabel("Temperature")

                    Text(String(format: "%.2f", settings.temperature))
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
            }

            SnapAIFormDivider()

            SnapAISettingRow(
                title: "根据动作与内容自动选模",
                subtitle: "按动作、输入长度与图片能力排列候选模型。",
                icon: "point.3.connected.trianglepath.dotted",
                iconTint: .purple
            ) {
                HStack(spacing: 10) {
                    if settings.autoRouteEnabled {
                        Picker("优先偏好", selection: $settings.routingPreference) {
                            ForEach(AIRoutingPreference.allCases) { preference in
                                Text(preference.rawValue).tag(preference)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 100)
                        .accessibilityLabel("优先偏好")
                        .onChange(of: settings.routingPreference) { commit() }
                    }

                    Toggle("", isOn: $settings.autoRouteEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .accessibilityLabel("根据动作与内容自动选择模型")
                        .onChange(of: settings.autoRouteEnabled) { commit() }
                }
            }

            SnapAIFormDivider()

            SnapAISettingRow(
                title: "仅允许本机推理",
                subtitle: "过滤云端首选与备用模型。没有本机候选时停止请求，不影响手动连接测试。",
                icon: "desktopcomputer", iconTint: .indigo
            ) {
                Toggle("仅允许本机推理", isOn: $settings.localRoutesOnly).labelsHidden().toggleStyle(.switch)
                    .onChange(of: settings.localRoutesOnly) { commit() }
            }
            SnapAIFormDivider()
            SnapAISettingRow(
                title: "按能力与近期故障调整路由",
                subtitle: "自动路由时排除不支持图片或超出上下文的候选，连续失败两次的模型在十分钟内降级。",
                icon: "waveform.path.ecg", iconTint: .orange
            ) {
                Toggle("按能力与近期故障调整路由", isOn: $settings.adaptiveRoutes).labelsHidden().toggleStyle(.switch)
                    .disabled(!settings.autoRouteEnabled).onChange(of: settings.adaptiveRoutes) { commit() }
            }
            SnapAIFormDivider()
            SnapAISettingRow(
                title: "请求失败时自动尝试备用模型",
                subtitle: "跨服务商可能增加费用并将同一内容发送给其他服务。部分输出不会自动替换，本机隐私限制仍生效。",
                icon: "arrow.triangle.2.circlepath",
                iconTint: .green
            ) {
                Toggle("", isOn: $settings.fallbackEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .accessibilityLabel("请求失败时尝试备用模型")
                    .onChange(of: settings.fallbackEnabled) { commit() }
            }
            if settings.fallbackEnabled {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("回退范围", selection: $settings.fallbackBoundary) {
                        ForEach(FallbackBoundary.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.onChange(of: settings.fallbackBoundary) { commit() }
                    Picker("回退错误", selection: $settings.fallbackErrorPolicy) {
                        ForEach(FallbackErrorPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.onChange(of: settings.fallbackErrorPolicy) { commit() }
                    Text("仅可重试错误包括超时、断网、HTTP 408/429 和 5xx；401/403、参数错误需先处理。")
                        .font(.caption).foregroundStyle(.secondary)
                    if settings.fallbackBoundary == .allowlist {
                        ForEach(settings.providers.filter(\.isEnabled)) { provider in
                            Toggle(provider.name, isOn: Binding(get: {
                                settings.fallbackProviderAllowlist.contains(provider.id)
                            }, set: { selected in
                                if selected { settings.fallbackProviderAllowlist.insert(provider.id) }
                                else { settings.fallbackProviderAllowlist.remove(provider.id) }
                                commit()
                            }))
                        }
                        Text("首选服务商始终保留；白名单只限制额外服务商。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(14)
            }
        }
    }

    private var providerOverviewCard: some View {
        SnapAISectionGroup("已接入的 AI 服务商", subtitle: "管理密钥、端点和模型目录，测试连接状态。") {
            Button {
                navigation.openProvider(settings.activeProvider?.id)
            } label: {
                Label("管理服务商", systemImage: "arrow.right")
            }
            .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Label("\(readyProviderCount)/\(settings.providers.count) 配置有效（权限另验）",
                                  systemImage: readyProviderCount == settings.providers.count && !settings.providers.isEmpty
                                    ? "checkmark.circle.fill" : "exclamationmark.circle")
                                .font(SnapAIUI.Typography.bodyText.weight(.semibold))
                                .foregroundStyle(readyProviderCount == settings.providers.count && !settings.providers.isEmpty
                                                 ? SnapAIUI.StatusColor.success : SnapAIUI.StatusColor.warning)
                            Text("·").foregroundStyle(.tertiary)
                            Text("\(totalEnabledModelCount) 个已启用模型")
                                .font(SnapAIUI.Typography.metaText)
                                .foregroundStyle(.secondary)
                        }
                        if let warning = providerWarningSummary {
                            Text("待完善：\(warning)")
                                .font(SnapAIUI.Typography.metaText)
                                .foregroundStyle(SnapAIUI.StatusColor.warning)
                                .lineLimit(2)
                        } else {
                            Text("支持 OpenAI 兼容、Anthropic 原生、Google Gemini 原生及本机模型。")
                                .font(SnapAIUI.Typography.metaText)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }

                if !settings.providers.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 8) {
                            ForEach(settings.providers) { provider in
                                let readiness = AIRequestRouter.providerReadiness(provider)
                                Button {
                                    navigation.openProvider(provider.id)
                                } label: {
                                    HStack(spacing: 7) {
                                        ProviderIconView(provider: provider,
                                                         size: 20,
                                                         allowsWebsiteRequest: !settings.prefersLocalModelRoutes)
                                        Text(provider.name)
                                            .font(.system(size: 12, weight: .medium))
                                            .lineLimit(1)
                                        Circle()
                                            .fill(!provider.isEnabled ? Color.secondary.opacity(0.5)
                                                  : (readiness.isReady ? SnapAIUI.StatusColor.success : SnapAIUI.StatusColor.warning))
                                            .frame(width: 6, height: 6)
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5.5)
                                    .snapAIGlassCard(radius: 8)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
    }

    private var currentModelDetailText: String {
        guard !settings.switchableEntries.isEmpty else {
            return "请前往左侧「AI 服务商」配置密钥并启用模型。"
        }
        let provider = settings.activeProvider?.name ?? "未选择服务商"
        let endpoint = settings.activeProvider?.displayHost ?? "默认端点"
        return "\(provider) · \(endpoint)"
    }

    private var providerMenu: some View {
        Menu {
            ForEach(settings.providers.filter { $0.isEnabled }) { provider in
                Button {
                    let model = provider.enabledModelNames.first ?? ""
                    settings.activate(providerID: provider.id,
                                      model: model,
                                      recordManualPreference: true)
                    onChange()
                } label: {
                    if provider.id == settings.activeProvider?.id {
                        Label(provider.name, systemImage: "checkmark")
                    } else {
                        Text(provider.name)
                    }
                }
            }
        } label: {
            menuLabel(settings.activeProvider?.name ?? "选择服务商")
        }
        .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
    }

    private var modelMenu: some View {
        Menu {
            let names = settings.activeProvider?.enabledModelNames ?? []
            if names.isEmpty {
                Text("无可用模型")
            }
            ForEach(names, id: \.self) { model in
                Button {
                    settings.activeModel = model
                    commit()
                } label: {
                    if model == settings.model {
                        Label(model, systemImage: "checkmark")
                    } else {
                        Text(model)
                    }
                }
            }
        } label: {
            menuLabel(settings.modelSelectionTitle)
        }
        .buttonStyle(SnapAISecondaryButtonStyle(compact: true))
    }

    private func menuLabel(_ text: String) -> some View {
        HStack(spacing: 5) {
            Text(text)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 145, alignment: .leading)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var usageCard: some View {
        RequestUsageDashboardView(settings: settings)
    }
}

private struct LatestRequestRouteView: View {
    @ObservedObject var journal: RequestJournal
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("最近实际请求").font(.headline)
            if let selected = journal.entries.first?.selectedRoute { Text("首选：" + selected) }
            Text(journal.entries.first?.routeSummary ?? "尚无实际请求")
            Text("预览使用示例输入；实际选择还受会话长度、图片、权限、隐私和手动限定影响。")
                .font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14).snapAIGlassCard()
    }
}

private struct RoutingPreviewView: View {
    @ObservedObject var settings: AppSettings
    @State private var actionID = ""
    @State private var sample = Sample.short

    private enum Sample: String, CaseIterable {
        case short = "短文", long = "长文", image = "图片"
        var count: Int { self == .long ? 40_000 : 300 }
    }

    var body: some View {
        let actions = settings.enabledActions
        let selected = actions.first { $0.id == actionID } ?? actions.first
        SnapAISectionGroup("路由预览", subtitle: "仅在本机试算。实际请求还会检查上下文、模型能力与隐私设置。") {
            Picker("示例输入", selection: $sample) {
                ForEach(Sample.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 155)
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                if let selected {
                    let routes = AIRequestRouter.candidates(
                        settings: settings, action: selected, sourceText: "", hasImage: sample == .image,
                        routingTextCharacterCount: sample.count, routingMetrics: RoutingMetricsStore.shared.snapshot()
                    )
                    HStack {
                        Picker("动作", selection: Binding(get: { selected.id }, set: { actionID = $0 })) {
                            ForEach(actions) { Text($0.name).tag($0.id) }
                        }
                        .frame(maxWidth: 214)
                        .accessibilityLabel("路由预览动作")
                        Spacer()
                        Text(sample == .image ? "300 字和一张图片" : "\(sample.count) 字")
                            .foregroundStyle(.secondary)
                    }
                    if selected.usesTranslator {
                        Text(selected.translationEngine.title + (sample == .image ? " · 请先识别图片文字" : " · 直接翻译正文"))
                    } else if routes.isEmpty {
                        Text("暂无候选模型，请检查服务商和模型配置。")
                    }
                    ForEach(routes.prefix(settings.fallbackEnabled ? 3 : 1)) { route in
                        routeRow(route, first: route.id == routes.first?.id)
                    }
                } else {
                    Text("启用一个动作后即可预览路由。")
                }
            }
            .padding(14)
        }
    }

    private func routeRow(_ route: AIRequestRoute, first: Bool) -> some View {
        let ready = settings.providers.first { $0.id == route.providerID }.map(AIRequestRouter.isProviderRequestReady) == true
        let warning = !ready ? "服务商未就绪" : sample == .image && !route.capability.supportsVision ? "未标明支持图片" : nil
        return HStack(spacing: 10) {
            Text(first ? "首选" : "备用").foregroundStyle(first ? Color.accentColor : .secondary)
            Image(systemName: route.isLocalEndpoint ? "desktopcomputer" : "cloud")
                .accessibilityLabel(route.isLocalEndpoint ? "本机" : "远程")
            Text("\(route.diagnosticProviderName) / \(route.diagnosticModelName)")
                .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            Spacer(minLength: 0)
            Text(warning ?? route.diagnosticReason).foregroundStyle(warning == nil ? SnapAIUI.Surface.caption : SnapAIUI.StatusColor.warning)
                .font(SnapAIUI.Typography.metaText).lineLimit(2)
        }.help(route.diagnosticReason)
    }
}
