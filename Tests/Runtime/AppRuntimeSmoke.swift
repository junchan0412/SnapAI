import AppKit
import ApplicationServices
import Foundation
import SnapAILogic
import SwiftUI

private final class EscapeRecorder: NSView {
    private(set) var escapeCount = 0
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { escapeCount += 1 } else { super.keyDown(with: event) }
    }
}

@MainActor
private final class AppRuntimeSmokeDelegate: NSObject, NSApplicationDelegate {
    private var failures: [String] = []
    private var suites: [String] = []
    private var windowDiagnostics: [String] = []
    private let fixtureRoot: URL
    private let resultURL: URL

    init(fixtureRoot: URL, resultURL: URL) {
        self.fixtureRoot = fixtureRoot
        self.resultURL = resultURL
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSRunningApplication.current.activate(options: [])
        Task { @MainActor in
            testMenuRefreshBeforeFirstRequest()
            await testReplacingActiveRequest()
            await testReplacingDrainingRequest()
            await testCompletedGenerationPresentation()
            await testImageResubmission()
            failures.append(contentsOf: await runConversationRuntimeTests())
            failures.append(contentsOf: await runModelCompareRuntimeTests())
            failures.append(contentsOf: await runAutomationActionRuntimeTests())
            failures.append(contentsOf: await runSubmissionPrivacyRuntimeTests())
            failures.append(contentsOf: await runMarkdownReadingRuntimeTests())
            failures.append(contentsOf: await runQuickInputOCRRuntimeTests())
            await testCancellationAndErrors()
            await testUnavailableReplacement()
            await testHistorySaveFailureAndDisabledHistory()
            await testHistoryNavigation()
            testCommandPaletteSelection()
            await testQuickInputSubmissionAcceptance()
            await testPanelPresentationRace()
            await testSavedPanelSizes()
            await testReusableSettingsWindow()
            testProviderIconLibraryAndReorder()
            await testEscapeOwnership()
            await finish()
        }
    }

