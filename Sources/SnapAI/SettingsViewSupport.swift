import SwiftUI
import AppKit
import UniformTypeIdentifiers
import SnapAILogic

/// 追踪设置界面里的运行时状态(辅助功能权限、开机自启)。
final class PermissionState: ObservableObject {
    @Published var axGranted: Bool = TextCapture.hasAccessibilityPermission()
    @Published var launchAtLogin: Bool = LoginItem.isEnabled

    func refresh(prompt: Bool = false) {
        axGranted = TextCapture.hasAccessibilityPermission(prompt: prompt)
        launchAtLogin = LoginItem.isEnabled
    }

    func setLaunchAtLogin(_ on: Bool) {
        LoginItem.setEnabled(on)
        launchAtLogin = LoginItem.isEnabled
    }
}

struct ModelFetchOutcome: Equatable {
    let providerID: String
    let totalCount: Int
    let addedCount: Int
    let hadEnabledModelsBefore: Bool
}

/// 负责为各服务商并发拉取可用模型列表（支持独立取消与过期响应防护）。
@MainActor
final class ModelLoader: ObservableObject {
    @Published var loadingProviderIDs: Set<String> = []
    @Published var errors: [String: String] = [:]
    @Published var lastFetchCounts: [String: Int] = [:]

    private var tasks: [String: Task<Void, Never>] = [:]
    private var generations: [String: UInt64] = [:]

    func isLoading(_ providerID: String) -> Bool { loadingProviderIDs.contains(providerID) }

    func load(providerID: String,
              settings: AppSettings,
              onChange: @escaping () -> Void,
              onComplete: ((ModelFetchOutcome) -> Void)? = nil) {
        guard let provider = settings.providers.first(where: { $0.id == providerID }) else { return }
        let existingNames = Set(provider.models.map(\.name))
        let hadEnabled = !provider.enabledModelNames.isEmpty

        cancel(for: providerID)
        let generation = (generations[providerID] ?? 0) &+ 1
        generations[providerID] = generation
        loadingProviderIDs.insert(providerID)
        errors[providerID] = nil

        let probe = AppSettings()
        probe.providers = [provider]
        probe.activeProviderID = provider.id
        probe.activeModel = provider.enabledModelNames.first ?? ""
        let client = AIClient(settings: probe)

        tasks[providerID] = Task { [weak self] in
            do {
                let names = try await client.listModels()
                guard let self, !Task.isCancelled, self.generations[providerID] == generation else { return }
                if let index = settings.providers.firstIndex(where: { $0.id == providerID }) {
                    settings.providers[index].mergeModels(names)
                    settings.normalizeActive()
                    settings.save()
                    onChange()
                }
                let addedCount = names.filter { !existingNames.contains($0) }.count
                self.lastFetchCounts[providerID] = names.count
                self.loadingProviderIDs.remove(providerID)
                self.tasks[providerID] = nil
                onComplete?(ModelFetchOutcome(providerID: providerID,
                                              totalCount: names.count,
                                              addedCount: addedCount,
                                              hadEnabledModelsBefore: hadEnabled))
            } catch {
                guard let self, !Task.isCancelled, self.generations[providerID] == generation else { return }
                self.errors[providerID] = SensitiveTextSanitizer.sanitizedMessage(error.localizedDescription)
                self.loadingProviderIDs.remove(providerID)
                self.tasks[providerID] = nil
            }
        }
    }

    func cancel(for providerID: String) {
        generations[providerID] = (generations[providerID] ?? 0) &+ 1
        tasks[providerID]?.cancel()
        tasks[providerID] = nil
        loadingProviderIDs.remove(providerID)
    }

    func cancelAll() {
        for id in Array(tasks.keys) {
            cancel(for: id)
        }
    }

    func clearError(for providerID: String) {
        errors[providerID] = nil
    }
}

/// 设置界面的本地 UI 状态。
@MainActor
final class AISettingsUI: ObservableObject {
    @Published var expandedActionID: String?
    @Published var newModelName: String = ""
    @Published var hotKeyError: String?
    @Published var newRedactionName: String = ""
    @Published var newRedactionPattern: String = ""
    @Published var newRedactionReplacement: String = "[已隐藏]"
    @Published var newContextName: String = ""
    @Published var redactionSample: String = PrivacyFilter.defaultSampleText
    @Published var showRoutingDiagnostics: Bool = false
    @Published var showRedactionRules: Bool = false
    @Published var hotKeyConflictDestination: HotKeyConflictDetector.Conflict.Target?
    var deferredSaveTask: Task<Void, Never>?
}

