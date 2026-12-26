import AppKit
import SnapAILogic

/// 启动装配:`applicationDidFinishLaunching` 的装配动作整体收拢于此。
///
/// 约束(与 SubmissionPipeline 一致):
/// - 只持有 weak host,装配结果写回 AppDelegate 既有存储属性,不产生
///   AppDelegate ⇄ coordinator 的强引用环;
/// - 启动时保留系统集成，窗口和请求相关对象在首次使用时装配。
@MainActor
final class LaunchCoordinator {
    private weak var host: AppDelegate?

    private var launchSmokeTimer: Timer?
    private var appearanceObserver: NSObjectProtocol?
    private var frontmostAppObserver: NSObjectProtocol?

    init(host: AppDelegate) {
        self.host = host
    }

    /// 启动 smoke 模式:由 `scripts/run-app-launch-smoke.sh` 注入,正常运行为 false。
    var isLaunchSmoke: Bool {
        host?.launchSmokeDirectory != nil
    }

    func didFinishLaunching() {
        // 覆盖下面的 smoke 早退分支:装配结束即为「菜单栏就绪」。
        defer { LaunchTiming.markReady() }
        guard let host else { return }

        host.applyActivationPolicy()
        installAppearanceObserver()
        installFrontmostAppObserver()
        Self.installStatusItem(for: host)
        if host.launchSmokeDirectory == nil {
            host.installAutomationURLHandler()
            iCloudSync.shared.pullIfNeeded(into: host.settings)
            host.installServicesProvider()
            host.registerHotKeys()
            iCloudSync.shared.startListening(into: host.settings) { [weak host] in
                host?.reloadAfterSettingsChange()
            }
        }
        host.buildMenu()
        if completeLaunchSmokeIfNeeded() { return }

        // 无需跨应用取词的用户可以跳过授权，重新启动时不再反复提示。
        if !host.settings.onboardingDone {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak host] in
                host?.showOnboarding()
            }
        }
    }

    static func installStatusItem(for host: AppDelegate) {
        guard host.statusItem == nil else { return }
        host.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        host.statusItem.button?.image = host.statusBarImage()
        host.statusItem.button?.imageScaling = .scaleProportionallyDown
        let menu = NSMenu()
        menu.delegate = host
        host.statusItem.menu = menu
    }

    static func makeWindows(host: AppDelegate) -> WindowCoordinator {
        let windows = WindowCoordinator(
            settings: host.settings,
            onSettingsChange: { [weak host] in
                host?.reloadAfterSettingsChange()
            },
            onPinStateChange: { [weak host] in
                host?.installMainMenu()
            },
            onTryQuickInput: { [weak host] in
                host?.toggleQuickInput()
            }
        )
        windows.onShowDock = { [weak host] in host?.applyAppIcon() }
        windows.onInstallMainMenu = { [weak host] in host?.installMainMenu() }
        windows.onReopenHistoryEntry = { [weak host] entry in
            host?.reopenHistoryEntry(entry)
        }
        windows.onResumeConversation = { [weak host] session in
            guard let host, !host.resultVM.isGenerating else { return }
            host.previousApp = nil
            host.previousSelectionSnapshot = nil
            host.previousCaptureMethod = nil
            host.resultVM.restoreConversation(session)
            host.panelController.show()
        }
        windows.hotKeyFailuresProvider = { [weak host] in
            host?.hotKeyRegistrationFailures ?? []
        }
        windows.textCaptureStatusProvider = { [weak host] in
            host?.currentTextCaptureStatusSummary() ?? "none"
        }
        windows.writeBackStatusProvider = { [weak host] in
            host?.currentWriteBackStatusSummary() ?? "none"
        }
        windows.recentAIRequestStatusProvider = { [weak host] in
            host?.existingResult?.requestHealthStatusText ?? "none"
        }

        let workspace = windows.workspaceInput.model
        workspace.onSubmit = { [weak host, weak workspace] text, action, data, mime in
            guard let host, let workspace else { return false }
            guard !host.resultVM.isGenerating else {
                workspace.showTransientStatus("正在生成回答，请稍后再发送。")
                return false
            }
            guard action.usesTranslator || host.settings.providers.contains(where: AIRequestRouter.isProviderRequestReady) else {
                workspace.showTransientStatus("请先配置服务商并启用模型。")
                return false
            }
            return host.runQuickInput(text: text, action: action, imageData: data, imageMimeType: mime,
                                      retainedImageData: workspace.imageData,
                                      retainedImageMimeType: workspace.imageMimeType, fromWorkspace: true)
        }
        return windows
    }

    /// 结果面板与提交装配:取词结果 → 面板展示的接线。
    static func makeResultModel(host: AppDelegate) -> ResultViewModel {
        let model = ResultViewModel(settings: host.settings)
        model.onReplace = { [weak host] original, replacement in
            host?.replaceSelection(original: original, with: replacement)
        }
        model.onAppend = { [weak host] text in host?.appendSelection(with: text) }   // #8
        model.prepareFollowUpSubmission = { [weak host] text, action, messageBuilder in
            host?.submissionPipeline.prepareTextForSubmission(text,
                                                              action: action,
                                                              messageBuilder: messageBuilder)
        }
        model.prepareSourceSubmission = { [weak host] text, action, messageBuilder in
            host?.submissionPipeline.prepareTextForSubmission(text,
                                                              action: action,
                                                              messageBuilder: messageBuilder)
        }
        return model
    }

    static func makeResultPanel(host: AppDelegate) -> FloatingPanelController {
        FloatingPanelController(
            vm: host.resultVM,
            onOpenAISettings: { [weak host] in
                host?.showSettings(section: .model)
            },
            onOpenModelCompare: { [weak host] in
                host?.openModelCompare()
            }
        )
    }

    static func makeQuickModel(host: AppDelegate) -> QuickInputModel {
        let model = QuickInputModel(settings: host.settings)
        model.actionID = host.settings.enabledActions.first?.id ?? ""
        model.onSubmit = { [weak host] text, action, imageData, imageMimeType in
            host?.runQuickInput(text: text,
                                action: action,
                                imageData: imageData,
                                imageMimeType: imageMimeType,
                                retainedImageData: host?.quickInputModel.imageData,
                                retainedImageMimeType: host?.quickInputModel.imageMimeType ?? imageMimeType) ?? false
        }
        return model
    }

    static func makeCommandPalette(host: AppDelegate) -> CommandPaletteController {
        CommandPaletteController(searchHistory: { [weak host] criteria in
            host?.windowCoordinator.showHistory(matching: criteria)
        }) { [weak host] in
            host?.commandPaletteItems() ?? []
        }
    }

    private func completeLaunchSmokeIfNeeded() -> Bool {
        guard let host, let directory = host.launchSmokeDirectory, let token = host.launchSmokeToken else {
            return false
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        do {
            try Data("ready \(pid) \(token)\n".utf8)
                .write(to: directory.appendingPathComponent("ready"), options: .atomic)
        } catch {
            NSLog("SnapAI: launch smoke readiness marker failed")
            NSApp.terminate(nil)
            return true
        }
        launchSmokeTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else {
                    timer.invalidate()
                    return
                }
                if FileManager.default.fileExists(atPath: directory.appendingPathComponent("stop").path) {
                    self.launchSmokeTimer?.invalidate()
                    self.launchSmokeTimer = nil
                    NSApp.terminate(nil)
                }
            }
        }
        return true
    }

    func willTerminate() {
        launchSmokeTimer?.invalidate()
        launchSmokeTimer = nil
        guard let host else { return }
        host.settings.save()
        RoutingMetricsStore.shared.flushPersistence()
        if let token = host.launchSmokeToken {
            host.settings.persistenceDefaults.removePersistentDomain(forName: "com.snapai.release-smoke.\(token)")
            let supportDirectory = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                .appendingPathComponent("SnapAI-LogicTests-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            try? FileManager.default.removeItem(at: supportDirectory)
        }
    }

    // MARK: - 外观与前台 App 观察

    func installAppearanceObserver() {
        appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.host?.applyAppIcon()
            }
        }
    }

    func installFrontmostAppObserver() {
        guard let host else { return }
        host.rememberExternalFrontmostApp(NSWorkspace.shared.frontmostApplication)
        frontmostAppObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor [weak self] in
                self?.host?.rememberExternalFrontmostApp(app)
            }
        }
    }
}