    private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() { failures.append(message) }
    }

    private func waitUntil(_ message: String, condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(4)
        while !condition(), Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        check(condition(), message)
    }

    private func settings(_ name: String, historyFails: Bool = false) -> AppSettings {
        let suite = "com.snapai.runtime-tests.\(UUID().uuidString)"
        suites.append(suite)
        let settings = AppSettings()
        settings.persistenceDefaults = UserDefaults(suiteName: suite)!
        var databaseURL = fixtureRoot.appendingPathComponent("\(name).sqlite")
        if historyFails {
            let blocker = fixtureRoot.appendingPathComponent("\(name)-blocker")
            try! Data("fixture".utf8).write(to: blocker)
            databaseURL = blocker.appendingPathComponent("history.sqlite")
        }
        settings.persistenceHistoryStore = HistoryStore(url: databaseURL)
        let provider = AIProvider(id: "fixture-\(name)", name: "Offline fixture",
                                  baseURL: "https://snapai-app.test/v1", apiKey: "fixture-key",
                                  models: [AIModelEntry(name: "fixture-model")])
        settings.providers = [provider]
        settings.activeProviderID = provider.id
        settings.activeModel = "fixture-model"
        settings.secretStoreCache = [provider.id: provider.apiKey]
        settings.typewriterSpeed = .off
        settings.autoRouteEnabled = false
        settings.fallbackEnabled = false
        settings.iCloudSyncEnabled = false
        settings.onboardingDone = true
        settings.resultPanelDismissMode = .alwaysKeep
        settings.actions = [action()]
        return settings
    }

    private func action(thinking: Bool = false) -> AIAction {
        AIAction(name: "Runtime fixture", prompt: "{{text}}", replaceByDefault: true,
                 thinkingMode: thinking, saveHistory: true)
    }

    private func content(_ text: String, done: Bool = true) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": text]]]])
        return "data: \(String(decoding: data, as: UTF8.self))\n\n" + (done ? "data: [DONE]\n\n" : "")
    }

    private func testReplacingActiveRequest() async {
        let settings = settings("replace-active")
        let vm = ResultViewModel(settings: settings)
        var replacements: [String] = []
        vm.onReplace = { _, replacement in replacements.append(replacement) }
        StreamFixtureProtocol.store.resetPlans([
            StreamFixturePlan(chunks: [(0, content("old prefix", done: false)),
                                      (0.25, "event: error\ndata: {\"message\":\"old error\"}\n\n")]),
            StreamFixturePlan(chunks: [(0, content("new result"))])
        ])
        vm.start(text: "old source", action: action(), autoReplaceEnabled: true)
        await waitUntil("the old request begins receiving output") { vm.completeText == "old prefix" }
        vm.focusReading = true
        vm.start(text: "new source", action: action(), autoReplaceEnabled: true)
        check(!vm.focusReading, "a new request restores the conversation controls")
        await waitUntil("the replacement VM request completes") { !vm.isStreaming && vm.completeText == "new result" }
        try? await Task.sleep(nanoseconds: 300_000_000)
        check(vm.output == "new result" && vm.errorMessage == nil && vm.thinkingText.isEmpty,
              "an old client cannot change the new VM output, thinking or error")
        check(settings.history.map(\.output) == ["new result"] && replacements == ["new result"],
              "only the replacement request saves history and writes back")
        check(settings.actionUsageCounts[action().name] == 1, "superseded requests do not record success usage")
        vm.focusReading = true
        vm.resetOutput()
        check(!vm.focusReading, "clearing an answer exits focused reading")
    }

    private func testReplacingDrainingRequest() async {
        let settings = settings("replace-drain")
        settings.typewriterSpeed = .slow
        let vm = ResultViewModel(settings: settings)
        var replacements: [String] = []
        vm.onReplace = { _, replacement in replacements.append(replacement) }
        let old = String(repeating: "old ", count: 200)
        StreamFixtureProtocol.store.reset([(200, content(old)), (200, content("新"))])
        vm.start(text: "old source", action: action(), autoReplaceEnabled: true)
        await waitUntil("the old response enters the typewriter drain") {
            vm.completeText == old && vm.requestDiagnostics?.attempts.last?.status == .succeeded
        }
        check(vm.isPresenting && !vm.isGenerating && settings.history.map(\.output) == [old],
              "network completion persists the full response before presentation finishes")
        vm.start(text: "new source", action: action(), autoReplaceEnabled: true)
        await waitUntil("a new response replaces the previous drain") { !vm.isStreaming && vm.output == "新" }
        try? await Task.sleep(nanoseconds: 100_000_000)
        check(settings.history.map(\.output) == ["新", old] && replacements == ["新"],
              "a completed response stays saved but its old drain cannot write back after replacement")
        check(settings.actionUsageCounts[action().name] == 2,
              "both completed network requests count once, independently of presentation")
    }

    private func testCompletedGenerationPresentation() async {
        for closes in [false, true] {
            let settings = settings("completed-drain-\(closes)")
            settings.typewriterSpeed = .slow
            let vm = ResultViewModel(settings: settings)
            var replacements = 0
            vm.onReplace = { _, _ in replacements += 1 }
            let response = String(repeating: "完整回答👩🏽‍💻", count: 500)
            StreamFixtureProtocol.store.reset([(200, content(response))])
            vm.start(text: "source", action: action(), autoReplaceEnabled: true)
            await waitUntil("network completion precedes presentation completion") {
                !vm.isGenerating && vm.completeText == response
            }
            check(vm.isPresenting, "a large response remains in presentation after generation")
            let elapsed = vm.elapsed
            check(vm.requestStartedAt != nil && vm.firstTokenAt != nil && vm.networkCompletedAt != nil &&
                  vm.presentationCompletedAt == nil && vm.markdownReadyAt == nil,
                  "request, first token and network completion are independent from presentation")
            check(settings.history.first?.output == response && settings.actionUsageCounts[action().name] == 1,
                  "success usage and history are committed at network completion")
            if closes { vm.cancel() } else { vm.revealFullOutput() }
            try? await Task.sleep(nanoseconds: 100_000_000)
            check(!vm.isStreaming && vm.output == response && vm.incompleteResultReason == nil,
                  "skipping or closing a completed response preserves its complete status")
            check(settings.history.count == 1 && settings.history.first?.displayTags.contains("部分结果") == false,
                  "presentation completion neither duplicates history nor tags full output as partial")
            check(vm.elapsed == elapsed && settings.actionUsageCounts[action().name] == 1,
                  "presentation does not change request timing or double-count success")
            vm.markMarkdownReady()
            if let start = vm.requestStartedAt, let first = vm.firstTokenAt,
               let network = vm.networkCompletedAt, let presentation = vm.presentationCompletedAt,
               let markdown = vm.markdownReadyAt {
                check(start <= first && first <= network && network <= presentation && presentation <= markdown,
                      "all five lifecycle timing points remain ordered")
            } else { check(false, "completion records all five timing points") }
            check(replacements == (closes ? 0 : 1),
                  "closing suppresses deferred write-back; reveal follows the existing explicit action policy once")
        }
    }

    private func testImageResubmission() async {
        let settings = settings("image-resubmission")
        let vm = ResultViewModel(settings: settings)
        let imageData = Data([0x01, 0x02, 0x03])
        vm.start(text: "image question", action: action(), imageData: imageData, imageMimeType: "image/jpeg")
        vm.cancel()
        for operation in [0, 1, 2] {
            switch operation {
            case 0: vm.resendEdited()
            case 1: vm.changeLanguage(.english)
            default: vm.switchAction(action(thinking: true))
            }
            let message = vm.comparisonMessages.last
            check(message?.imageData == imageData && message?.imageMimeType == "image/jpeg",
                  "edited source, language and action changes retain the original image attachment")
            vm.cancel()
        }
        vm.start(text: "new text-only question", action: action())
        check(vm.comparisonMessages.allSatisfy { $0.imageData == nil },
              "a new text-only request does not inherit an old image")
        vm.cancel()
    }

    private func testCancellationAndErrors() async {
        for speed in [TypewriterSpeed.off, .slow] {
            let settings = settings("cancel-\(speed.rawValue)")
            settings.typewriterSpeed = speed
            let vm = ResultViewModel(settings: settings)
            var replacements = 0
            vm.onReplace = { _, _ in replacements += 1 }
            StreamFixtureProtocol.store.resetPlans([StreamFixturePlan(chunks: [
                (0, content("partial", done: false)), (0.2, "data: [DONE]\n\n")
            ])])
            vm.start(text: "source", action: action(), autoReplaceEnabled: true)
            await waitUntil("cancellation fixture receives partial output") { vm.completeText == "partial" }
            vm.cancel()
            try? await Task.sleep(nanoseconds: 250_000_000)
            check(!vm.isStreaming && vm.output == "partial" && vm.incompleteResultReason != nil,
                  "cancel preserves partial output in both immediate and typewriter modes")
            check(settings.history.map(\.output) == ["partial"] &&
                  settings.history.first?.displayTags.contains("部分结果") == true &&
                  settings.actionUsageCounts.isEmpty && replacements == 0,
                  "cancel saves its partial output tagged as partial, without success usage or auto-replace")

            // 取消已保存一条“部分结果”历史；后续错误循环只断言不再新增。
            let historyCountAfterCancel = settings.history.count
            for (body, thinking) in [(content("partial", done: false), false),
                                     ("data: {broken}\n\n", false),
                                     (content("<think>analysis only</think>"), true)] {
                StreamFixtureProtocol.store.reset([(200, body)])
                vm.start(text: "source", action: action(thinking: thinking), autoReplaceEnabled: true)
                await waitUntil("error or thinking-only output ends the request") { !vm.isStreaming && vm.errorMessage != nil }
                try? await Task.sleep(nanoseconds: 50_000_000)
                check(settings.history.count == historyCountAfterCancel && settings.actionUsageCounts.isEmpty && replacements == 0,
                      "errors and thinking-only responses cannot save, count success or auto-replace")
            }
        }
    }

    private func testUnavailableReplacement() async {
        let settings = settings("unavailable")
        let vm = ResultViewModel(settings: settings)
        StreamFixtureProtocol.store.resetPlans([StreamFixturePlan(chunks: [
            (0, content("old", done: false)), (0.2, "data: [DONE]\n\n")
        ])])
        vm.start(text: "old source", action: action())
        await waitUntil("the unavailable-route fixture is streaming") { vm.completeText == "old" }
        settings.providers = []
        vm.start(text: "new source", action: action())
        check(!vm.isStreaming && vm.errorMessage != nil && vm.completeText.isEmpty,
              "an unavailable replacement exits streaming instead of leaving a stuck request")
        vm.cancel()
    }

    private func testHistorySaveFailureAndDisabledHistory() async {
        let broken = settings("history-failure", historyFails: true)
        let failedVM = ResultViewModel(settings: broken)
        StreamFixtureProtocol.store.reset([(200, content("retained result"))])
        failedVM.start(text: "source", action: action())
        await waitUntil("a successful response reports its failed history write") { !failedVM.isStreaming && failedVM.completeText == "retained result" }
        check(broken.history.isEmpty && failedVM.output == "retained result" && failedVM.errorMessage == nil,
              "history write failure preserves the successful result without fabricating a history entry")
        check(failedVM.operationCoordinator.feedback?.kind == .error &&
              failedVM.operationCoordinator.feedback?.message.contains("历史保存失败") == true,
              "history write failure produces persistent actionable feedback")

        let disabled = settings("history-disabled")
        disabled.historyLimit = 0
        let disabledVM = ResultViewModel(settings: disabled)
        StreamFixtureProtocol.store.reset([(200, content("unsaved by preference"))])
        disabledVM.start(text: "source", action: action())
        await waitUntil("zero history retention completes normally") { !disabledVM.isStreaming && !disabledVM.completeText.isEmpty }
        check(disabled.history.isEmpty && disabledVM.operationCoordinator.feedback == nil,
              "intentionally disabled history is not reported as a write failure")
        let persisted = disabled.persistenceDefaults.data(forKey: AppSettings.storeKey)
            .flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) }
        check(persisted?.actionUsageCounts[action().name] == 1, "usage still persists when history is disabled")
    }

    private func testMenuRefreshBeforeFirstRequest() {
        let settings = settings("lazy-menu")
        let host = AppDelegate(settings: settings, launchSmokeDirectory: fixtureRoot, launchSmokeToken: "fixture")
        let oldMain = NSApp.mainMenu
        let oldWindows = NSApp.windowsMenu
        LaunchCoordinator.installStatusItem(for: host)
        defer {
            NSStatusBar.system.removeStatusItem(host.statusItem)
            NSApp.mainMenu = oldMain
            NSApp.windowsMenu = oldWindows
        }
        host.buildMenu()
        host.installMainMenu()
        let original = settings.actions[0].name
        func operationMenu() -> NSMenu? { NSApp.mainMenu?.items.compactMap(\.submenu).first { $0.title == "操作" } }
        check(operationMenu()?.item(withTitle: original) != nil, "first main menu includes the configured action")
        settings.actions[0].name = "Updated action"
        settings.actions[0].hotKey = .translateDefault
        host.buildMenu()
        host.installMainMenu()
        for (name, menu) in [("status", host.statusItem.menu), ("main", operationMenu())] {
            let item = menu?.item(withTitle: "Updated action")
            check(item?.keyEquivalent == HotKeyCombo.translateDefault.keyEquivalent &&
                  item?.keyEquivalentModifierMask == HotKeyCombo.translateDefault.nsModifierFlags &&
                  menu?.item(withTitle: original) == nil, "\(name) menu reflects updated action and shortcut")
        }
        let copy = NSMenuItem(title: "Copy", action: #selector(AppDelegate.copyResultFromMenu(_:)), keyEquivalent: "")
        check(!host.validateMenuItem(copy), "copy is disabled before first result")
        _ = host.commandPaletteItems()
        check(host.existingResult == nil && host.existingWindows == nil, "menu queries leave result and workspace unloaded")
        check(host.resultVM === host.resultVM && host.existingResult != nil, "first use creates one result model")
    }

    private func testPanelPresentationRace() async {
        let panel = FloatingPanel(contentRect: NSRect(x: 120, y: 120, width: 500, height: 500))
        defer { panel.orderOut(nil) }
        FloatingPanelPresentation.present(panel, animated: false)
        var staleCompletions = 0
        FloatingPanelPresentation.dismiss(panel) { staleCompletions += 1 }
        FloatingPanelPresentation.present(panel, animated: false)
        try? await Task.sleep(nanoseconds: 350_000_000)
        check(panel.isVisible && panel.alphaValue > 0.99, "a stale dismissal cannot hide or fade a newly presented panel")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            check(staleCompletions == 0, "superseded animated dismissal does not call its completion")
        }
        let view = NSView()
        panel.contentView = view
        FloatingPanelPresentation.dismiss(panel, animated: false)
        panel.releaseContentWhenIdle(after: 0)
        FloatingPanelPresentation.present(panel, animated: false)
        FloatingPanelPresentation.dismiss(panel, animated: false)
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(panel.contentView === view, "old cleanup cannot discard a later presentation")
        panel.releaseContentWhenIdle(after: 0) { false }
        try? await Task.sleep(nanoseconds: 50_000_000)
        check(panel.contentView === view, "protected draft survives idle cleanup")
        panel.releaseContentWhenIdle(after: 0)
        await waitUntil("hidden panel releases the hosting view") { panel.contentView !== view }
    }

    private func testHistoryNavigation() async {
        let settings = settings("history-navigation")
        settings.history = ["first", "second"].map { id in
            HistoryEntry(id: id, date: Date(), actionName: "提问", source: id, output: "ok",
                         provider: "Local", model: "fixture", isFavorite: id == "second", tags: [id])
        }
        let navigation = SettingsNavigationModel(settings: settings)
        check(navigation.history == nil, "history search is lazy")
        check(navigation.selectedSection == .workspace, "the main window starts at the workspace")
        navigation.generalGroup = .context
        navigation.select(.general)
        navigation.select(.workspace)
        navigation.select(.general)
        check(navigation.generalGroup == .context, "general settings retain the selected group across navigation")
        let entry = settings.history[1]
        navigation.openRecord(entry)
        check(navigation.history?.selectedEntryID == entry.id, "opening a recent item selects the requested record")
        let input = QuickInputModel(settings: settings)
        settings.historyContentStorage = .full
        do { try input.prefillFromHistory(entry) } catch { failures.append("cannot reuse a complete prompt") }
        check(input.text == "second", "history prefill does not submit the prompt")
        do { try input.prefillFromHistory(settings.history[0]); failures.append("overwrote workspace draft") } catch {}
        check(input.text == "second", "conflicts preserve the draft")
        input.text = ""
        var truncated = entry
        truncated.tags.append(PrivacyHistoryTag.sourceTruncated)
        do { try input.prefillFromHistory(truncated); failures.append("truncated input reused") } catch {}
        check(input.text.isEmpty, "truncated prompts are not sent to the workspace")
        let restricted = self.settings("workspace-metadata")
        restricted.historyContentStorage = .metadataOnly
        let privateInput = QuickInputModel(settings: restricted)
        do { try privateInput.prefillFromHistory(entry); failures.append("metadata mode reused prompt") } catch {}
        check(privateInput.text.isEmpty, "changing privacy mode blocks even an existing full entry")
        navigation.select(.history)
        guard let model = navigation.history else { failures.append("missing history model"); return }
        model.criteria.query = "first"
        model.criteria = HistoryFilterCriteria(tagFilter: "second", favoriteOnly: true)
        await waitUntil("latest history search finishes") { !model.isRefreshing }
        check(model.presentation.entries.map(\.id) == ["second"] && model.presentation.criteria == model.criteria,
              "replacing a pending search applies all filters together")
        navigation.select(.history)
        check(navigation.history === model, "reselecting history preserves filters")
        model.resetFilters()
        await waitUntil("reset restores history") { !model.isRefreshing }
        check(model.presentation.entries.count == 2, "reset restores all entries")
        settings.history = Array(settings.history.prefix(1))
        await waitUntil("history source changes invalidate filter options") {
            !model.isRefreshing && model.presentation.totalCount == 1 && !model.presentation.tagNames.contains("second")
        }
        navigation.select(.general)
        check(navigation.history == nil, "leaving history releases its search model")
    }

    private func testCommandPaletteSelection() {
        let model = CommandPaletteModel()
        var executed = -1
        let items = (0..<55).map { index in
            CommandPaletteItem(scope: index == 54 ? .models : .actions, id: "item-\(index)",
                               title: "item \(index)", subtitle: "", systemImage: "cpu", keywords: "",
                               perform: { executed = index })
        }
        model.replaceItems(items)
        model.moveSelection(delta: 100)
        model.selectedItem?.perform()
        check(executed == 54, "commands beyond the first forty remain reachable")
        model.query = "54"
        model.scope = .actions
        check(model.filteredItems.isEmpty && model.selectedItem == nil, "empty scopes cannot execute a stale command")
        model.scope = .models
        check(model.selectedItem?.id == "item-54" && model.selectedIndex == 0, "scope preserves the search term and resets selection")
        var replacement = items[54]
        replacement.perform = { executed = 99 }
        model.replaceItems([replacement])
        model.selectedItem?.perform()
        check(executed == 99, "replacing a command with the same ID uses its new handler")
    }

    private func testQuickInputSubmissionAcceptance() async {
        let model = QuickInputModel(settings: settings("quick-submission"))
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 8, bitsPerPixel: 32)!
        let color = NSColor(deviceRed: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        for x in 0..<2 { for y in 0..<2 { bitmap.setColor(color, atX: x, y: y) } }
        let image = bitmap.representation(using: .png, properties: [:])!
        do {
            try model.prefill(text: "  first  ", action: nil)
            try model.prefill(text: nil, action: nil)
            check(model.text == "  first  ", "opening without parameters preserves a prefilled draft")
        } catch { failures.append("valid quick input prefill failed") }
        model.text = ""
        model.attachImage(SnapAIImagePayload(data: image, mimeType: "image/png"))
        do {
            try model.prefill(text: "external", action: nil)
            failures.append("external text must not inherit an old image")
        } catch {
            check((error as? SnapAIIntentError)?.code == "draft_conflict" && model.text.isEmpty && model.imageData == image,
                  "a rejected automation prefill leaves the full attachment intact")
        }
        model.text = "  retained draft  "
        do {
            try model.prefill(text: model.text, action: nil)
            failures.append("matching text must not reuse a previous screenshot")
        } catch {
            check((error as? SnapAIIntentError)?.code == "draft_conflict" && model.imageData == image,
                  "an identical prompt does not authorize reusing the draft image")
        }
        let previousID = model.actionID
        do {
            try model.prefill(text: "external", action: AIAction(name: "different"))
            failures.append("prefill overwrote draft")
        } catch {
            check(model.actionID == previousID && model.text == "  retained draft  ", "prefill changes are atomic")
        }
        model.submit()
        check(model.text == "  retained draft  " && model.imageData == image && !model.didJustSend,
              "missing submission handlers preserve the text and image draft")
        model.onSubmit = { _, _, _, _ in false }
        model.submit()
        check(model.text == "  retained draft  " && model.imageData == image && model.imagePreview != nil &&
              !model.didJustSend && model.transientStatus != nil,
              "privacy rejection preserves the complete draft without a sent confirmation")
        model.onSubmit = { [weak model] _, _, _, _ in
            model?.showTransientStatus("配置服务商后再试")
            return false
        }
        model.submit()
        check(model.transientStatus == "配置服务商后再试" && model.imageData == image,
              "specific refusal feedback survives without losing the draft")
        var accepted: [String] = []
        model.onSubmit = { text, _, submittedImage, _ in
            accepted.append(text)
            if accepted.count == 1 { self.check(submittedImage == image, "the accepted request receives the retained image") }
            return true
        }
        model.submit()
        check(accepted == ["retained draft"] && model.text.isEmpty && model.imageData == nil &&
              model.imagePreview == nil && model.didJustSend && model.transientStatus == nil,
              "only accepted submissions clear the draft and show sent confirmation")
        model.submit()
        check(accepted.count == 1, "a duplicate submit event does not resend an accepted draft")
        await waitUntil("sent feedback finishes") { !model.didJustSend }
        model.text = "next draft"
        model.submit()
        check(accepted == ["retained draft", "next draft"], "a later draft can be submitted normally")
    }

    private func testSavedPanelSizes() async {
        for (name, width, height) in [("legacy-size", 420.0, 360.0), ("custom-size", 720.0, 620.0)] {
            let settings = settings(name)
            settings.panelWidth = width
            settings.panelHeight = height
            let vm = ResultViewModel(settings: settings)
            let controller = FloatingPanelController(vm: vm)
            controller.show()
            guard let window = NSApp.windows.first(where: { ($0.contentView as? NSHostingView<ResultView>)?.rootView.vm === vm }) else {
                failures.append("saved panel dimensions create a visible result window")
                continue
            }
            let visible = window.contentView?.bounds.size ?? .zero
            check(visible.width >= max(480, width) && visible.height >= max(480, height),
                  "legacy dimensions fit the new controls while larger saved dimensions are preserved")
            check(settings.panelWidth == width && settings.panelHeight == height,
                  "opening a result window does not rewrite saved custom dimensions")
            controller.resetSize()
            check(settings.panelWidth == AppSettings.defaultPanelWidth && settings.panelHeight == AppSettings.defaultPanelHeight,
                  "reset restores and persists the default panel dimensions")
            controller.hide()
            await waitUntil("the size-test window closes") { !window.isVisible }
            if window.isVisible { recordWindowDiagnostic(name, window: window, vm: vm) }
        }
    }

    private func testReusableSettingsWindow() async {
        let settings = settings("settings-window")
        let coordinator = WindowCoordinator(settings: settings, onSettingsChange: {})
        coordinator.workspaceInput.model.text = "local draft"
        coordinator.openSettings()
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "SnapAI.SettingsWindow" }) else {
            failures.append("the real WindowCoordinator creates its settings window")
            return
        }
        check(NSApp.activationPolicy() == .regular && coordinator.hasOpenMainWindow, "opening the main window shows its Dock icon")
        window.close()
        check(NSApp.activationPolicy() == .accessory && !coordinator.hasOpenMainWindow, "closing the main window hides Dock without terminating the app")
        coordinator.openSettings()
        try? await Task.sleep(nanoseconds: 60_000_000)
        check(window.isVisible && window.contentViewController != nil,
              "deferred close cleanup cannot erase a settings window reopened immediately")
        window.close()
        await waitUntil("closed settings windows release their hosting controller") { window.contentViewController == nil }
        coordinator.openSettings()
        check(coordinator.workspaceInput.model.text == "local draft", "workspace draft survives window recreation")
        check(window.isVisible && window.contentViewController != nil,
              "a released settings hosting tree can be recreated in the same window")
        window.close()
        await waitUntil("settings closes before lifecycle cycles") { window.contentViewController == nil }
        coordinator.openSettings()
        window.miniaturize(nil)
        await waitUntil("the settings main window can be minimized") { window.isMiniaturized }
        check(coordinator.hasOpenMainWindow && NSApp.activationPolicy() == .regular,
              "a minimized main window retains its Dock entry")
        coordinator.openSettings()
        await waitUntil("reopening settings restores its minimized window") { !window.isMiniaturized && window.isVisible }
        check(!window.isOpaque && window.backgroundColor == .clear,
              "the settings window allows its native backdrop to show through")
        coordinator.showOnboarding()
        guard let onboarding = NSApp.windows.first(where: { $0.contentViewController is NSHostingController<OnboardingView> }) else {
            failures.append("the real coordinator creates an onboarding main window")
            coordinator.closeMainWindows()
            return
        }
        check(!onboarding.isOpaque && onboarding.backgroundColor == .clear,
              "the onboarding main window also uses a transparent backdrop")
        window.close()
        check(onboarding.isVisible && coordinator.hasOpenMainWindow && NSApp.activationPolicy() == .regular,
              "closing settings keeps Dock while another main window remains open")
        coordinator.openSettings()
        onboarding.close()
        check(window.isVisible && coordinator.hasOpenMainWindow && NSApp.activationPolicy() == .regular,
              "closing onboarding keeps Dock while settings remains open")
        coordinator.closeMainWindows()
        check(!coordinator.hasOpenMainWindow && NSApp.activationPolicy() == .accessory,
              "closing all main windows leaves the background app running without Dock")
        let quick = QuickInputController(model: QuickInputModel(settings: settings))
        quick.show()
        check(NSApp.activationPolicy() == .accessory && !coordinator.hasOpenMainWindow,
              "opening a quick panel does not create a main-window Dock entry")
        quick.hide()
        try? await Task.sleep(nanoseconds: 40_000_000)
    }

    private func testProviderIconLibraryAndReorder() {
        let directory = fixtureRoot.appendingPathComponent("icons")
        let library = ProviderIconLibrary(directory: directory)
        do {
            let input = fixtureRoot.appendingPathComponent("icon-fixture.png")
            let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 32,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let fixtureColor = NSColor(deviceRed: 0.2, green: 0.5, blue: 0.8, alpha: 1)
            for x in 0..<64 { for y in 0..<32 { bitmap.setColor(fixtureColor, atX: x, y: y) } }
            try bitmap.representation(using: .png, properties: [:])!.write(to: input)
            let name = try library.add(input)
            try FileManager.default.removeItem(at: input)
            check(library.files == [name], "imported provider icon is available throughout the library")
            check(library.localImage(name) != nil, "imported icon remains readable after the original file is removed")
            if let image = library.localImage(name), let tiff = image.tiffRepresentation,
               let imported = NSBitmapImageRep(data: tiff) {
                check(imported.pixelsWide == 256 && imported.pixelsHigh == 256 &&
                      (imported.colorAt(x: 128, y: 0)?.alphaComponent ?? 1) < 0.01 &&
                      (imported.colorAt(x: 128, y: 128)?.alphaComponent ?? 0) > 0.9,
                      "non-square imported icons keep their aspect ratio with transparent padding")
            } else { failures.append("imported icons can be decoded for aspect-ratio verification") }
            check(ProviderIconLibrary(directory: directory).files == [name], "icon library survives relaunch")
            check(library.localImage("../icon-fixture.png") == nil, "local icons cannot escape the library directory")
            try library.remove(name)
            check(library.files.isEmpty && library.localImage(name) == nil,
                  "removing an icon updates the library and releases its cached image")
            let invalid = fixtureRoot.appendingPathComponent("invalid-image.png")
            try Data("invalid".utf8).write(to: invalid)
            do { _ = try library.add(invalid); check(false, "invalid image must fail import") }
            catch { check(library.files.isEmpty, "invalid image import leaves the library unchanged") }
        } catch { failures.append("icon library runtime: \(error)") }
        let settings = settings("drag-reorder")
        settings.actions = [AIAction(id: "a", name: "A"), AIAction(id: "b", name: "B"), AIAction(id: "c", name: "C")]
        var commits = 0
        let target = SettingsReorderDropModifier(id: "c", items: Binding(get: { settings.actions }, set: { settings.actions = $0 }),
                                                 contentType: .snapAISettingsAction, commit: { commits += 1; _ = settings.save() })
        check(target.moveItem(["com.snapai.settings-action:a"]), "a valid action drag is accepted")
        check(settings.actions.map(\.id) == ["b", "c", "a"] && commits == 1,
              "dragging the first action past the last retains all actions and commits once")
        let first = SettingsReorderDropModifier(id: "b", items: Binding(get: { settings.actions }, set: { settings.actions = $0 }),
                                               contentType: .snapAISettingsAction, commit: { commits += 1; _ = settings.save() })
        check(first.moveItem(["com.snapai.settings-action:a"]), "a last-to-first action drag is accepted")
        check(settings.actions.map(\.id) == ["a", "b", "c"] && commits == 2,
              "dragging the last action before the first preserves the collection")
        let restored = AppSettings.load(defaults: settings.persistenceDefaults, historyStore: settings.persistenceHistoryStore)
        check(restored.actions.map(\.id) == ["a", "b", "c"], "the committed action order survives settings reload")
        check(!target.moveItem(["com.snapai.settings-action:c"]), "dropping an action on itself is rejected")
        check(!target.moveItem(["com.snapai.settings-action:missing"]), "a missing source is rejected")
        check(!target.moveItem(["com.snapai.settings-provider:a"]), "a provider cannot be reordered as an action")
        check(!target.moveItem(["com.snapai.settings-action:a", "com.snapai.settings-action:b"]), "multi-item external drags are rejected")
        check(settings.actions.map(\.id) == ["a", "b", "c"] && commits == 2,
              "same-item and stale drags do not change or commit the collection")

        settings.providers = [
            AIProvider(id: "p1", name: "OpenAI", apiProtocol: .openAI, baseURL: "https://api.openai.com/v1"),
            AIProvider(id: "p2", name: "Anthropic", apiProtocol: .anthropic, baseURL: "https://api.anthropic.com/v1"),
            AIProvider(id: "p3", name: "Google Gemini", apiProtocol: .gemini, baseURL: "https://generativelanguage.googleapis.com/v1beta")
        ]
        var providerCommits = 0
        let providerTarget = SettingsReorderDropModifier(id: "p3",
                                                         items: Binding(get: { settings.providers }, set: { settings.providers = $0 }),
                                                         contentType: .snapAISettingsProvider,
                                                         commit: { providerCommits += 1; _ = settings.save() })
        check(providerTarget.moveItem(["com.snapai.settings-provider:p1"]), "a valid provider drag is accepted")
        check(settings.providers.map(\.id) == ["p2", "p3", "p1"] && providerCommits == 1,
              "dragging a provider reorders fallback priority and commits once")
        let navigation = SettingsNavigationModel(settings: settings)
        navigation.openProvider("p3")
        check(navigation.selectedSection == .provider && navigation.selectedProviderID == "p3",
              "opening a specific provider switches to the independent provider workbench and selects it")
    }

    private func testEscapeOwnership() async {
        let settings = settings("escape")
        let vm = ResultViewModel(settings: settings)
        vm.isPinned = true
        let result = FloatingPanelController(vm: vm)
        result.show()
        guard let resultWindow = NSApp.windows.first(where: { ($0.contentView as? NSHostingView<ResultView>)?.rootView.vm === vm }) else {
            failures.append("the real result controller creates its panel")
            return
        }
        let recorder = EscapeRecorder(frame: NSRect(x: 0, y: 0, width: 240, height: 120))
        let other = NSWindow(contentRect: recorder.frame, styleMask: [.titled], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        other.contentView = recorder
        other.makeKeyAndOrderFront(nil)
        other.makeFirstResponder(recorder)
        postEscape(to: other)
        await waitUntil("another window receives its own Escape event") { recorder.escapeCount == 1 }
        check(resultWindow.isVisible && vm.isPinned, "result Escape monitoring does not unpin or close another window's result")
        resultWindow.makeKeyAndOrderFront(nil)
        postEscape(to: resultWindow)
        await waitUntil("Escape in the result panel unpins it") { !vm.isPinned }
        NSApp.activate(ignoringOtherApps: true)
        await waitUntil("the unpinned result window is active before opening details") { NSApp.isActive && resultWindow.isKeyWindow }
        if !NSApp.isActive || !resultWindow.isKeyWindow {
            recordWindowDiagnostic("escape-active", window: resultWindow, vm: vm)
        }
        await waitUntil("the real result details button appears in the accessibility tree") {
            self.axElement(identifier: "SnapAI.Result.RequestDetails") != nil
        }
        guard let detailsButton = axElement(identifier: "SnapAI.Result.RequestDetails") else {
            recordWindowDiagnostic("escape-details", window: resultWindow, vm: vm)
            failures.append("the visible result window exposes its real details button")
            result.hide()
            other.close()
            return
        }
        if let frame = axFrame(of: detailsButton), !frame.isNull, !frame.isEmpty {
            check(true, "the real details button has a clickable frame")
        } else {
            failures.append("the real details button has a clickable frame")
        }
        axPress(detailsButton)
        await waitUntil("the unpinned result has a real visible popover") {
            vm.showRouteDetails && self.hasVisiblePopover(in: resultWindow)
        }
        postEscape(to: resultWindow)
        await waitUntil("Escape dismisses the actual request-details popover") {
            !self.hasVisiblePopover(in: resultWindow)
        }
        check(resultWindow.isVisible && !vm.isPinned && !vm.showRouteDetails,
              "Escape dismisses details without closing or pinning the unpinned result window")
        postEscape(to: resultWindow)
        await waitUntil("a subsequent result Escape closes its own panel") { !resultWindow.isVisible }

        let quick = QuickInputController(model: QuickInputModel(settings: settings))
        let priorQuick = Set(NSApp.windows.map(\.windowNumber))
        quick.show()
        guard let quickWindow = NSApp.windows.first(where: { !priorQuick.contains($0.windowNumber) && $0 is FloatingPanel }) else {
            failures.append("the real quick-input controller creates its panel")
            other.close()
            return
        }
        other.makeKeyAndOrderFront(nil)
        other.makeFirstResponder(recorder)
        postEscape(to: other)
        await waitUntil("another window keeps Escape while quick input is open") { recorder.escapeCount == 2 }
        check(quickWindow.isVisible, "quick input does not consume Escape for another window")
        quickWindow.makeKeyAndOrderFront(nil)
        postEscape(to: quickWindow)
        await waitUntil("Escape closes its own quick-input panel") { !quickWindow.isVisible }
        quick.hide()
        result.hide()
        other.close()
    }

    private func postEscape(to window: NSWindow) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                    windowNumber: window.windowNumber, context: nil,
                                    characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                    isARepeat: false, keyCode: 53)!
        NSApp.postEvent(event, atStart: false)
    }

    // 同进程 AX 查询必须走 AXUIElement API：NSAccessibility 的 accessibilityChildren
    // 在非激活浮动面板 + SwiftUI 宿主下只暴露结构骨架，不含 identifier 树；
    // 而 AXUIElementCopyAttributeValue 能看到完整树，且同进程 press 不需要 AX 信任。
    private func axAppRoot() -> AXUIElement {
        AXUIElementCreateApplication(NSRunningApplication.current.processIdentifier)
    }

    // AX 树遍历必须是迭代 + 有界的:AppKit 偶发把已访问元素挂回子树(环),
    // 递归版本会一路吃到栈保护页并 SIGSEGV
    // (崩溃报告:Could not determine thread index for stack guard region)。
    /// AX 遍历上限:正常树约 150 节点,留足余量;命中上限按「没找到」处理。
    private static let maximumAXDepth = 64
    private static let maximumAXNodes = 8_192

    private func axFind(_ element: AXUIElement, identifier: String) -> AXUIElement? {
        var pending: [(element: AXUIElement, depth: Int)] = [(element, 0)]
        var visited = 0
        while let (current, depth) = pending.popLast() {
            visited += 1
            guard depth <= Self.maximumAXDepth, visited <= Self.maximumAXNodes else { return nil }
            var idRef: CFTypeRef?
            AXUIElementCopyAttributeValue(current, kAXIdentifierAttribute as CFString, &idRef)
            if (idRef as? String) == identifier { return current }
            var kidsRef: CFTypeRef?
            AXUIElementCopyAttributeValue(current, kAXChildrenAttribute as CFString, &kidsRef)
            for kid in (kidsRef as? [AXUIElement]) ?? [] {
                pending.append((kid, depth + 1))
            }
        }
        return nil
    }

    private func axElement(identifier: String) -> AXUIElement? {
        axFind(axAppRoot(), identifier: identifier)
    }

    private func axFrame(of element: AXUIElement) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef)
        AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef)
        guard let posRef = posRef, let sizeRef = sizeRef else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private func axPress(_ element: AXUIElement) {
        let error = AXUIElementPerformAction(element, kAXPressAction as CFString)
        check(error.rawValue == 0, "the real details button accepts an accessibility press action")
    }

    private func axContainsPopover(_ element: AXUIElement) -> Bool {
        var pending: [(element: AXUIElement, depth: Int)] = [(element, 0)]
        var visited = 0
        while let (current, depth) = pending.popLast() {
            visited += 1
            guard depth <= Self.maximumAXDepth, visited <= Self.maximumAXNodes else { return false }
            var roleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(current, kAXRoleAttribute as CFString, &roleRef)
            if (roleRef as? String) == (kAXPopoverRole as String) { return true }
            var kidsRef: CFTypeRef?
            AXUIElementCopyAttributeValue(current, kAXChildrenAttribute as CFString, &kidsRef)
            for kid in (kidsRef as? [AXUIElement]) ?? [] {
                pending.append((kid, depth + 1))
            }
        }
        return false
    }

    private func hasVisiblePopover(in window: NSWindow) -> Bool {
        axContainsPopover(axAppRoot()) ||
            window.childWindows?.contains(where: { $0.isVisible }) == true
    }

    private func recordWindowDiagnostic(_ name: String, window: NSWindow, vm: ResultViewModel) {
        let matches = (window.contentView as? NSHostingView<ResultView>)?.rootView.vm === vm
        windowDiagnostics.append("DIAG: \(name) visible=\(window.isVisible) alpha=\(window.alphaValue) occluded=\(!window.occlusionState.contains(.visible)) key=\(window.isKeyWindow) active=\(NSApp.isActive) hostVM=\(matches)\n")
    }

    private func finish() async {
        NSApp.windows.forEach { $0.close() }
        NSApp.setActivationPolicy(.accessory)
        RoutingMetricsStore.shared.flushPersistence()
        for suite in suites { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        UserDefaults.standard.removePersistentDomain(forName: "com.snapai.runtime-tests")
        let status = failures.isEmpty ? "PASS" : "FAIL"
        let summary = status + " App runtime smoke: VM replacement, drain isolation, cancel/error side effects, history feedback, quick-input acceptance, saved panel sizes, settings and Dock lifecycle, provider icons and reorder, independent model comparison, composable Shortcuts, five timing points, panel/window races, unpinned popover Escape\n"
        try? (summary + failures.map { "FAIL: \($0)\n" }.joined() + windowDiagnostics.joined()).write(to: resultURL, atomically: true, encoding: .utf8)
        URLProtocol.unregisterClass(StreamFixtureProtocol.self)
        NSApp.terminate(nil)
    }
}

