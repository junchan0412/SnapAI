import AppKit
import SnapAILogic

@MainActor
extension AppDelegate {
    func installAutomationURLHandler() {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleAutomationURL(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    @objc func handleAutomationURL(_ event: NSAppleEventDescriptor,
                                   withReplyEvent replyEvent: NSAppleEventDescriptor) {
        do {
            guard let raw = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue else {
                throw AutomationURLParseError.malformedURL
            }
            try runAutomationCommand(AutomationURLCommand.parse(raw))
        } catch {
            replyEvent.setParam(NSAppleEventDescriptor(int32: Int32(paramErr)), forKeyword: keyErrorNumber)
            replyEvent.setParam(NSAppleEventDescriptor(string: error.localizedDescription), forKeyword: keyErrorString)
            if case SnapAIIntentError.privacyCancelled = error { return }
            showAutomationAlert(error.localizedDescription)
        }
    }

    func runAutomationCommand(_ command: AutomationURLCommand) throws {
        NSApp.activate(ignoringOtherApps: true)
        switch command {
        case let .run(actionQuery, text, options):
            guard let selected = actionForAutomation(query: actionQuery) else {
                throw SnapAIIntentError.actionUnavailable
            }
            let action = try selected.applyingAutomationOptions(options, settings: settings)
            guard settings.permits(action, automation: true) else { throw SnapAIIntentError.actionUnavailable }
            previousApp = nil
            previousSelectionSnapshot = nil
            previousCaptureMethod = nil
            guard runQuickInput(text: text, action: action,
                                autoReplaceEnabled: AutomationWriteBackPolicy.url.autoReplaceEnabled, automation: true) else {
                throw SnapAIIntentError.privacyCancelled
            }
        case let .openQuickInput(text, actionQuery):
            let action = try actionQuery.map { query in
                guard let selected = actionForAutomation(query: query) else {
                    throw SnapAIIntentError.actionUnavailable
                }
                return selected
            }
            do {
                try quickInputModel.prefill(text: text, action: action)
            } catch SnapAIIntentError.draftConflict {
                if !quickInputModel.isCapturing && !quickInputModel.isCropping { quickInput.show() }
                throw SnapAIIntentError.draftConflict
            }
            previousApp = currentCaptureTargetApp()
            previousSelectionSnapshot = nil
            previousCaptureMethod = nil
            quickInput.show()
        case let .openSettings(section):
            showSettings(section: settingsSection(for: section))
        case .openHistory:
            openHistoryWindow()
        case let .searchHistory(criteria):
            windowCoordinator.showHistory(matching: criteria)
        case .clearHistory:
            clearHistory()
        case let .copyHistoryMarkdown(criteria):
            copyHistoryMarkdown(criteria: criteria)
        case let .createHistoryContext(criteria, options):
            createHistoryContextProfile(criteria: criteria, options: options)
        case .openCommandPalette:
            openCommandPalette()
        case .openPermissionHealth:
            openPermissionHealth()
        case .copyBriefPermissionDiagnostics:
            copyBriefPermissionDiagnostics()
        case .copyPermissionDiagnostics:
            copyPermissionDiagnostics()
        case .copyPermissionRecoverySuggestions:
            copyPermissionRecoverySuggestions()
        case .revealInstallLog:
            revealLatestInstallLog()
        case .copyInstallLogPath:
            copyLatestInstallLogPath()
        case let .switchModel(providerQuery, modelQuery):
            try switchModelFromAutomation(providerQuery: providerQuery, modelQuery: modelQuery)
        case let .switchContext(profileQuery):
            switchContextFromAutomation(profileQuery: profileQuery)
        case let .copyContext(profileQuery):
            copyContextFromAutomation(profileQuery: profileQuery)
        case .copyEffectiveSystemPrompt:
            copyEffectiveSystemPrompt()
        case .copyContextStatus:
            copyContextStatus()
        case .clearContext:
            clearContextFromAutomation()
        case let .setToggle(toggle, enabled):
            setToggleFromAutomation(toggle, enabled: enabled)
        case let .setRoutingPreference(preference):
            setRoutingPreferenceFromAutomation(preference)
        case let .setWorkMode(mode):
            setWorkModeFromAutomation(mode)
        case let .setDockIcon(enabled):
            setDockIconFromAutomation(enabled)
        case let .setLoginItem(enabled):
            setLoginItemFromAutomation(enabled)
        case let .setTypewriterSpeed(speed):
            setTypewriterSpeedFromAutomation(speed)
        case .checkUpdates:
            checkForUpdates()
        }
    }

    func runAutomationAction(actionQuery: String?,
                             text: String,
                             model: ActionWorkflow.Model? = nil,
                             timeout: TimeInterval = 120) async throws -> String {
        guard submissionPipeline != nil else {
            throw SnapAIIntentError.appUnavailable("SnapAI 尚未完成启动，请稍后重试。")
        }
        guard var action = actionForAutomation(query: actionQuery) else {
            throw SnapAIIntentError.actionUnavailable
        }
        if let model, !action.usesTranslator {
            guard model.available(in: settings) else { throw SnapAIIntentError.modelUnavailable }
            action.providerID = model.providerID
            action.modelOverride = model.name
        }
        let execution = AutomationActionExecution(settings: settings)
        return try await execution.run(text: text, action: action, timeout: timeout) { text, action in
            prepareTextForSubmission(text, action: action, imageData: nil)
        }
    }

    @discardableResult
    func switchModelFromAutomation(providerQuery: String?, modelQuery: String) throws -> String {
        guard let selection = AutomationModelSelection.resolve(providerQuery: providerQuery,
                                                               modelQuery: modelQuery,
                                                               settings: settings) else {
            throw SnapAIIntentError.modelUnavailable
        }
        settings.activate(providerID: selection.providerID,
                          model: selection.modelName,
                          recordManualPreference: true)
        buildMenu()
        installMainMenu()
        return "已切换到 \(settings.activeProvider?.name ?? "") / \(settings.model)"
    }

    func switchContextFromAutomation(profileQuery: String?) {
        guard let selection = AutomationContextSelection.resolve(profileQuery: profileQuery,
                                                                 settings: settings) else {
            windowCoordinator.showGeneralSettings(.context)
            if profileQuery?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                showAutomationAlert("请检查上下文包名称，并确认它已启用且有内容。")
            }
            return
        }
        settings.activeContextProfileID = selection.profileID
        settings.save()
        iCloudSync.shared.scheduleUpload(settings)
    }

    func clearContextFromAutomation() {
        settings.activeContextProfileID = ""
        settings.save()
        iCloudSync.shared.scheduleUpload(settings)
    }

    func copyContextFromAutomation(profileQuery: String?) {
        guard let profile = contextProfileForCopy(profileQuery: profileQuery) else {
            windowCoordinator.showGeneralSettings(.context)
            return
        }
        copyContext(profile)
    }

    func contextProfileForCopy(profileQuery: String?) -> ContextProfile? {
        if let profileQuery = profileQuery?.trimmingCharacters(in: .whitespacesAndNewlines),
           !profileQuery.isEmpty {
            guard let selection = AutomationContextSelection.resolve(profileQuery: profileQuery,
                                                                     settings: settings) else {
                return nil
            }
            return settings.contextProfiles.first { $0.id == selection.profileID }
        }
        return settings.activeContextProfile
    }

    func copyContext(_ profile: ContextProfile) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(
            profile.markdownExport(isActive: profile.id == settings.activeContextProfileID),
            forType: .string
        )
    }

