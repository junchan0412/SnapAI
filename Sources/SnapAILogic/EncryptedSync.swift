import Foundation
import CryptoKit
import Darwin

/// Encrypted immutable snapshots. Concurrent writers create two heads rather
/// than racing to replace the same file in a cloud-backed directory.
package enum EncryptedSync {
    package enum Scope: String, CaseIterable, Codable { case actions, contexts, routing }
    package struct Library: Codable {
        let actions: [AIAction]
        let favorites: [String]
        let workflows: [ActionWorkflow]
    }
    package struct Projects: Codable {
        let profiles: [ContextProfile]
        let active: String
        let system: String
    }
    package struct Routing: Codable {
        let auto: Bool
        let fallback: Bool
        let preference: AIRoutingPreference
        let adaptive: Bool
        var boundary: FallbackBoundary? = nil
        var errorPolicy: FallbackErrorPolicy? = nil
        var allowedProviders: [String]? = nil
    }
    package struct Snapshot: Identifiable, Codable {
        package let id: UUID
        package let date: Date
        package let scope: Scope
        package let parents: [UUID]
        package let content: Data
    }
    package enum Decision: Equatable { case push, pull, equal, conflict }
    private static let maxBytes = 16_000_000
    private static let domain = Data("SnapAI.EncryptedSync.1".utf8)
    package static func generateKey() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    package static func validateKeyLocation(_ url: URL, outside folder: URL) throws {
        var relation: FileManager.URLRelationship = .other
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        try FileManager.default.getRelationship(&relation, ofDirectoryAt: folder.resolvingSymlinksInPath(), toItemAt: parent)
        guard relation == .other, url.pathExtension == "snapkey" else {
            throw ConversationFailure("请在同步目录外使用 .snapkey 文件。")
        }
    }

    package static func createKey(at url: URL, outside folder: URL) throws -> Data {
        try validateKeyLocation(url, outside: folder)
        let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard descriptor >= 0 else { throw ConversationFailure("请使用新的密钥文件名，并检查目录权限。") }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        let key = generateKey()
        try file.write(contentsOf: key)
        try file.close()
        return key
    }
    package static func capture(_ scope: Scope, settings s: AppSettings) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        switch scope {
        case .actions:
            return try encoder.encode(Library(actions: s.actions, favorites: s.favoriteActionIDs.sorted(), workflows: s.workflows))
        case .contexts:
            return try encoder.encode(Projects(profiles: s.contextProfiles, active: s.activeContextProfileID, system: s.systemPrompt))
        case .routing:
            return try encoder.encode(Routing(auto: s.autoRouteEnabled, fallback: s.fallbackEnabled,
                                              preference: s.routingPreference, adaptive: s.adaptiveRoutes,
                                              boundary: s.fallbackBoundary, errorPolicy: s.fallbackErrorPolicy,
                                              allowedProviders: s.fallbackProviderAllowlist.sorted()))
        }
    }

    package static func apply(_ data: Data, scope: Scope, settings s: AppSettings) throws {
        let decoder = JSONDecoder()
        switch scope {
        case .actions:
            let value = try decoder.decode(Library.self, from: data)
            guard value.actions.count <= AppSettings.importedActionLimit,
                  ActionWorkflow.cleaned(value.workflows) == value.workflows else { throw ConversationFailure("动作或任务流超过本机限制。") }
            let actions = value.actions.isEmpty ? [] : AppSettings.sanitizedImportedActions(value.actions)
            s.actions = actions
            s.workflows = value.workflows
            s.favoriteActionIDs = Set(value.favorites).intersection(actions.map(\.id))
        case .contexts:
            let value = try decoder.decode(Projects.self, from: data)
            guard value.profiles.count <= AppSettings.importedContextProfileLimit else { throw ConversationFailure("上下文包超过本机限制。") }
            let context = AppSettings.sanitizedStoredContextProfiles(value.profiles, activeID: value.active)
            s.contextProfiles = context.profiles
            s.activeContextProfileID = context.activeID
            s.systemPrompt = value.system
        case .routing:
            let value = try decoder.decode(Routing.self, from: data)
            s.autoRouteEnabled = value.auto
            s.fallbackEnabled = value.fallback
            s.fallbackBoundary = value.boundary ?? .allProviders
            s.fallbackErrorPolicy = value.errorPolicy ?? .retryableOnly
            s.fallbackProviderAllowlist = Set((value.allowedProviders ?? []).prefix(32))
            s.routingPreference = value.preference
            s.adaptiveRoutes = value.adaptive
        }
    }

    package static func decide(local: Data, heads: [Snapshot], baseline: UUID?, previous: Data?) -> Decision {
        guard !heads.isEmpty else { return baseline == nil ? .push : .conflict }
        guard heads.count == 1, let head = heads.first else { return .conflict }
        if local == head.content { return .equal }
        if head.id == baseline { return .push }
        if let baseline, local == previous, head.parents.contains(baseline) { return .pull }
        return .conflict
    }

    package static func read(_ folder: URL, key: Data, tracking baselines: Set<UUID> = []) throws -> [Snapshot] {
        guard key.count == 32 else { throw ConversationFailure("需要 32 字节的配对密钥。") }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        var children = Set<UUID>(), versions: [UUID: Snapshot] = [:]
        var parents: [UUID: [UUID]] = [:]
        for url in files where url.pathExtension == "snapvault" {
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard info.isSymbolicLink != true, info.isRegularFile == true, (info.fileSize ?? 0) <= maxBytes else {
                throw ConversationFailure("同步目录含不支持的文件。")
            }
            let box = try AES.GCM.SealedBox(combined: Data(contentsOf: url))
            let data = try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: domain)
            let item = try JSONDecoder().decode(Snapshot.self, from: data)
            parents[item.id] = item.parents
            if !children.contains(item.id) { versions[item.id] = item }
            for parent in item.parents { versions[parent] = nil }
            children.formUnion(item.parents)
        }
        // A device can miss several revisions between checks. Only follow proven ancestry.
        return versions.values.map { head in
            guard !baselines.isEmpty else { return head }
            var pending = head.parents, seen = Set<UUID>()
            while let id = pending.popLast() {
                if seen.insert(id).inserted { pending += parents[id] ?? [] }
            }
            return Snapshot(id: head.id, date: head.date, scope: head.scope,
                            parents: head.parents + baselines.intersection(seen).subtracting(head.parents), content: head.content)
        }.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date }
    }

    @discardableResult
    package static func publish(_ content: Data, scope: Scope, folder: URL, key: Data, replacing heads: [Snapshot]) throws -> Snapshot {
        guard key.count == 32, heads.allSatisfy({ $0.scope == scope }) else { throw ConversationFailure("配对密钥或同步范围不匹配。") }
        let item = Snapshot(id: UUID(), date: Date(), scope: scope, parents: heads.map(\.id), content: content)
        let sealed = try AES.GCM.seal(JSONEncoder().encode(item), using: SymmetricKey(data: key), authenticating: domain)
        guard let data = sealed.combined, data.count <= maxBytes else { throw ConversationFailure("同步快照超过 16 MB。") }
        let destination = folder.appendingPathComponent(item.id.uuidString).appendingPathExtension("snapvault")
        let temporary = folder.appendingPathComponent(".\(item.id).pending")
        try data.write(to: temporary, options: .withoutOverwriting)
        try FileManager.default.moveItem(at: temporary, to: destination)
        return item
    }
}