@main
struct AppRuntimeSmokeMain {
    @MainActor static func main() {
        if ImageRecognitionWorker.isWorker { exit(ImageRecognitionWorker.run()) }
        let arguments = ProcessInfo.processInfo.arguments
        guard ProcessInfo.processInfo.environment["SNAPAI_LOGIC_TESTS"] == "1",
              Bundle.main.bundleIdentifier == "com.snapai.runtime-tests",
              let outputIndex = arguments.firstIndex(of: "--results"), arguments.indices.contains(outputIndex + 1),
              let rootIndex = arguments.firstIndex(of: "--fixture-root"), arguments.indices.contains(rootIndex + 1) else {
            fatalError("Run the isolated test bundle with scripts/run-app-runtime-tests.sh")
        }
        _ = URLProtocol.registerClass(StreamFixtureProtocol.self)
        let fixtureRoot = URL(fileURLWithPath: arguments[rootIndex + 1])
        try? Data("\(ProcessInfo.processInfo.processIdentifier)\n".utf8)
            .write(to: fixtureRoot.appendingPathComponent("runtime.pid"), options: .atomic)
        let delegate = AppRuntimeSmokeDelegate(fixtureRoot: fixtureRoot,
                                               resultURL: URL(fileURLWithPath: arguments[outputIndex + 1]))
        let app = NSApplication.shared
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