    func copyEffectiveSystemPrompt() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(settings.effectiveSystemPromptMarkdownExport,
                                       forType: .string)
    }

    func copyContextStatus() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(settings.contextStatusMarkdownExport,
                                       forType: .string)
    }

    func copyHistoryMarkdown(criteria: HistoryFilterCriteria) {
        let export = HistoryCollectionExport(entries: filteredHistoryEntries(criteria: criteria),
                                             criteria: criteria)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(export.markdown, forType: .string)
    }

    func createHistoryContextProfile(criteria: HistoryFilterCriteria,
                                     options: AutomationHistoryContextOptions = .empty) {
        let entries = filteredHistoryEntries(criteria: criteria)
        guard var draft = HistoryContextProfileBuilder.draft(entries: entries,
                                                             criteria: criteria,
                                                             maxEntries: options.maxEntries ?? HistoryContextProfileBuilder.defaultMaxEntries,
                                                             maxFieldCharacters: options.maxFieldCharacters ?? HistoryContextProfileBuilder.defaultMaxFieldCharacters) else {
            windowCoordinator.showHistory(matching: criteria)
            return
        }
        if let name = options.name?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty {
            draft.name = name
        }
        let willUpdate = settings.hasContextProfile(named: draft.name)

        let alert = NSAlert()
        alert.messageText = willUpdate ? "更新上下文包?" : "创建上下文包?"
        alert.informativeText = """
        将 \(draft.includedCount) 条历史写入「\(draft.name)」并设为使用中。

        已跳过 \(draft.skippedCount) 条空内容、仅元信息或超出上限的记录。
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: willUpdate ? "更新并启用" : "创建并启用")
        alert.addButton(withTitle: "取消")

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        settings.upsertContextProfile(from: draft)
        iCloudSync.shared.scheduleUpload(settings)
        buildMenu()
        installMainMenu()
    }

    func filteredHistoryEntries(criteria: HistoryFilterCriteria) -> [HistoryEntry] {
        HistorySearch.filteredEntries(criteria: criteria,
                                      memoryEntries: settings.history,
                                      limit: settings.historyLimit,
                                      searchStore: settings.persistenceHistoryStore.search)
    }

    private func setToggleFromAutomation(_ command: SettingsToggleCommand, enabled: Bool?) {
        let target = enabled ?? !command.isEnabled(in: settings)
        command.setEnabled(target, in: settings)
        settings.save()
        iCloudSync.shared.scheduleUpload(settings)
        buildMenu()
        installMainMenu()
    }

    func setRoutingPreferenceFromAutomation(_ preference: AIRoutingPreference?) {
        guard let preference else {
            showSettings(section: .model)
            return
        }
        settings.routingPreference = preference
        settings.save()
        iCloudSync.shared.scheduleUpload(settings)
    }

    func setWorkModeFromAutomation(_ mode: WorkModePreset?) {
        guard let mode else {
            windowCoordinator.showGeneralSettings(.appearance)
            return
        }
        applyWorkMode(mode)
    }

    func setDockIconFromAutomation(_ enabled: Bool?) {
        guard let enabled else {
            windowCoordinator.showGeneralSettings(.appearance)
            return
        }
        if enabled { openSettings() }
        else { windowCoordinator.closeMainWindows() }
    }

    func setLoginItemFromAutomation(_ enabled: Bool?) {
        guard let enabled else {
            showSettings(section: .permission)
            return
        }
        if !LoginItem.setEnabled(enabled) {
            showSettings(section: .permission)
        }
    }

    func setTypewriterSpeedFromAutomation(_ speed: TypewriterSpeed?) {
        guard let speed else {
            windowCoordinator.showGeneralSettings(.behavior)
            return
        }
        settings.typewriterSpeed = speed
        settings.save()
        iCloudSync.shared.scheduleUpload(settings)
    }

    func actionForAutomation(query: String?) -> AIAction? {
        AutomationActionSelection.resolve(query: query, actions: settings.automationActions)
    }

    func settingsSection(for raw: String?) -> SettingsSection {
        AutomationSettingsSectionSelection.resolve(raw,
                                                   fallback: windowCoordinator.selectedSettingsSection)
    }

    func showAutomationAlert(_ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "未执行 SnapAI 命令"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: SnapAIL10n.string("Done"))
        alert.runModal()
    }
}
