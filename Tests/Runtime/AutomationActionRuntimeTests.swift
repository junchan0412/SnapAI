import AppKit
import Translation
import Foundation
import SnapAILogic

@MainActor
func runAutomationActionRuntimeTests() async -> [String] {
    var failures: [String] = []
    func check(_ condition: Bool, _ message: String) {
        if !condition { failures.append("Shortcuts: " + message) }
    }
    func content(_ text: String, done: Bool = true) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": text]]]])
        return "data: \(String(decoding: data, as: UTF8.self))\n\n" + (done ? "data: [DONE]\n\n" : "")
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SnapAI-Shortcuts-\(UUID().uuidString)")
    let suite = "com.snapai.shortcuts-runtime.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }
    let settings = AppSettings()
    settings.persistenceDefaults = defaults
    settings.persistenceHistoryStore = HistoryStore(url: root.appendingPathComponent("history.sqlite"))
    let provider = AIProvider(id: "shortcuts-fixture", name: "Offline Shortcuts",
                              baseURL: "https://shortcuts.invalid/v1", apiKey: "fixture",
                              models: [AIModelEntry(name: "gpt-4o-mini")])
    settings.providers = [provider]
    settings.activeProviderID = provider.id
    settings.activeModel = "gpt-4o-mini"
    settings.secretStoreCache = [provider.id: provider.apiKey]
    settings.typewriterSpeed = .slow
    settings.autoRouteEnabled = false
    settings.fallbackEnabled = false
    settings.privacyPreviewEnabled = false
    settings.redactionEnabled = false
    settings.iCloudSyncEnabled = false
    let action = AIAction(name: "Shortcuts fixture", prompt: "{{text}}", replaceByDefault: true, saveHistory: false)
    settings.actions = [action]
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StreamFixtureProtocol.self]
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }

    func prepared(_ text: String, _ action: AIAction) -> PrivacyPreparedSubmission? {
        .passthrough(text: text, saveHistoryEnabled: action.saveHistory,
                     historyContentStorage: settings.historyContentStorage)
    }
    func execute(timeout: TimeInterval = 2, text: String = "fixture input",
                 executingAction: AIAction? = nil) async -> AutomationActionResult {
        do {
            let output = try await AutomationActionExecution(settings: settings, session: session)
                .run(text: text, action: executingAction ?? action, timeout: timeout, prepareSubmission: prepared)
            return AutomationActionResult(text: output)
        } catch { return AutomationActionResult(error: error) }
    }

    do {
        let pack = try ExtensionPack.parse(Data(ExtensionPack.example.utf8))
        try settings.install(pack, grants: [.model])
        let manual = settings.extensions[0].actions[0]
        let denied = await execute(executingAction: manual)
        check(denied.error?.code == "action_unavailable", "manual-only extension is denied by Shortcuts")
        settings.extensions[0].granted.insert(.automation)
        let overridden = try manual.applyingAutomationOptions(.init(providerQuery: provider.id, modelQuery: settings.activeModel), settings: settings)
        check(settings.permits(overridden, automation: true), "authorized step can select an enabled model")
        StreamFixtureProtocol.store.reset([(200, content("extension result"))])
        let granted = await execute(executingAction: overridden)
        check(granted.text == "extension result" && settings.history.isEmpty, "automation grant does not grant history")
        settings.extensions.removeAll()
    } catch { failures.append("Extension automation fixture: " + error.localizedDescription) }
    if ProcessInfo.processInfo.environment["SNAPAI_LOGIC_TESTS"] == "1" {
        var translation = AIAction(name: "Translation fixture", prompt: "private prompt {{text}}",
                                   isTranslation: true, translationEngine: .microsoft, saveHistory: false)
        settings.providers = []
        defer {
            settings.providers = [provider]
            _ = TranslationCredentials().save(for: .microsoft)
            _ = TranslationCredentials().save(for: .google)
        }
        StreamFixtureProtocol.store.reset([(200, #"[{"translations":[{"text":"你好"}]}]"#)])
        _ = TranslationCredentials().save(for: .microsoft)
        let missing = await execute(executingAction: translation)
        check(missing.status == "failed" && StreamFixtureProtocol.store.requests().isEmpty, "missing translation key fails locally")
        check(TranslationCredentials(key: "fixture-azure", region: "EastAsia").save(for: .microsoft), "save isolated Azure fixture")
        settings.localRoutesOnly = true
        let denied = await execute(executingAction: translation)
        check(denied.status == "failed" && StreamFixtureProtocol.store.requests().isEmpty, "local-only rejects cloud translation")
        settings.localRoutesOnly = false
        let microsoft = await execute(text: "Hello world", executingAction: translation)
        let request = StreamFixtureProtocol.store.requests().first
        let input = try? JSONDecoder().decode([[String:String]].self, from: request?.body ?? Data())
        check(microsoft.text == "你好" && request?.url == "https://api.cognitive.microsofttranslator.com/translate?api-version=3.0&to=zh-Hans" &&
              request?.headers["ocp-apim-subscription-key"] == "fixture-azure" && request?.headers["ocp-apim-subscription-region"] == "eastasia" &&
              input == [["Text":"Hello world"]], "Microsoft works without an AI provider and receives only source text")
        translation.translationEngine = .google
        translation.targetLanguage = .chinese
        check(TranslationCredentials(key: "fixture-google").save(for: .google), "save isolated Google fixture")
        StreamFixtureProtocol.store.reset([(200, #"{"data":{"translations":[{"translatedText":"世界"}]}}"#)])
        let google = await execute(text: "world", executingAction: translation)
        let g = StreamFixtureProtocol.store.requests().first
        let body = try? JSONDecoder().decode([String:String].self, from: g?.body ?? Data())
        check(google.text == "世界" && g?.url == "https://translation.googleapis.com/language/translate/v2" &&
              g?.headers["x-goog-api-key"] == "fixture-google" && body == ["target":"zh-CN", "format":"text", "q":"world"],
              "Google uses header credentials and a plain-text request")
        check(translation.actionTemplateAction.aiAction.translationEngine == .google, "library preserves translation engine")
        let vm = ResultViewModel(settings: settings, session: session)
        let oldSystem = settings.systemPrompt
        settings.systemPrompt = "private context"
        let success = #"{"data":{"translations":[{"translatedText":"再次翻译"}]}}"#
        StreamFixtureProtocol.store.reset([(200, success), (200, success)])
        vm.start(text: "world", action: translation)
        for _ in 0..<100 where vm.isGenerating { try? await Task.sleep(for: .milliseconds(10)) }
        vm.retry()
        for _ in 0..<100 where vm.isGenerating { try? await Task.sleep(for: .milliseconds(10)) }
        check(vm.completeText == "再次翻译" && vm.submissionPrivacy?.systemPromptCharacterCount == 0 &&
              vm.comparisonMessages.count == 1 && StreamFixtureProtocol.store.requests().count == 2,
              "retry preview and request contain only translation text")
        settings.systemPrompt = oldSystem
        for status in [403, 429, 200] {
            StreamFixtureProtocol.store.reset([(status, "private server response")])
            let failed = await execute(executingAction: translation)
            check(failed.status == "failed" && failed.error?.message.contains("private") == false && StreamFixtureProtocol.store.requests().count == 1,
                  "translation errors omit server content and never fall back")
        }
        StreamFixtureProtocol.store.resetPlans([.init(chunks: [(1, "late")])])
        let timeout = await execute(timeout: 0.1, executingAction: translation)
        check(timeout.error?.code == "timed_out", "translation obeys automation cancellation")
        if #available(macOS 26.0, *),
           await LanguageAvailability().status(from: .init(identifier: "en"), to: .init(identifier: "zh-Hans")) == .installed {
            translation.translationEngine = .apple
            settings.localRoutesOnly = true
            let apple = await execute(timeout: 30, text: "Hello world", executingAction: translation)
            check(apple.status == "succeeded" && apple.text.contains("世界"), "installed Apple translation via Shortcuts")
            settings.localRoutesOnly = false
        }
    }
    for invalid in [0.0, -1, 601, .nan, .infinity] {
        let rejected = await execute(timeout: invalid)
        check(rejected.error?.code == "invalid_timeout", "invalid timeouts fail before starting a request")
    }
    let blank = await execute(text: "  \n")
    check(blank.error?.code == "empty_input", "direct automation rejects blank input before sending")

    let modelUnavailable = AutomationActionResult(error: SnapAIIntentError.modelUnavailable)
    check(modelUnavailable.error?.code == "model_unavailable" &&
          modelUnavailable.error?.message.contains("供应商和模型名称") == true,
          "model lookup failures return a specific, actionable Shortcuts error")

    let answer = String(repeating: "真正可供下一步使用的正文。", count: 100)
    StreamFixtureProtocol.store.resetPlans([StreamFixturePlan(chunks: [(0.05, content(answer))])])
    let successStart = Date()
    let success = await execute()
    check(success.status == "succeeded" && success.text == answer && success.error == nil,
          "returns the complete AI body rather than a submission acknowledgement")
    check(Date().timeIntervalSince(successStart) < 1,
          "completion does not wait for the slow typewriter presentation")
    check(settings.actionUsageCounts[action.name] == 1 && settings.history.isEmpty,
          "successful execution records usage once and respects disabled history")
    do {
        let decoded = try JSONDecoder().decode(AutomationActionResult.self, from: Data(success.json(actionID: action.id, started: ProcessInfo.processInfo.systemUptime - 1).utf8))
        check(decoded.actionID == action.id && UUID(uuidString: decoded.requestID) != nil && decoded.elapsedMilliseconds >= 999,
              "JSON includes the resolved action and request timing")
        check(decoded.status == "succeeded" && decoded.text == answer,
              "JSON output preserves the exact body for Shortcuts dictionary actions")
    } catch { failures.append("Shortcuts: success JSON cannot be decoded") }

    StreamFixtureProtocol.store.reset([(500, "fixture unavailable")])
    let failed = await execute()
    check(failed.status == "failed" && failed.text.isEmpty && failed.error?.code == "request_failed",
          "HTTP failure returns a structured failure without claiming completed text")
    check(settings.actionUsageCounts[action.name] == 1, "failed requests do not record success usage")

    StreamFixtureProtocol.store.reset([(200, "data: [DONE]\n\n")])
    let empty = await execute()
    check(empty.status == "failed" && empty.text.isEmpty,
          "an empty completed stream is not reported as successful")

    StreamFixtureProtocol.store.resetPlans([
        StreamFixturePlan(chunks: [(0, content("partial", done: false)), (0.3, content("late"))])
    ])
    let timeout = await execute(timeout: 0.04)
    check(timeout.error?.code == "timed_out" && timeout.text.isEmpty,
          "timeout stops the request and returns an actionable error rather than partial success")
    try? await Task.sleep(for: .milliseconds(350))
    check(settings.actionUsageCounts[action.name] == 1,
          "late response after timeout cannot record a completed request")

    StreamFixtureProtocol.store.resetPlans([
        StreamFixturePlan(chunks: [(0, content("partial", done: false)), (0.3, content("late"))])
    ])
    let cancelledTask = Task { await execute() }
    let requestDeadline = Date().addingTimeInterval(2)
    while StreamFixtureProtocol.store.requests().isEmpty, Date() < requestDeadline {
        try? await Task.sleep(for: .milliseconds(5))
    }
    cancelledTask.cancel()
    let cancelled = await cancelledTask.value
    check(cancelled.error?.code == "cancelled" && cancelled.text.isEmpty,
          "Task cancellation resumes the caller with the cancelled code")
    try? await Task.sleep(for: .milliseconds(350))
    check(settings.actionUsageCounts[action.name] == 1,
          "cancelled requests ignore delayed success and do not count usage")

    StreamFixtureProtocol.store.resetPlans([])
    var preparationCount = 0
    let preCancelled = Task { @MainActor in
        do {
            _ = try await AutomationActionExecution(settings: settings, session: session)
                .run(text: "fixture", action: action) { text, action in
                    preparationCount += 1
                    return prepared(text, action)
                }
            return "unexpected success"
        } catch { return SnapAIIntentError.normalized(error).code }
    }
    preCancelled.cancel()
    let preCancelledCode = await preCancelled.value
    check(preCancelledCode == "cancelled" && preparationCount == 0 && StreamFixtureProtocol.store.requests().isEmpty,
          "cancellation before execution does not preview or send a request")

    do {
        _ = try await AutomationActionExecution(settings: settings, session: session)
            .run(text: "fixture", action: action) { _, _ in preparationCount += 1; return nil }
        failures.append("Shortcuts: rejected privacy confirmation unexpectedly succeeded")
    } catch {
        check(SnapAIIntentError.normalized(error).code == "privacy_cancelled" && preparationCount == 1 &&
              StreamFixtureProtocol.store.requests().isEmpty,
              "privacy rejection runs before networking and returns a distinct error")
    }

    settings.providers = []
    let unavailable = await execute()
    check(unavailable.error?.code == "request_failed" && StreamFixtureProtocol.store.requests().isEmpty,
          "synchronous route unavailability resumes the waiter without networking or hanging")
    settings.providers = [provider]

    settings.redactionEnabled = true
    let host = AppDelegate(settings: settings, launchSmokeDirectory: root, launchSmokeToken: "fixture")
    host.submissionPipeline = SubmissionPipeline(host: host)
    let sensitive = "联系 analyst@example.invalid"
    let previousSystemPrompt = settings.systemPrompt
    settings.systemPrompt = "系统 system@example.invalid"
    var templatedAction = action
    templatedAction.prompt = "模板 template@example.invalid: {{text}}"
    var approvedMessages: [ChatMessage] = []
    StreamFixtureProtocol.store.reset([(200, content("redacted answer"))])
    do {
        _ = try await AutomationActionExecution(settings: settings, session: session)
            .run(text: sensitive, action: templatedAction) { text, action in
                let prepared = host.prepareTextForSubmission(text, action: action, imageData: nil)
                approvedMessages = prepared?.messages ?? []
                settings.systemPrompt = "确认后改变的未授权上下文 changed@example.invalid"
                return prepared
            }
        let requests = StreamFixtureProtocol.store.requests()
        let bodies = requests.map { String(decoding: $0.body, as: UTF8.self) }
        check(bodies.count == 1 && !bodies[0].contains("@example.invalid") && bodies[0].contains("联系"),
              "the real submission pipeline redacts source, system and action-template content in the actual payload")
        let object = requests.first.flatMap { try? JSONSerialization.jsonObject(with: $0.body) as? [String: Any] }
        let sentMessages = object?["messages"] as? [[String: String]]
        check(!approvedMessages.isEmpty && sentMessages == approvedMessages.map {
            ["role": $0.role.rawValue, "content": $0.content]
        }, "automation sends the exact approved message snapshot despite later configuration changes")
    } catch { failures.append("Shortcuts: redacted submission failed: \(error.localizedDescription)") }
    settings.systemPrompt = previousSystemPrompt

    let local = AIProvider(id: "shortcuts-local", name: "Local fixture", baseURL: "http://localhost:11434/v1",
                           apiKey: "local-fixture", models: [AIModelEntry(name: "llama3.2")])
    settings.providers = [provider, local]
    settings.autoRouteEnabled = true
    settings.fallbackEnabled = true
    settings.privacyPreviewEnabled = true
    settings.historyContentStorage = .metadataOnly
    check(AIRequestRouter.providerReadiness(local).isReady && settings.prefersLocalModelRoutes,
          "local-first fixture has a request-ready local route and privacy routing enabled")
    StreamFixtureProtocol.store.reset([(500, "local fixture failed"), (200, content("cloud must not run"))])
    let localFailure = await execute()
    let routes = StreamFixtureProtocol.store.requests()
    check(localFailure.status == "failed" && routes.count == 1 && routes.first?.url.contains("localhost") == true,
          "local-first requests cannot silently fall back to the cloud without confirmation; " +
          "status=\(localFailure.status), error=\(localFailure.error?.code ?? "none"): \(localFailure.error?.message ?? "none"), " +
          "requests=\(routes.map(\.url)), actionProvider=\(action.providerID ?? "nil"), actionModel=\(action.modelOverride ?? "nil")")

    var boundAction = action
    boundAction.providerID = provider.id
    boundAction.modelOverride = provider.enabledModelNames.first
    StreamFixtureProtocol.store.reset([(500, "local fixture failed"), (200, content("cloud must not run"))])
    let boundFailure = await execute(executingAction: boundAction)
    let boundRequests = StreamFixtureProtocol.store.requests()
    check(boundFailure.status == "failed" && boundRequests.count == 1 &&
          boundRequests.first?.url.contains("localhost") == true,
          "an action-bound cloud model does not bypass local-first fallback confirmation")

    for fallbackEnabled in [true, false] {
        settings.fallbackEnabled = fallbackEnabled
        StreamFixtureProtocol.store.reset([(200, content("cloud must not run"))])
        let imageVM = ResultViewModel(settings: settings, session: session)
        imageVM.start(text: "image fixture", action: action, imageData: Data([1]))
        check(!imageVM.isGenerating && imageVM.errorMessage?.contains("发送到云端前需要确认") == true &&
              imageVM.requestDiagnostics?.requestRecoveryCode == "fallback-cloud-confirmation-required" &&
              StreamFixtureProtocol.store.requests().isEmpty,
              "an incompatible local image model blocks cloud preflight before networking, fallback=\(fallbackEnabled)")
    }
    settings.fallbackEnabled = true

    var shortContextLocal = local
    shortContextLocal.models[0].metadata.contextTokens = 1
    settings.providers = [provider, shortContextLocal]
    StreamFixtureProtocol.store.reset([(200, content("cloud must not run"))])
    let contextFailure = await execute(text: "A local model cannot fit this request.")
    check(contextFailure.status == "failed" && StreamFixtureProtocol.store.requests().isEmpty,
          "context preflight cannot silently send a local-first request to the cloud")

    var secondLocal = shortContextLocal
    secondLocal.id = "shortcuts-second-local"
    settings.providers = [provider, local, secondLocal]
    StreamFixtureProtocol.store.reset([(500, "first local failed"), (200, content("cloud must not run"))])
    let skippedFallbackFailure = await execute()
    let skippedFallbackRequests = StreamFixtureProtocol.store.requests()
    check(skippedFallbackFailure.status == "failed" && skippedFallbackRequests.count == 1 &&
          skippedFallbackRequests.first?.url.contains("localhost") == true,
          "failure followed by an incompatible local fallback still blocks the later cloud route")

    settings.providers = [provider, local]
    let preparation = ResultRequestPreparationCoordinator(settings: settings).prepare(
        ResultRequestPreparationInput(action: action, sourceText: "fixture",
            history: [ChatMessage(role: .user, content: "fixture")], explicitHasImage: false,
            captureMethod: nil, sourceContext: nil, submissionPrivacy: nil))
    if case .ready(let request) = preparation,
       let localIndex = request.routes.firstIndex(where: \.isLocalEndpoint) {
        settings.providers[1].baseURL = "https://changed-endpoint.invalid/v1"
        let attempt = ResultRouteAttemptCoordinator(settings: settings).prepare(
            index: localIndex, routes: request.routes, diagnostics: request.diagnostics)
        if case .unavailable(let diagnostics, _) = attempt {
            check(diagnostics.requestRecoveryCode == "fallback-cloud-confirmation-required",
                  "the final route check uses the actual configured endpoint")
        } else {
            failures.append("Shortcuts: an endpoint changed from local to cloud bypassed confirmation")
        }
    } else {
        failures.append("Shortcuts: local endpoint change fixture could not prepare its route")
    }

    settings.providers = [provider, local]
    settings.autoRouteEnabled = false
    StreamFixtureProtocol.store.reset([(200, content("explicit cloud answer"))])
    let manualCloud = await execute()
    check(manualCloud.status == "succeeded" && manualCloud.text == "explicit cloud answer" &&
          StreamFixtureProtocol.store.requests().first?.url.contains("shortcuts.invalid") == true,
          "turning off auto routing preserves an explicitly selected cloud model")
    settings.autoRouteEnabled = true
    var disabledLocal = local
    disabledLocal.isEnabled = false
    var unreadyLocal = local
    unreadyLocal.models = []
    for providers in [[provider], [provider, disabledLocal], [provider, unreadyLocal]] {
        settings.providers = providers
        StreamFixtureProtocol.store.reset([(200, content("cloud must not run"))])
        let cloudOnly = await execute()
        check(cloudOnly.status == "failed" && cloudOnly.error?.message.contains("发送到云端前需要确认") == true &&
              StreamFixtureProtocol.store.requests().isEmpty,
              "privacy mode blocks cloud when local providers are absent, disabled or missing enabled models")
    }

    do {
        let error = SnapAIIntentError.timedOut
        let decoded = try JSONDecoder().decode(AutomationActionResult.self,
                                              from: Data(AutomationActionResult(error: error).json().utf8))
        let nsError = error as NSError
        check(decoded.status == "failed" && decoded.text.isEmpty && decoded.error?.code == "timed_out" &&
              nsError.domain == SnapAIIntentError.errorDomain && nsError.userInfo["code"] as? String == "timed_out",
              "JSON and thrown NSError expose the same stable error code")
    } catch { failures.append("Shortcuts: error JSON cannot be decoded") }
    check(settings.requestJournal.entries.contains { $0.status == .cancelled }, "records cancellation separately")
    check(settings.requestJournal.entries.contains { $0.status == .failed }, "records failed requests")
    let run = WorkflowRun()
    let flow = ActionWorkflow(name: "fixture", steps: [.init(actionID: "a", review: true), .init(actionID: "b")])
    func settle() async {
        for _ in 0..<100 where run.phase == .running { try? await Task.sleep(for: .milliseconds(5)) }
    }
    run.input = "source"
    run.start(flow) { step, input in step.actionID + input }
    await settle()
    check(run.phase == .review && run.value == "asource" && run.outputs.count == 1, "pauses at confirmation")
    run.value = "edited"
    run.advance { _, _ in throw SnapAIIntentError.timedOut }
    await settle()
    check(run.phase == .failed(SnapAIIntentError.timedOut.message) && run.index == 1, "failure keeps the checkpoint")
    run.advance { _, _ in try? await Task.sleep(for: .seconds(1)); return "late" }
    await Task.yield()
    run.stop()
    check(run.phase == .stopped && run.value == "edited", "cancel retains reviewed text")
    run.advance { step, input in step.actionID + input }
    await settle()
    check(run.phase == .done && run.outputs == ["asource", "bedited"], "retry resumes without repeating successful steps")
    check(run.details.map { $0.input } == ["source", "edited"] && run.details.allSatisfy { $0.milliseconds >= 0 }, "keeps input and elapsed time for each completed step")
    run.reset()
    check(run.phase == .idle && run.outputs.isEmpty && run.details.isEmpty, "reset clears intermediate outputs")
    return failures
}
