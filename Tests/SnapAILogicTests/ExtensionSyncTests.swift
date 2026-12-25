import Foundation
#if !SNAPAI_MANUAL_TEST_MAIN
@testable import SnapAILogic
#endif

func testExtensionsAndSync() {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let vault = root.appendingPathComponent("vault", isDirectory: true)
    defer { try? fm.removeItem(at: root) }
    do {
        let source = AppSettings(), target = AppSettings()
        let translators = try ExtensionPack.parse(Data(ExtensionPack.translationExample.utf8))
        let translationSettings = AppSettings()
        expect((try? translationSettings.install(translators, grants: [.model])) == nil, "model grant cannot authorize translation services")
        try translationSettings.install(translators, grants: [.apple, .google, .microsoft])
        let commands = translationSettings.extensions[0].actions
        expect(commands.map(\.translationEngine) == [.apple, .microsoft, .google], "translation extension exposes all engines")
        var selected = commands[0]
        selected.targetLanguage = .french
        expect(translationSettings.permits(selected) && !translationSettings.permits(selected, automation: true), "language changes retain manual-only grants")
        selected.translationEngine = .google
        expect(!translationSettings.permits(selected), "extension cannot change service")
        let legacy = try JSONDecoder().decode(AIAction.self, from: Data(#"{"isTranslation":true}"#.utf8))
        expect(legacy.translationEngine == .ai && !legacy.usesTranslator, "existing translations stay on AI")
        let roundTrip = try JSONDecoder().decode([AIAction].self, from: JSONEncoder().encode(commands))
        expect(roundTrip == commands, "translation engine survives serialization")
        expect(TargetLanguage.auto.resolved(for: "今天天气很好。") == .english &&
               TargetLanguage.auto.resolved(for: "Hello world") == .chinese &&
               TargetLanguage.german.resolved(for: "你好") == .german, "automatic and explicit target language")
        translationSettings.systemPrompt = "private context"
        let payload = RequestSession.initialMessages(settings: translationSettings, action: commands[1], targetLanguage: .auto,
            sourceText: "hello", imageData: nil, imageMimeType: "image/png", sourceContext: .make(appName: "Safari"))
        expect(payload.messages.count == 1 && payload.messages.first?.content == "hello", "translator omits system and source context")
        let pack = try ExtensionPack.parse(Data(ExtensionPack.example.utf8))
        expect((try? source.install(pack, grants: [])) == nil, "model access requires explicit approval")
        expect((try? ExtensionPack.parse(Data(repeating: 0, count: 256_001))) == nil, "extension file size is bounded")
        for invalid in [ExtensionPack.example.replacingOccurrences(of: "tasks", with: "headline"),
                        ExtensionPack.example.replacingOccurrences(of: "{{text}}", with: ""),
                        ExtensionPack.example.replacingOccurrences(of: "automation", with: "unknown")] {
            expect((try? ExtensionPack.parse(Data(invalid.utf8))) == nil, "reject duplicate commands, missing input or unknown grants")
        }
        try source.install(pack, grants: [.model])
        let action = source.extensions[0].actions[0]
        expect(source.enabledActions.contains(action) && !source.automationActions.contains(action), "manual access is independent")
        expect(!action.saveHistory && !source.permits(action, automation: true), "optional grants start off")
        var modified = action
        modified.saveHistory = true
        expect(!source.permits(modified), "options cannot elevate history access")
        expect((try? source.install(pack, grants: [.model, .automation])) == nil, "same version does not replace grants")
        source.extensions[0].granted = [.model, .automation, .history]
        expect(source.permits(action, automation: true) && source.permits(modified), "history can be declined even after granting")
        let restored = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(source))
        expect(restored.extensions == source.extensions, "local settings preserve extension grants")
        let exported = try JSONDecoder().decode(AppSettings.self, from: source.exportConfigurationData() ?? Data())
        expect(exported.extensions.isEmpty, "config export excludes installed packs and permissions")
        source.extensions[0].enabled = false
        expect(!source.permits(action) && !source.enabledActions.contains(modified), "disable removes old action")
        let update = ExtensionPack(id: pack.id, name: pack.name, version: 2, permissions: [.model], commands: pack.commands)
        try source.install(update, grants: [.model])
        expect(source.extensions.count == 1 && !source.permits(modified) && !source.permits(action, automation: true), "upgrade resets optional grants")
        let collision = AIAction(id: "  " + action.id)
        expect(AppSettings.sanitizedImportedActions([collision])[0].id != action.id, "import reserves extension identifiers")

        try fm.createDirectory(at: vault, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("device.snapkey")
        let key = try EncryptedSync.createKey(at: file, outside: vault)
        let mode = try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        expect(mode?.intValue == 0o600 && key.count == 32, "pairing file created owner-only")
        expect((try? EncryptedSync.createKey(at: file, outside: vault)) == nil, "never overwrite a key")
        expect((try? EncryptedSync.createKey(at: vault.appendingPathComponent("bad.snapkey"), outside: vault)) == nil, "pairing file outside vault")
        source.actions = [AIAction(id: "item", name: "custom", prompt: "private template {{text}}")]
        source.favoriteActionIDs = ["item"]
        source.workflows = [ActionWorkflow(name: "report", steps: [.init(actionID: "item"), .init(actionID: action.id)])]
        source.workflows[0].steps[0].model = .init(providerID: "fixture", name: "offline")
        expect(source.workflows[0].steps[0].model?.available(in: target) == false, "unavailable model does not silently resolve by name")
        source.contextProfiles = [ContextProfile(name: "project", content: "private context")]
        source.activeContextProfileID = source.contextProfiles[0].id
        source.systemPrompt = "private system"
        source.adaptiveRoutes = true
        target.localRoutesOnly = true
        let library = try EncryptedSync.capture(.actions, settings: source)
        let first = try EncryptedSync.publish(library, scope: .actions, folder: vault, key: key, replacing: [])
        for scope in EncryptedSync.Scope.allCases {
            let data = try EncryptedSync.capture(scope, settings: source)
            let text = String(decoding: data, as: UTF8.self)
            expect(!text.contains("granted") && !text.contains("providers") && !text.contains("localRoutesOnly"), "scope omits local permissions and providers")
            try EncryptedSync.apply(data, scope: scope, settings: target)
        }
        expect(target.actions == source.actions && target.workflows == source.workflows && target.favoriteActionIDs == source.favoriteActionIDs, "restore action library")
        expect(target.activeContextProfileID == source.activeContextProfileID && target.systemPrompt == source.systemPrompt, "restore project selection")
        expect(target.localRoutesOnly && target.adaptiveRoutes && target.extensions.isEmpty, "local constraints and grants remain local")
        let keyFromDisk = try Data(contentsOf: file)
        let initial = try EncryptedSync.read(vault, key: keyFromDisk)
        expect(initial.first?.content == library, "reopen encrypted directory from pairing file")
        expect((try? EncryptedSync.read(vault, key: EncryptedSync.generateKey())) == nil, "wrong key cannot load snapshot")
        let location = vault.appendingPathComponent(first.id.uuidString + ".snapvault")
        let sealed = try Data(contentsOf: location)
        expect(sealed.range(of: Data("private template".utf8)) == nil, "vault omits cleartext prompts")
        let peer = Data("peer change".utf8)
        expect(EncryptedSync.decide(local: peer, heads: initial, baseline: nil, previous: nil) == .conflict, "first sync never overwrites different data")
        expect(EncryptedSync.decide(local: peer, heads: initial, baseline: first.id, previous: library) == .push, "local-only change uploads")
        let second = try EncryptedSync.publish(peer, scope: .actions, folder: vault, key: key, replacing: initial)
        let third = try EncryptedSync.publish(Data("later".utf8), scope: .actions, folder: vault, key: key, replacing: [second])
        let chain = try EncryptedSync.read(vault, key: key, tracking: [first.id])
        expect(EncryptedSync.decide(local: library, heads: chain, baseline: first.id, previous: library) == .pull, "offline device catches up over multiple revisions")
        expect(EncryptedSync.decide(local: peer, heads: chain, baseline: first.id, previous: library) == .conflict, "both devices edited")
        try EncryptedSync.publish(library, scope: .actions, folder: vault, key: key, replacing: initial)
        let forks = try EncryptedSync.read(vault, key: key)
        expect(forks.count == 2 && EncryptedSync.decide(local: library, heads: forks, baseline: first.id, previous: library) == .conflict, "concurrent writes retain both branches")
        try EncryptedSync.publish(third.content, scope: .actions, folder: vault, key: key, replacing: forks)
        let merged = try EncryptedSync.read(vault, key: key)
        expect(merged.count == 1 && merged.first?.content == third.content, "resolution joins both versions")
        var changed = sealed
        changed[changed.count - 1] ^= 1
        try changed.write(to: location)
        expect((try? EncryptedSync.read(vault, key: key)) == nil, "damaged file stops sync")
    } catch { failures.append("Extension or sync fixture failed: " + error.localizedDescription) }
}