@MainActor
final class SettingsNavigationModel: ObservableObject {
    @Published private(set) var selectedSection: SettingsSection = .workspace
    @Published var generalGroup: GeneralSettingsGroup = .appearance
    @Published var selectedProviderID: String?
    let workflowRun = WorkflowRun()
    let syncSession = SyncSession()
    @Published var showEncryptedSync = false
    @Published var showHistoryRetention = false
    private(set) var history: HistoryWindowModel?
    private let settings: AppSettings

    init(settings: AppSettings) { self.settings = settings }

    func releaseHistory() { history = nil }

    func select(_ section: SettingsSection) {
        if section != .history { showHistoryRetention = false }
        if section == .history {
            if history == nil { history = HistoryWindowModel(settings: settings) }
        } else {
            history = nil
        }
        selectedSection = section
    }

    func openRecord(_ entry: HistoryEntry) {
        select(.history)
        history?.selectedEntryID = entry.id
    }

    func openProvider(_ providerID: String? = nil) {
        if let providerID {
            selectedProviderID = providerID
        }
        select(.provider)
    }
}

/// 服务商连接测试状态（支持并发测活、指定测试模型、一键全检、延迟记录与单条取消）。
@MainActor
final class ConnectionTester: ObservableObject {
    struct CatalogCheck {
        let verification: ModelAccessVerification
        let listedModels: Set<String>?

        func summary(requestedCount: Int, listedCount: Int) -> String {
            if listedModels != nil {
                return "目录端点已响应 · 鉴权通过或未要求密钥 · 目录列出 \(listedCount)/\(requestedCount) 个待查模型"
            }
            switch verification.httpStatus {
            case 401: return "目录端点已响应 · 鉴权未通过 · 模型存在性未知"
            case 403: return "目录端点已响应 · 目录访问被拒绝 · 模型存在性未知"
            case 404: return "目录端点已响应 · 不提供此目录路径 · 模型存在性未知"
            case let status? where status > 0: return "目录端点已响应 · HTTP \(status) · 模型存在性未知"
            default: return "目录未确认连通 · 鉴权与模型存在性未知"
            }
        }
    }

    @Published var testingProviderIDs: Set<String> = []
    @Published var results: [String: Result<ProviderConnectionTestResult, Error>] = [:]
    @Published var lastTestedAt: [String: Date] = [:]
    @Published private var catalogChecks: [String: CatalogCheck] = [:]

    private var tasks: [String: Task<Void, Never>] = [:]
    private var generations: [String: UInt64] = [:]

    var isTestingAny: Bool { !testingProviderIDs.isEmpty }

    func catalogSummary(for provider: AIProvider) -> String? {
        guard let check = catalogChecks[provider.id], check.verification.isCurrent(for: provider) else { return nil }
        let listed = provider.models.filter { check.listedModels?.contains($0.name) == true }.count
        return check.summary(requestedCount: provider.models.count, listedCount: listed)
    }

    func verifyModels(providerID: String, names: [String], settings: AppSettings,
                      session: URLSession = .shared, onChange: @escaping () -> Void = {}) {
        guard let provider = settings.providers.first(where: { $0.id == providerID && $0.isEnabled }) else { return }
        let selected = provider.models.filter { names.contains($0.name) }.map(\.name)
        guard !selected.isEmpty else { return }
        cancel(providerID: providerID)
        let generation = (generations[providerID] ?? 0) &+ 1
        generations[providerID] = generation
        testingProviderIDs.insert(providerID)
        tasks[providerID] = Task { [weak self] in
            defer {
                if let self, self.generations[providerID] == generation {
                    self.testingProviderIDs.remove(providerID)
                    self.tasks[providerID] = nil
                }
            }
            guard !Task.isCancelled,
                  let current = settings.providers.first(where: { $0.id == providerID && $0.isEnabled }),
                  ModelAccessVerification.fingerprint(current) == ModelAccessVerification.fingerprint(provider) else { return }
            let probe = AppSettings()
            probe.providers = [provider]
            probe.activeProviderID = provider.id
            let client = AIClient(settings: probe, session: session)
            if !provider.isAppleOnDevice {
                let check: CatalogCheck
                do {
                    let models = try await client.listModels()
                    check = CatalogCheck(verification: .make(provider: provider), listedModels: Set(models))
                } catch {
                    check = CatalogCheck(verification: .make(provider: provider, error: error), listedModels: nil)
                }
                if !Task.isCancelled, self?.generations[providerID] == generation {
                    self?.catalogChecks[providerID] = check
                }
            }
            for name in selected {
                guard !Task.isCancelled,
                      let current = settings.providers.first(where: { $0.id == providerID && $0.isEnabled }),
                      ModelAccessVerification.fingerprint(current) == ModelAccessVerification.fingerprint(provider) else { break }
                let verification: ModelAccessVerification
                do {
                    _ = try await client.testConnectionDetailed(model: name, allowModelsFallback: false)
                    verification = .make(provider: provider)
                } catch {
                    if Task.isCancelled { break }
                    verification = .make(provider: provider, error: error)
                }
                guard let self, !Task.isCancelled, self.generations[providerID] == generation,
                      let index = settings.providers.firstIndex(where: { $0.id == providerID && $0.isEnabled }),
                      ModelAccessVerification.fingerprint(settings.providers[index]) == verification.configuration else { break }
                guard let modelIndex = settings.providers[index].models.firstIndex(where: { $0.name == name }) else { continue }
                settings.providers[index].models[modelIndex].verification = verification
                self.lastTestedAt[providerID] = verification.checkedAt
                onChange()
            }
        }
    }

