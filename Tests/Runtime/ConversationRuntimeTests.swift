import Foundation
import SnapAILogic

@MainActor
func runConversationRuntimeTests() async -> [String] {
    var failures: [String] = []
    func check(_ value: Bool, _ message: String) {
        if !value { failures.append("Conversation: " + message) }
    }
    func wait(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline { try? await Task.sleep(nanoseconds: 5_000_000) }
        check(condition(), "request completes")
    }
    func response(_ text: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": text]]]])
        return "data: \(String(decoding: data, as: UTF8.self))\n\ndata: [DONE]\n\n"
    }
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SnapAI-ConversationRuntime-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let suite = "com.snapai.conversation-runtime.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = AppSettings()
    settings.persistenceDefaults = defaults
    settings.persistenceHistoryStore = HistoryStore(url: root.appendingPathComponent("history.sqlite"))
    settings.persistenceConversationStore = ConversationStore(url: root.appendingPathComponent("sessions.sqlite"))
    let provider = AIProvider(id: "conversation-fixture", name: "Fixture", baseURL: "https://snapai-app.test/v1",
        apiKey: "fixture-key", models: [AIModelEntry(name: "fixture-model")])
    settings.providers = [provider]
    settings.activeProviderID = provider.id
    settings.activeModel = "fixture-model"
    settings.secretStoreCache = [provider.id: provider.apiKey]
    settings.typewriterSpeed = .off
    settings.autoRouteEnabled = false
    settings.fallbackEnabled = false
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StreamFixtureProtocol.self]
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    let vm = ResultViewModel(settings: settings, session: session)
    let action = AIAction(name: "Conversation fixture", prompt: "{{text}}", saveHistory: true)
    StreamFixtureProtocol.store.reset([(200, response("first answer")), (200, response("second answer")),
                                       (200, response("branch answer")), (200, response("resend answer"))])
    let image = Data([1, 2, 3, 4])
    vm.start(text: "OCR original", action: action, retainedImageData: image, retainedImageMimeType: "image/jpeg")
    await wait { !vm.isGenerating }
    vm.followUp = "second question"
    vm.sendFollowUp()
    await wait { !vm.isGenerating }
    guard let original = vm.conversationSession else { return failures + ["Conversation missing"] }
    check(original.messages.filter { $0.role != .system }.count == 4, "all turns retained")
    check(original.sourceImageData == image && original.sourceImageWasSubmitted == false, "OCR-only image retained separately")
    do {
        let restored = try settings.persistenceConversationStore.load(id: original.id).get()!
        let requestCount = StreamFixtureProtocol.store.requests().count
        var writes = 0
        vm.onReplace = { _, _ in writes += 1 }
        vm.onAppend = { _ in writes += 1 }
        vm.restoreConversation(restored)
        check(vm.completeText == "second answer" && StreamFixtureProtocol.store.requests().count == requestCount,
              "restore displays saved output without any network request")
        check(vm.charCount == "second answer".count, "restored character count matches saved output")
        vm.replaceOriginal()
        vm.appendToDocument()
        check(writes == 0, "restore cannot write into a stale document")
        let firstAnswer = original.messages.first { $0.role == .assistant }!
        vm.branchConversation(through: firstAnswer.id)
        check(vm.conversationSession?.parentSessionID == original.id && vm.completeText == "first answer", "branch opens selected prefix")
        vm.compressConversation(through: firstAnswer.id, summary: "confirmed summary")
        let project = ContextProfile(name: "test", content: "pinned-project")
        let other = ContextProfile(name: "global", content: "unrelated-project")
        settings.contextProfiles = [project, other]
        settings.activeContextProfileID = other.id
        vm.setMemory(project: project.id, notes: [TaskMemory(text: "confirmed-memory", sourceID: firstAnswer.id)])
        vm.followUp = "branch question"
        vm.sendFollowUp()
        await wait { !vm.isGenerating }
        let body = try JSONSerialization.jsonObject(with: StreamFixtureProtocol.store.requests().last!.body) as! [String: Any]
        let payload = body["messages"] as! [[String: Any]]
        let contents = payload.compactMap { $0["content"] as? String }.joined(separator: "\n")
        check(contents.contains("confirmed-memory") && contents.contains("pinned-project") && !contents.contains("unrelated-project"),
              "approved notes and the bound project reach the actual HTTP request")
        let journal = settings.requestJournal.entries
        check(journal.count == 3 && journal[0].status == .succeeded && !journal[0].routes.isEmpty, "collects route attempts")
        let report = String(decoding: try RequestJournal.export(journal), as: UTF8.self)
        check(report.contains("model-1") && !report.contains("confirmed-memory") && !report.contains("branch question"), "export omits content")
        vm.setMemory(project: "", notes: [])
        let after = vm.conversationFollowUpMessages(assistantText: "", userText: "next")
        check(!after.contains { $0.content.contains("confirmed-memory") || $0.content.contains("pinned-project") }, "removed notes do not leak")
        check(contents.contains("confirmed summary") && contents.contains("branch question") && !contents.contains("OCR original"),
              "compressed follow-up sends only approved summary and new question")
        check(vm.conversationSession?.messages.first(where: { $0.role == .user })?.content == "OCR original", "compression preserves original turns")
        check((try settings.persistenceConversationStore.load(id: original.id).get()) == original, "branch does not modify original")
        vm.disableConversationCompression()
        check(vm.conversationSession?.activeCompression == nil, "compression is reversible")
        vm.resendEdited()
        await wait { !vm.isGenerating }
        let resend = try JSONSerialization.jsonObject(with: StreamFixtureProtocol.store.requests().last!.body) as! [String: Any]
        check((resend["messages"] as? [[String: Any]])?.last?["content"] is String, "OCR-only resend does not upload retained image")
        settings.historyContentStorage = .metadataOnly
        check(settings.save(), "privacy change persists")
        check((try settings.persistenceConversationStore.list(limit: 50).get()).isEmpty, "metadata-only clears sessions and image BLOBs")
        settings.historyContentStorage = .full
        _ = vm.persistConversation()
        check(settings.clearHistory(), "clear all history succeeds")
        check((try settings.persistenceConversationStore.list(limit: 50).get()).isEmpty, "clear history also removes sessions")
    } catch { failures.append("Conversation runtime: \(error)") }
    do {
        let pack = try ExtensionPack.parse(Data(ExtensionPack.example.utf8))
        try settings.install(pack, grants: [.model])
        let command = settings.extensions[0].actions[0]
        StreamFixtureProtocol.store.reset([(200, response("private result"))])
        vm.start(text: "test", action: command)
        await wait { !vm.isGenerating }
        check(vm.completeText == "private result" && settings.history.isEmpty, "extension without history grant")
        settings.extensions[0].enabled = false
        vm.followUp = "preserve draft"
        vm.sendFollowUp()
        vm.retry()
        check(vm.completeText == "private result" && vm.followUp == "preserve draft" && StreamFixtureProtocol.store.requests().count == 1,
              "disabled extension preserves the answer and draft without making a new request")
        let folder = root.appendingPathComponent("cloud", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let key = EncryptedSync.generateKey()
        let sync = SyncSession()
        sync.folder = folder
        sync.key = key
        sync.scopes = [.contexts]
        var reloads = 0
        settings.systemPrompt = "first"
        sync.sync(settings) { reloads += 1 }
        await wait { !sync.busy }
        let original = try EncryptedSync.read(folder, key: key)
        let peer = AppSettings()
        peer.systemPrompt = "second"
        let data = try EncryptedSync.capture(.contexts, settings: peer)
        try EncryptedSync.publish(data, scope: .contexts, folder: folder, key: key, replacing: original)
        sync.sync(settings) { reloads += 1 }
        await wait { !sync.busy }
        check(settings.systemPrompt == "second" && reloads == 1, "remote-only change saved and applied")
        let latest = try EncryptedSync.read(folder, key: key)
        peer.systemPrompt = "third"
        settings.systemPrompt = "local"
        let remote = try EncryptedSync.publish(EncryptedSync.capture(.contexts, settings: peer), scope: .contexts, folder: folder, key: key, replacing: latest)
        sync.sync(settings) { reloads += 1 }
        await wait { !sync.busy }
        check(sync.conflicts[.contexts]?.first?.id == remote.id && settings.systemPrompt == "local", "conflict waits for a choice")
        settings.systemPrompt = "edited after preview"
        sync.sync(settings, choice: (.contexts, remote)) { reloads += 1 }
        await wait { !sync.busy }
        check(settings.systemPrompt == "edited after preview" && reloads == 1, "stale choice cannot overwrite newer edits")
        sync.sync(settings, choice: (.contexts, remote)) { reloads += 1 }
        await wait { !sync.busy }
        check(settings.systemPrompt == "third" && sync.conflicts.isEmpty && reloads == 2, "confirmed cloud choice applies")
    } catch { failures.append("Extension and sync runtime: " + error.localizedDescription) }

    let fallbackProvider = AIProvider(id: "manual-fallback",
                                      name: "Fallback fixture",
                                      baseURL: "https://fallback.snapai-app.test/v1",
                                      apiKey: "fixture-fallback-key",
                                      models: [AIModelEntry(name: "gpt-6.1-sol")])
    let selectedProvider = AIProvider(id: "manual-selected",
                                      name: "Selected fixture",
                                      baseURL: "https://selected.snapai-app.test/v1",
                                      apiKey: "fixture-selected-key",
                                      models: [AIModelEntry(name: "gpt-6.1-sol")])
    let pinnedSettings = AppSettings()
    pinnedSettings.providers = [fallbackProvider, selectedProvider]
    pinnedSettings.activeProviderID = fallbackProvider.id
    pinnedSettings.activeModel = "gpt-6.1-sol"
    pinnedSettings.secretStoreCache = [
        fallbackProvider.id: fallbackProvider.apiKey,
        selectedProvider.id: selectedProvider.apiKey
    ]
    pinnedSettings.fallbackEnabled = true
    pinnedSettings.autoRouteEnabled = false
    pinnedSettings.typewriterSpeed = .off
    let pinnedConfiguration = URLSessionConfiguration.ephemeral
    pinnedConfiguration.protocolClasses = [StreamFixtureProtocol.self]
    let pinnedSession = URLSession(configuration: pinnedConfiguration)
    defer { pinnedSession.invalidateAndCancel() }
    let pinnedVM = ResultViewModel(settings: pinnedSettings, session: pinnedSession)
    let pinnedAction = AIAction(name: "Pinned route fixture", prompt: "{{text}}", saveHistory: false)
    StreamFixtureProtocol.store.reset([(200, response("initial answer"))])
    pinnedVM.start(text: "manual route", action: pinnedAction)
    await wait { !pinnedVM.isGenerating }
    pinnedSettings.activate(providerID: selectedProvider.id, model: "gpt-6.1-sol")
    let fallbackAnswer = response("fallback must not run")
    let forbiddenBody = #"{"error":{"message":"client not allowed","type":"permission_error"}}"#
    StreamFixtureProtocol.store.reset([(403, forbiddenBody), (200, fallbackAnswer)])
    pinnedVM.regenerate(providerID: selectedProvider.id, modelName: "gpt-6.1-sol")
    await wait { !pinnedVM.isGenerating }
    let pinnedRequests = StreamFixtureProtocol.store.requests()
    check(pinnedRequests.count == 1
          && pinnedRequests.first?.url.contains("selected.snapai-app.test") == true,
          "manual retry sends only to the selected provider even when fallback is enabled")
    check(pinnedVM.errorMessage != nil && pinnedVM.completeText.isEmpty,
          "a selected-provider 403 remains visible instead of showing fallback output")
    StreamFixtureProtocol.store.reset([(503, forbiddenBody), (200, fallbackAnswer)])
    pinnedVM.retry()
    await wait { !pinnedVM.isGenerating }
    check(StreamFixtureProtocol.store.requests().count == 1, "ordinary retry keeps manual model pinned")
    pinnedVM.allowsSelectedModelFallback = true
    StreamFixtureProtocol.store.reset([(503, forbiddenBody), (200, response("allowed fallback"))])
    pinnedVM.retry()
    await wait { !pinnedVM.isGenerating }
    check(StreamFixtureProtocol.store.requests().count == 2 && pinnedVM.completeText == "allowed fallback",
          "one-time fallback opt-in tries another provider after a transient failure")
    let journal = pinnedSettings.requestJournal.entries.first
    check(journal?.routes.last?.provider == fallbackProvider.name && journal?.routeSummary?.contains("已回退") == true,
          "journal identifies the actual provider and fallback")
    StreamFixtureProtocol.store.reset([(503, forbiddenBody), (200, fallbackAnswer)])
    pinnedVM.retry()
    await wait { !pinnedVM.isGenerating }
    check(StreamFixtureProtocol.store.requests().count == 1 && !pinnedVM.allowsSelectedModelFallback,
          "fallback permission is consumed and does not carry over to another retry")
    let anonymous = String(decoding: (try? RequestJournal.export(pinnedSettings.requestJournal.entries)) ?? Data(), as: UTF8.self)
    check(!anonymous.contains(selectedProvider.name) && !anonymous.contains(fallbackProvider.name),
          "anonymous export omits provider names and route summaries")
    let tester = ConnectionTester()
    StreamFixtureProtocol.store.reset([(200, #"{"data":[{"id":"gpt-6.1-sol"}]}"#), (403, forbiddenBody)])
    tester.verifyModels(providerID: selectedProvider.id, names: ["gpt-6.1-sol"],
                        settings: pinnedSettings, session: pinnedSession)
    await wait { !tester.isTestingAny }
    check(pinnedSettings.providers.last?.models.first?.verification?.status == .denied,
          "batch model verification records a provider-scoped outcome")
    check(tester.catalogSummary(for: selectedProvider)?.contains("1/1") == true,
          "catalog listing and permission rejection remain separate")
    pinnedSettings.providers[1].models.append(AIModelEntry(name: "disabled-probe", enabled: false))
    StreamFixtureProtocol.store.reset([(404, "no catalog"), (403, forbiddenBody), (200, "{}")])
    tester.verifyModels(providerID: selectedProvider.id, names: ["gpt-6.1-sol", "disabled-probe"],
                        settings: pinnedSettings, session: pinnedSession)
    await wait { !tester.isTestingAny }
    check(StreamFixtureProtocol.store.requests().count == 3
          && pinnedSettings.providers[1].models[0].verification?.status == .denied
          && pinnedSettings.providers[1].models[1].verification?.status == .available
          && !pinnedSettings.providers[1].models[1].enabled,
          "batch continues after catalog and model denial without enabling disabled models")
    StreamFixtureProtocol.store.reset([(200, "{}")])
    tester.verifyModels(providerID: selectedProvider.id, names: ["gpt-6.1-sol"],
                        settings: pinnedSettings, session: pinnedSession)
    tester.cancel(providerID: selectedProvider.id)
    await Task.yield()
    check(!tester.isTestingAny && StreamFixtureProtocol.store.requests().isEmpty,
          "cancel stops a pending batch before it transmits")
    tester.verifyModels(providerID: selectedProvider.id, names: ["gpt-6.1-sol"],
                        settings: pinnedSettings, session: pinnedSession)
    pinnedSettings.providers[1].customUserAgent = "Changed fixture configuration"
    await wait { !tester.isTestingAny }
    check(StreamFixtureProtocol.store.requests().isEmpty
          && tester.catalogSummary(for: pinnedSettings.providers[1]) == nil,
          "changed configuration invalidates catalog results and aborts the stale pending batch")

    return failures
}
