import Foundation

/// Packs are data. No scripts, arbitrary endpoints, credentials, or file access.
package struct ExtensionPack: Codable, Identifiable, Equatable {
    package struct Command: Codable, Equatable, Identifiable {
        package let id: String
        package let name: String
        package let prompt: String
        package var translationEngine: TranslationEngine?
        package var targetLanguage: TargetLanguage?
    }
    package enum Permission: String, Codable, CaseIterable { case model, apple, microsoft, google, automation, history }
    package let id: String
    package let name: String
    package let version: Int
    package let permissions: Set<Permission>
    package let commands: [Command]

    package var requiredPermissions: Set<Permission> {
        Set(commands.map { command in
            switch command.translationEngine ?? .ai {
            case .ai: return .model
            case .apple: return .apple
            case .microsoft: return .microsoft
            case .google: return .google
            }
        })
    }

    package static func parse(_ data: Data) throws -> Self {
        guard data.count <= 256_000 else { throw ConversationFailure("扩展文件超过 256 KB。") }
        let pack = try JSONDecoder().decode(Self.self, from: data)
        try pack.validate()
        return pack
    }

    package func validate() throws {
        func validID(_ value: String) -> Bool {
            value.range(of: #"^[a-z0-9][a-z0-9.-]{0,47}$"#, options: .regularExpression) != nil && !value.contains("\n")
        }
        func validName(_ value: String) -> Bool {
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.count <= 60 &&
            value.rangeOfCharacter(from: .controlCharacters) == nil
        }
        guard validID(id), validName(name), version > 0, permissions.subtracting([.automation, .history]) == requiredPermissions,
              (1...16).contains(commands.count), Set(commands.map(\.id)).count == commands.count,
              commands.allSatisfy({ ($0.translationEngine == nil || $0.translationEngine == .ai || $0.prompt == "{{text}}") &&
                  validID($0.id) && validName($0.name) && $0.prompt.count <= 8000 && $0.prompt.contains("{{text}}") })
        else { throw ConversationFailure("请检查扩展标识、名称、版本、引擎权限和 {{text}} 占位符。") }
    }

    package func actionID(_ command: Command) -> String { "extension:\(id):\(command.id)" }
}

package struct InstalledPack: Codable, Identifiable, Equatable {
    package let pack: ExtensionPack
    package var granted: Set<ExtensionPack.Permission>
    package var enabled: Bool
    package var id: String { pack.id }
    package var actions: [AIAction] {
        guard enabled, pack.requiredPermissions.isSubset(of: granted), granted.isSubset(of: pack.permissions) else { return [] }
        return pack.commands.map {
            AIAction(id: pack.actionID($0), name: pack.name + " · " + $0.name, icon: "puzzlepiece.extension",
                     group: pack.name, prompt: $0.prompt, isTranslation: $0.translationEngine != nil,
                     targetLanguage: $0.targetLanguage ?? .auto, translationEngine: $0.translationEngine ?? .ai,
                     saveHistory: granted.contains(.history))
        }
    }
}

extension AppSettings {
    package func install(_ pack: ExtensionPack, grants: Set<ExtensionPack.Permission>) throws {
        try pack.validate()
        guard pack.requiredPermissions.isSubset(of: grants), grants.isSubset(of: pack.permissions) else { throw ConversationFailure("请确认扩展所需的引擎权限。") }
        let installation = InstalledPack(pack: pack, granted: grants, enabled: true)
        if let index = extensions.firstIndex(where: { $0.id == pack.id }) {
            guard pack.version > extensions[index].pack.version else { throw ConversationFailure("已安装相同或更高版本。") }
            extensions[index] = installation
        } else {
            guard extensions.count < 24 else { throw ConversationFailure("最多可安装 24 个扩展。") }
            extensions.append(installation)
        }
    }

    package var automationActions: [AIAction] {
        actions.filter { $0.isEnabled } + extensions.filter { $0.granted.contains(.automation) }.flatMap(\.actions)
    }

    package func permits(_ action: AIAction, automation: Bool = false) -> Bool {
        guard action.id.hasPrefix("extension:") else { return true }
        return extensions.contains { ext in
            guard !automation || ext.granted.contains(.automation) else { return false }
            return ext.actions.contains { current in
                var permitted = current
                // Callers can opt out of history but cannot opt in without a grant.
                if !action.saveHistory { permitted.saveHistory = false }
                if current.isTranslation { permitted.targetLanguage = action.targetLanguage }
                if !current.usesTranslator, let provider = action.providerID, let model = action.modelOverride,
                   ActionWorkflow.Model(providerID: provider, name: model).available(in: self) {
                    permitted.providerID = provider
                    permitted.modelOverride = model
                }
                return permitted == action
            }
        }
    }
}

extension ExtensionPack {
    package static let translationExample = """
    {
      "id": "snapai.translate", "name": "翻译", "version": 1,
      "permissions": ["apple", "microsoft", "google", "automation", "history"],
      "commands": [
        {"id": "apple", "name": "Apple", "translationEngine": "apple", "prompt": "{{text}}"},
        {"id": "microsoft", "name": "微软", "translationEngine": "microsoft", "prompt": "{{text}}"},
        {"id": "google", "name": "谷歌", "translationEngine": "google", "prompt": "{{text}}"}
      ]
    }
    """

    package static let example = """
    {
      "id": "snapai.editor", "name": "文字编辑", "version": 1,
      "permissions": ["model", "automation", "history"],
      "commands": [
        {"id": "headline", "name": "拟定标题", "prompt": "为以下内容拟定三个标题，保留重要数字。{{text}}"},
        {"id": "tasks", "name": "整理待办", "prompt": "列出行动项、负责人和期限，未知项请留空。{{text}}"}
      ]
    }
    """
}