    func isTesting(_ id: String) -> Bool { testingProviderIDs.contains(id) }

    func test(providerID: String, model: String? = nil, settings: AppSettings) {
        guard let provider = settings.providers.first(where: { $0.id == providerID }) else { return }
        test(provider: provider, model: model, settings: settings)
    }

    func test(provider: AIProvider, model: String? = nil, settings: AppSettings) {
        let providerID = provider.id
        cancel(providerID: providerID)
        let generation = (generations[providerID] ?? 0) &+ 1
        generations[providerID] = generation
        testingProviderIDs.insert(providerID)
        results[providerID] = nil

        let probe = AppSettings()
        probe.providers = [provider]
        probe.activeProviderID = provider.id
        let chosenModel = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        probe.activeModel = (chosenModel?.isEmpty == false ? chosenModel! : provider.enabledModelNames.first) ?? ""
        let testedModel = probe.activeModel
        let client = AIClient(settings: probe)

        tasks[providerID] = Task { [weak self] in
            do {
                let outcome = try await client.testConnectionDetailed(model: chosenModel, allowModelsFallback: true)
                guard let self, !Task.isCancelled, self.generations[providerID] == generation else { return }
                self.results[providerID] = .success(outcome)
                if outcome.mode != .modelsEndpoint, let model = outcome.testedModel {
                    Self.saveVerification(provider: provider, name: model,
                                          verification: .make(provider: provider), settings: settings)
                }
                self.lastTestedAt[providerID] = Date()
            } catch {
                guard let self, !Task.isCancelled, self.generations[providerID] == generation else { return }
                self.results[providerID] = .failure(error)
                if !testedModel.isEmpty {
                    Self.saveVerification(provider: provider, name: testedModel,
                                          verification: .make(provider: provider, error: error), settings: settings)
                }
                self.lastTestedAt[providerID] = Date()
            }
            guard let self, self.generations[providerID] == generation else { return }
            self.testingProviderIDs.remove(providerID)
            self.tasks[providerID] = nil
        }
    }

    func testAllEnabled(settings: AppSettings) {
        for provider in settings.providers where provider.isEnabled {
            test(provider: provider, settings: settings)
        }
    }

    private static func saveVerification(provider: AIProvider, name: String,
                                         verification: ModelAccessVerification, settings: AppSettings) {
        guard let index = settings.providers.firstIndex(where: { $0.id == provider.id }),
              ModelAccessVerification.fingerprint(settings.providers[index]) == verification.configuration,
              let modelIndex = settings.providers[index].models.firstIndex(where: { $0.name == name }) else { return }
        settings.providers[index].models[modelIndex].verification = verification
        settings.save()
    }

    func cancel(providerID: String) {
        generations[providerID] = (generations[providerID] ?? 0) &+ 1
        tasks[providerID]?.cancel()
        tasks[providerID] = nil
        testingProviderIDs.remove(providerID)
    }

    func cancelAll() {
        for id in Array(tasks.keys) {
            cancel(providerID: id)
        }
    }

    func clearResult(for providerID: String) {
        results[providerID] = nil
        lastTestedAt[providerID] = nil
        catalogChecks[providerID] = nil
    }
}

enum SettingsCommitPolicy {
    case fullReload
    case saveOnly
    case deferredSave
}

struct SettingsSidebarRow: View {
    let section: SettingsSection
    var isSelected: Bool = false
    var badgeText: String? = nil
    var badgeTone: Color = .secondary

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: section.icon)
                .font(.system(size: 13.5, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .frame(width: 20)
            Text(section.title)
                .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                .lineLimit(1)
            Spacer(minLength: 0)
            if let badgeText, !badgeText.isEmpty {
                Text(badgeText)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(isSelected ? Color.white : badgeTone)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(isSelected ? Color.white.opacity(0.22) : badgeTone.opacity(0.12), in: Capsule())
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .accessibilityLabel(section.title)
        .accessibilityHint(section.subtitle)
    }
}
