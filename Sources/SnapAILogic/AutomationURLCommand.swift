import Foundation

public struct AutomationRunOptions: Equatable {
    public var providerQuery: String? = nil
    public var modelQuery: String? = nil
    public var saveHistory: Bool? = nil
    public var targetLanguage: TargetLanguage? = nil
    public var replaceByDefault: Bool? = nil

    public static let empty = AutomationRunOptions()

    public init(providerQuery: String? = nil,
                modelQuery: String? = nil,
                saveHistory: Bool? = nil,
                targetLanguage: TargetLanguage? = nil,
                replaceByDefault: Bool? = nil) {
        self.providerQuery = providerQuery
        self.modelQuery = modelQuery
        self.saveHistory = saveHistory
        self.targetLanguage = targetLanguage
        self.replaceByDefault = replaceByDefault
    }

    public var hasOverrides: Bool {
        providerQuery != nil ||
        modelQuery != nil ||
        saveHistory != nil ||
        targetLanguage != nil ||
        replaceByDefault != nil
    }
}

public struct AutomationHistoryContextOptions: Equatable {
    public var name: String? = nil
    public var maxEntries: Int? = nil
    public var maxFieldCharacters: Int? = nil

    public static let empty = AutomationHistoryContextOptions()

    public init(name: String? = nil,
                maxEntries: Int? = nil,
                maxFieldCharacters: Int? = nil) {
        self.name = name
        self.maxEntries = maxEntries
        self.maxFieldCharacters = maxFieldCharacters
    }
}

package struct AutomationModelSelection: Equatable {
    package var providerID: String
    package var modelName: String

    static func provider(_ query: String, in settings: AppSettings) -> AIProvider? {
        let enabled = settings.providers.filter(\.isEnabled)
        if let exact = enabled.first(where: { $0.id == query }) { return exact }
        let matches = enabled.filter { $0.id.automationMatches(query) || $0.name.automationMatches(query) }
        return matches.count == 1 ? matches.first : nil
    }

    package static func resolve(providerQuery: String?, modelQuery: String?, settings: AppSettings) -> Self? {
        guard let model = modelQuery?.trimmedNonEmpty else { return nil }
        var entries = settings.switchableEntries
        if let providerQuery {
            guard let provider = provider(providerQuery, in: settings) else { return nil }
            entries.removeAll { $0.provider.id != provider.id }
        }
        let exact = entries.filter { $0.model == model }
        let matches = exact.isEmpty ? entries.filter { $0.model.automationMatches(model) } : exact
        guard matches.count == 1, let match = matches.first else { return nil }
        return Self(providerID: match.provider.id, modelName: match.model)
    }
}

private struct AutomationModelPathSelection {
    var providerQuery: String?
    var modelQuery: String?
}

package struct AutomationContextSelection: Equatable {
    package var profileID: String

    package static func resolve(profileQuery: String?, settings: AppSettings) -> AutomationContextSelection? {
        guard let profileQuery = profileQuery?.trimmedNonEmpty else { return nil }
        let enabled = settings.contextProfiles.filter { $0.isEnabled && $0.content.trimmedNonEmpty != nil }
        if let exact = enabled.first(where: { $0.id == profileQuery }) { return Self(profileID: exact.id) }
        let matches = enabled.filter { $0.id.automationMatches(profileQuery) || $0.name.automationMatches(profileQuery) }
        guard matches.count == 1, let profile = matches.first else { return nil }
        return AutomationContextSelection(profileID: profile.id)
    }
}

package enum AutomationActionSelection {
    package static func resolve(query: String?, actions: [AIAction]) -> AIAction? {
        let enabled = actions.filter(\.isEnabled)
        guard let query = query?.trimmedNonEmpty else { return enabled.first }
        if let exact = enabled.first(where: { $0.id == query }) { return exact }
        let matches = enabled.filter { $0.id.automationMatches(query) || $0.name.automationMatches(query) }
        return matches.count == 1 ? matches.first : nil
    }
}

package enum AutomationSettingsSectionSelection {
    package static func resolve(_ query: String?, fallback: SettingsSection) -> SettingsSection {
        lookup(query) ?? fallback
    }

    static func lookup(_ query: String?) -> SettingsSection? {
        guard let key = query?.trimmedNonEmpty?.automationLookupKey else { return nil }
        switch key {
        case "workflow", "任务流": return .workflow
        case "activity", "请求记录": return .activity
        case "extensions", "扩展与同步": return .extensions
        case "workspace", "home", "工作台", "首页":
            return .workspace
        case "ai", "model", "models", "routing", "route", "autoroute", "fallback", "llm", "api", "apikey", "keychain", "ai模型", "模型", "路由":
            return .model
        case "provider", "providers", "endpoint", "endpoints", "key", "keys", "供应商", "服务商", "端点":
            return .provider
        case "actions", "action", "prompt", "prompts", "hotkey", "hotkeys", "shortcut", "shortcuts", "keyboardshortcut", "keyboardshortcuts", "动作", "快捷键", "提示词":
            return .actions
        case "history", "histories", "historyrecords", "record", "records", "log", "logs", "历史", "历史记录":
            return .history
        case "context", "contexts", "上下文", "上下文中心": return .context
        case "general", "privacy", "icloud", "sync", "display", "dock", "typewriter", "redaction", "通用", "隐私":
            return .general
        case "permission", "permissions", "permissionscreenrecording", "permissionscreencapture", "permissionaccessibility", "accessibility", "screen", "screenrecording", "screencapture", "launchatlogin", "loginitem", "startup", "权限", "辅助功能", "屏幕录制", "开机启动":
            return .permission
        default:
            return SettingsSection.allCases.first {
                $0.rawValue.automationLookupKey == key
            }
        }
    }
}

package enum AutomationRoutingPreferenceSelection {
    package static func resolve(_ query: String?) -> AIRoutingPreference? {
        guard let key = query?.trimmedNonEmpty?.automationLookupKey else { return nil }
        switch key {
        case "fast", "fastest", "speed", "speedfirst", "cheap", "cost", "最快", "速度":
            return .fastest
        case "balanced", "balance", "default", "normal", "均衡", "默认":
            return .balanced
        case "quality", "best", "bestquality", "smart", "reasoning", "最佳质量", "质量":
            return .quality
        default:
            return AIRoutingPreference.allCases.first {
                $0.rawValue.automationLookupKey == key
            }
        }
    }
}

package enum AutomationWorkModeSelection {
    package static func resolve(_ query: String?) -> WorkModePreset? {
        guard let key = query?.trimmedNonEmpty?.automationLookupKey else { return nil }
        switch key {
        case "standard", "default", "normal", "balanced", "daily", "常规", "标准", "默认", "日常":
            return .standard
        case "privacy", "private", "safe", "secure", "safety", "隐私", "安全":
            return .privacy
        case "speed", "fast", "fastest", "quick", "quickly", "performance", "极速", "快速", "最快", "性能":
            return .speed
        case "quality", "best", "bestquality", "smart", "reasoning", "质量", "最佳", "最佳质量", "推理":
            return .quality
        default:
            return WorkModePreset.allCases.first {
                $0.rawValue.automationLookupKey == key ||
                $0.shortTitle.automationLookupKey == key ||
                $0.title.automationLookupKey == key
            }
        }
    }
}

package enum AutomationTypewriterSpeedSelection {
    package static func resolve(_ query: String?) -> TypewriterSpeed? {
        guard let key = query?.trimmedNonEmpty?.automationLookupKey else { return nil }
        switch key {
        case "off", "none", "disable", "disabled", "0", "关闭", "关":
            return .off
        case "slow", "slower", "1", "慢":
            return .slow
        case "normal", "standard", "standardspeed", "default", "2", "标准", "默认":
            return .normal
        case "fast", "faster", "3", "快":
            return .fast
        default:
            return TypewriterSpeed.allCases.first {
                $0.rawValue.automationLookupKey == key
            }
        }
    }
}

package enum AutomationWriteBackPolicy {
    case url
    case capturedSelection(action: AIAction)

    package var autoReplaceEnabled: Bool {
        switch self {
        case .url: return false
        case .capturedSelection(let action): return action.replaceByDefault
        }
    }
}

public enum AutomationURLParseError: LocalizedError, Equatable {
    case malformedURL
    case unsupportedScheme
    case unsupportedCommand
    case unsupportedParameter(String)
    case invalidBooleanValue(String)
    case invalidTargetLanguage
    case invalidRoutingPreference
    case invalidWorkMode
    case invalidTypewriterSpeed
    case invalidLimit(String)
    case conflictingParameter(String)
    case invalidSection
    case invalidToggle
    case emptyParameter(String)
    case ambiguousOperation
    case filteredClear
    case missingModel
    case missingText

    public var errorDescription: String? {
        switch self {
        case .malformedURL: return "链接格式无效。请使用 snapai:// 开头，并对正文中的 & 和 # 进行 URL 编码。"
        case .unsupportedScheme: return "请使用 snapai:// 开头的链接。"
        case .unsupportedCommand: return "命令或路径无效。试试 snapai://quick-input 或 snapai://settings/actions。"
        case .unsupportedParameter(let name): return "当前命令不支持参数「\(name)」。请检查拼写和命令名称。"
        case .invalidBooleanValue(let name): return "参数 \(name) 请填写 true 或 false。"
        case .invalidTargetLanguage: return "目标语言 lang 支持 auto、zh、en、ja、ko、fr、de、es。"
        case .invalidRoutingPreference: return "路由 preference 支持 fastest、balanced、quality。"
        case .invalidWorkMode: return "工作模式 mode 支持 standard、privacy、speed、quality。"
        case .invalidTypewriterSpeed: return "动画速度 speed 支持 off、slow、normal、fast。"
        case .invalidLimit(let name): return "参数 \(name) 需要正整数，例如 12。"
        case .conflictingParameter(let name): return "参数 \(name) 重复或与路径冲突，请只保留一个值。"
        case .invalidSection: return "设置分区可用 workspace、context、model、provider、actions、history、general、permission。"
        case .invalidToggle: return "开关支持 privacy-preview、redaction、history-metadata、auto-route 和 fallback。例如 snapai://toggle/privacy-preview/on。"
        case .emptyParameter(let key): return "参数 \(key) 不能为空。请填写内容或移除该参数。"
        case .ambiguousOperation: return "每次只能执行一种历史操作。请分别使用 history/export、history/context 或 history/clear。"
        case .filteredClear: return "清空历史不支持筛选。要查看匹配记录，请移除 clear。要清空全部记录，请使用 snapai://history/clear 并在应用中确认。"
        case .missingModel: return "请指定已启用的模型。同名模型需要指定供应商，例如 snapai://model?provider=OpenAI&model=gpt-4o。"
        case .missingText: return "请填写有效正文，例如 snapai://run?text=Hello。只想打开输入框时请省略 text 和处理选项。"
        }
    }
}

public enum AutomationURLCommand: Equatable {
    case run(actionQuery: String?, text: String, options: AutomationRunOptions = .empty)
    case openQuickInput(text: String?, actionQuery: String? = nil)
    case openSettings(section: String?)
    case openHistory
    case searchHistory(HistoryFilterCriteria)
    case clearHistory
    case copyHistoryMarkdown(criteria: HistoryFilterCriteria = HistoryFilterCriteria())
    case createHistoryContext(criteria: HistoryFilterCriteria = HistoryFilterCriteria(),
                              options: AutomationHistoryContextOptions = .empty)
    case openCommandPalette
    case openPermissionHealth
    case copyBriefPermissionDiagnostics
    case copyPermissionDiagnostics
    case copyPermissionRecoverySuggestions
    case revealInstallLog
    case copyInstallLogPath
    case switchModel(providerQuery: String?, modelQuery: String)
    case switchContext(profileQuery: String?)
    case copyContext(profileQuery: String?)
    case copyEffectiveSystemPrompt
    case copyContextStatus
    case clearContext
    case setToggle(SettingsToggleCommand, enabled: Bool?)
    case setRoutingPreference(AIRoutingPreference?)
    case setWorkMode(WorkModePreset?)
    case setDockIcon(Bool?)
    case setLoginItem(Bool?)
    case setTypewriterSpeed(TypewriterSpeed?)
    case checkUpdates

    /// Creates a link to a specific action without including the caller’s selection or clipboard.
    public static func quickInputURL(actionID: String) throws -> URL {
        guard let id = actionID.trimmedNonEmpty else { throw AutomationURLParseError.emptyParameter("actionID") }
        var link = URLComponents()
        link.scheme = "snapai"
        link.host = "quick-input"
        link.queryItems = [URLQueryItem(name: "actionID", value: id)]
        guard let url = link.url else { throw AutomationURLParseError.malformedURL }
        return url
    }

    /// Build a read-only search link. Omitted fields mean all actions, models or tags.
    public static func historySearchURL(matching criteria: HistoryFilterCriteria) throws -> URL {
        var items: [URLQueryItem] = []
        for (key, value, defaultValue) in [("q", criteria.query, ""),
                                            ("action", criteria.actionFilter, HistoryFilterCriteria.allActions),
                                            ("model", criteria.modelFilter, HistoryFilterCriteria.allModels),
                                            ("tag", criteria.tagFilter, HistoryFilterCriteria.allTags)] where value != defaultValue {
            guard let trimmed = value.trimmedNonEmpty else { throw AutomationURLParseError.emptyParameter(key) }
            items.append(URLQueryItem(name: key, value: trimmed))
        }
        if criteria.favoriteOnly { items.append(URLQueryItem(name: "favorite", value: "true")) }
        var link = URLComponents()
        link.scheme = "snapai"
        link.host = "history"
        link.queryItems = items.isEmpty ? nil : items
        guard let url = link.url else { throw AutomationURLParseError.malformedURL }
        return url
    }

    /// Parses a caller-supplied URL string and explains malformed or unsupported input.
    public static func parse(_ rawURL: String) throws -> AutomationURLCommand {
        // Foundation re-escapes existing %HH sequences when the same component contains raw Unicode.
        let allowed = CharacterSet.urlQueryAllowed.union(CharacterSet(charactersIn: "%#"))
        guard rawURL.removingPercentEncoding != nil,
              let encoded = rawURL.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: encoded, encodingInvalidCharacters: false) else {
            throw AutomationURLParseError.malformedURL
        }
        return try parseOrThrow(url)
    }

    /// Parses a URL without hiding invalid SnapAI commands from callers.
    public static func parseOrThrow(_ url: URL) throws -> AutomationURLCommand {
        guard url.scheme?.lowercased() == "snapai" else { throw AutomationURLParseError.unsupportedScheme }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw AutomationURLParseError.malformedURL
        }

        var parts = try components.percentEncodedPath.split(separator: "/").map { segment -> String in
            guard let part = segment.removingPercentEncoding?.trimmedNonEmpty else {
                throw AutomationURLParseError.malformedURL
            }
            return part
        }
        let command = normalizedCommandName(components.host?.trimmedNonEmpty ?? (parts.isEmpty ? "" : parts.removeFirst()))
        let path = parts.joined(separator: "/").trimmedNonEmpty
        func pathValue(labels: Set<String>) -> String? {
            guard parts.count >= 2, labels.contains(parts[0].automationLookupKey) else { return path }
            return parts.dropFirst().joined(separator: "/")
        }
        guard (components.percentEncodedQuery ?? "").removingPercentEncoding != nil else {
            throw AutomationURLParseError.malformedURL
        }
        let queryItems = components.queryItems ?? []
        guard components.user == nil, components.password == nil, components.port == nil,
              components.fragment == nil else { throw AutomationURLParseError.malformedURL }
        var accepted = Set<String>()
        func items(_ names: [String]) -> [URLQueryItem] {
            let keys = Set(names.map(normalizedQueryParameterName))
            accepted.formUnion(keys)
            return queryItems.filter { keys.contains(normalizedQueryParameterName($0.name)) }
        }
        func value(_ names: String..., preserveSpaces: Bool = false) throws -> String? {
            let matches = items(names)
            guard matches.count < 2 else { throw AutomationURLParseError.conflictingParameter(names[0]) }
            guard let item = matches.first else { return nil }
            guard let raw = item.value else { throw AutomationURLParseError.emptyParameter(names[0]) }
            if !preserveSpaces && raw.trimmedNonEmpty == nil { throw AutomationURLParseError.emptyParameter(names[0]) }
            return preserveSpaces ? raw : raw.trimmedNonEmpty
        }
        func flag(_ names: String..., path: String? = nil) throws -> Bool? {
            // Preserve the existing false-wins rule for multiple flag aliases.
            var result: Bool?
            for item in items(names) {
                // Older links use ?copy= as a flag. An empty assignment must never
                // turn on a mutating operation such as clear or a settings toggle.
                if item.value == "", names[0] != "copy" {
                    throw AutomationURLParseError.emptyParameter(names[0])
                }
                guard let parsed = parseBoolValue(item.value) else {
                    throw AutomationURLParseError.invalidBooleanValue(names[0])
                }
                result = (result ?? true) && parsed
            }
            guard let path else { return result }
            guard let parsed = parseBoolValue(path) else { throw AutomationURLParseError.invalidBooleanValue(names[0]) }
            if let result, parsed != result { throw AutomationURLParseError.conflictingParameter(names[0]) }
            return parsed
        }
        func limit(_ key: String, _ raw: String?) throws -> Int? {
            guard let raw else { return nil }
            guard let n = Int(raw), n > 0 else { throw AutomationURLParseError.invalidLimit(key) }
            return n
        }
        let result: Self
        switch command {
        case "", "run", "ask", "translate", "polish", "summarize", "explain":
            let action = try value("action", "actionID", "id", "name") ?? path ?? defaultActionQuery(for: command)
            let language = try value("language", "lang", "targetLanguage")
            let target = language.flatMap(parseLanguage)
            if language != nil, target == nil { throw AutomationURLParseError.invalidTargetLanguage }
            let options = try AutomationRunOptions(
                providerQuery: value("provider", "providerID"), modelQuery: value("model", "modelOverride"),
                saveHistory: flag("saveHistory", "history"), targetLanguage: target,
                replaceByDefault: flag("replace", "replaceByDefault", "writeBack"))
            if let text = try value("text", "q", "prompt", preserveSpaces: true) {
                guard text.trimmedNonEmpty != nil else { throw AutomationURLParseError.missingText }
                result = .run(actionQuery: action, text: text, options: options)
            } else {
                guard !options.hasOverrides else { throw AutomationURLParseError.missingText }
                result = .openQuickInput(text: nil, actionQuery: action)
            }
        case "quick", "quick-input", "input", "prompt":
            if command == "prompt", try flag("copy", "export", "markdown") == true {
                result = .copyEffectiveSystemPrompt
            } else {
                let text = try value("text", "q", "prompt", preserveSpaces: true)
                if let text, text.trimmedNonEmpty == nil { throw AutomationURLParseError.emptyParameter("text") }
                result = try .openQuickInput(text: text, actionQuery: value("action", "actionID", "id", "name") ?? path)
            }
        case "settings", "preferences":
            let section = try value("section", "tab") ?? pathValue(labels: ["section", "tab"])
            if let section, AutomationSettingsSectionSelection.lookup(section) == nil {
                throw AutomationURLParseError.invalidSection
            }
            result = .openSettings(section: section)
        case "history":
            guard parts.count <= 1, path?.contains("/") != true else { throw AutomationURLParseError.unsupportedCommand }
            let pathCommand = path?.automationLookupKey
            let isClearPathCommand = pathCommand.map { ["clear", "deleteall", "reset"].contains($0) } ?? false
            let isExportPathCommand = pathCommand.map { ["copy", "export", "markdown"].contains($0) } ?? false
            let isContextPathCommand = pathCommand.map {
                ["context", "contextprofile", "profile", "memory", "createcontext", "createcontextprofile"].contains($0)
            } ?? false
            if pathCommand != nil && !isClearPathCommand && !isExportPathCommand && !isContextPathCommand {
                throw AutomationURLParseError.unsupportedCommand
            }
            let clearFlag = try flag("clear", "deleteAll", "reset")
            let exportFlag = try flag("copy", "export", "markdown")
            let contextFlag = try flag("context", "contextProfile", "createContext", "memory")
            let wantsClear = clearFlag ?? isClearPathCommand
            let wantsExport = exportFlag ?? isExportPathCommand
            let wantsContext = contextFlag ?? isContextPathCommand
            if [wantsClear, wantsExport, wantsContext].filter({ $0 }).count > 1 {
                throw AutomationURLParseError.ambiguousOperation
            }
            if wantsClear, queryItems.contains(where: { !accepted.contains(normalizedQueryParameterName($0.name)) }) {
                throw AutomationURLParseError.filteredClear
            }
            let criteria = try HistoryFilterCriteria(
                query: value("query", "q", "search", "keyword") ?? "",
                actionFilter: value("action", "actionName") ?? HistoryFilterCriteria.allActions,
                modelFilter: value("model") ?? HistoryFilterCriteria.allModels,
                tagFilter: value("tag", "tags") ?? HistoryFilterCriteria.allTags,
                favoriteOnly: flag("favorite", "favorites", "starred") == true)
            if wantsClear {
                result = .clearHistory
            } else if wantsExport {
                result = .copyHistoryMarkdown(criteria: criteria)
            } else if wantsContext {
                let options = try AutomationHistoryContextOptions(
                    name: value("name", "contextName", "profileName", "contextProfileName"),
                    maxEntries: limit("limit", value("limit", "maxEntries", "entries", "entryLimit", preserveSpaces: true)?.trimmingCharacters(in: .whitespaces)),
                    maxFieldCharacters: limit("maxChars", value("maxChars", "maxCharacters", "maxFieldCharacters", "maxFieldChars", "fieldLimit", preserveSpaces: true)?.trimmingCharacters(in: .whitespaces)))
                result = .createHistoryContext(criteria: criteria, options: options)
            } else {
                result = criteria.isDefault ? .openHistory : .searchHistory(criteria)
            }
        case "palette", "command-palette", "command", "commands":
            guard path == nil else { throw AutomationURLParseError.unsupportedCommand }
            result = .openCommandPalette
        case "health", "permission-health", "diagnostics", "diagnostic":
            let copy = try flag("copy", "copyDiagnostics")
            let summary = try flag("summary", "brief", "copySummary", "copyBrief")
            let recovery = try flag("recovery", "suggestions", "fix", "copyRecovery", "copySuggestions")
            result = try permissionDiagnosticsCommand(path?.automationLookupKey, copy: copy, summary: summary, recovery: recovery)
        case "install-log", "installlog", "update-log":
            let pathCommand = path?.automationLookupKey
            let isCopyPathCommand = pathCommand.map { ["copy", "copypath", "path"].contains($0) } ?? false
            let copyFlag = try flag("copy", "copyPath")
            if path != nil && !isCopyPathCommand { throw AutomationURLParseError.unsupportedCommand }
            result = (copyFlag ?? isCopyPathCommand) ? .copyInstallLogPath : .revealInstallLog
        case "model", "models", "switch-model":
            let selection = modelPathSelection(parts)
            guard let model = try value("model", "name") ?? selection.modelQuery else {
                throw AutomationURLParseError.missingModel
            }
            result = try .switchModel(providerQuery: value("provider", "providerID") ?? selection.providerQuery,
                                      modelQuery: model)
        case "context", "contexts", "context-profile":
            let firstPathKey = parts.first?.automationLookupKey
            let clearFlag = try flag("clear", "off", "disable")
            let queryProfile = try value("context", "profile", "id", "name")
            let isCopyPathCommand = firstPathKey.map { ["copy", "export", "markdown"].contains($0) } ?? false
            let isEffectivePromptPathCommand = firstPathKey.map { ["effective", "effectiveprompt", "systemprompt", "prompt"].contains($0) } ?? false
            let isStatusPathCommand = firstPathKey.map { ["status", "diagnostics", "diagnostic", "health"].contains($0) } ?? false
            let statusFlag = try flag("status", "diagnostics", "diagnostic", "health")
            let effectivePromptFlag = try flag("effective", "effectivePrompt", "systemPrompt")
            let copyFlag = try flag("copy", "export", "markdown")
            if clearFlag == true {
                result = .clearContext
            } else if copyFlag != false && (statusFlag ?? isStatusPathCommand) {
                result = .copyContextStatus
            } else if copyFlag != false && (effectivePromptFlag ?? isEffectivePromptPathCommand) {
                result = .copyEffectiveSystemPrompt
            } else if copyFlag ?? isCopyPathCommand {
                let profile = isCopyPathCommand ? parts.dropFirst().joined(separator: "/").trimmedNonEmpty : path
                result = .copyContext(profileQuery: queryProfile ?? profile)
            } else if queryProfile == nil, clearFlag != false, let path,
                      ["clear", "off", "disable"].contains(path.automationLookupKey) {
                result = .clearContext
            } else {
                result = .switchContext(profileQuery: queryProfile ?? path)
            }
        case "system-prompt", "effective-prompt":
            guard path == nil || path?.automationLookupKey == "copy" else { throw AutomationURLParseError.unsupportedCommand }
            result = try flag("copy", "export", "markdown") == false ? .openSettings(section: "general") : .copyEffectiveSystemPrompt
        case "toggle", "toggles", "setting":
            let explicit = try value("name", "toggle", "setting", "id")
            guard parts.count <= 2, let toggle = SettingsToggleCommand.resolve(explicit ?? parts.first) else {
                throw AutomationURLParseError.invalidToggle
            }
            if explicit != nil, let first = parts.first, toggle != SettingsToggleCommand.resolve(first) {
                throw AutomationURLParseError.conflictingParameter("name")
            }
            result = try .setToggle(toggle, enabled: flag("enabled", "on", "value", path: parts.dropFirst().first))
        case "routing", "route-preference", "routing-preference":
            let query = try value("preference", "mode", "value")
                ?? pathValue(labels: ["preference", "mode", "value", "routing"])
            let preference = AutomationRoutingPreferenceSelection.resolve(query)
            if query != nil, preference == nil { throw AutomationURLParseError.invalidRoutingPreference }
            result = .setRoutingPreference(preference)
        case "work-mode", "workmode", "workflow-mode", "workflow", "mode":
            let query = try value("mode", "preset", "value", "workMode")
                ?? pathValue(labels: ["mode", "preset", "value", "workmode"])
            let mode = AutomationWorkModeSelection.resolve(query)
            if query != nil, mode == nil { throw AutomationURLParseError.invalidWorkMode }
            result = .setWorkMode(mode)
        case "dock", "dock-icon", "show-dock-icon":
            result = try .setDockIcon(flag("enabled", "show", "on", "value", path: path))
        case "login-item", "loginitem", "launch-at-login", "startup":
            result = try .setLoginItem(flag("enabled", "on", "value", path: path))
        case "typewriter", "typewriter-speed", "animation":
            let query = try value("speed", "mode", "value")
                ?? pathValue(labels: ["speed", "mode", "value", "typewriter"])
            let speed = AutomationTypewriterSpeedSelection.resolve(query)
            if query != nil, speed == nil { throw AutomationURLParseError.invalidTypewriterSpeed }
            result = .setTypewriterSpeed(speed)
        case "update", "updates", "check-update", "check-updates":
            guard path == nil else { throw AutomationURLParseError.unsupportedCommand }
            result = .checkUpdates
        default:
            throw AutomationURLParseError.unsupportedCommand
        }
        if let unknown = queryItems.first(where: { !accepted.contains(normalizedQueryParameterName($0.name)) }) {
            // Never echo a stray piece of unescaped input, an entire URL, or parameter values.
            let key = unknown.name
            let safe = unknown.value != nil && key.range(of: "^[a-zA-Z][a-zA-Z0-9_-]{0,23}$", options: .regularExpression) != nil
            throw AutomationURLParseError.unsupportedParameter(safe ? key : "未知参数")
        }
        return result
    }

    /// Compatibility parser for code that intentionally treats invalid links as absent.
    public static func parse(_ url: URL) -> AutomationURLCommand? {
        try? parseOrThrow(url)
    }

    public static let examples = ["snapai://translate?text=Hello", "snapai://quick-input", "snapai://history?favorite=true"]

    private static func permissionDiagnosticsCommand(_ pathCommand: String?, copy: Bool?, summary: Bool?,
                                                     recovery: Bool?) throws -> Self {
        let isCopyPathCommand = pathCommand.map { ["copy", "copydiagnostics"].contains($0) } ?? false
        let isSummaryPathCommand = pathCommand.map {
            ["summary", "brief", "copysummary", "copybrief", "summarydiagnostics", "briefdiagnostics"].contains($0)
        } ?? false
        let isRecoveryPathCommand = pathCommand.map {
            ["recovery", "recoverysuggestions", "suggestion", "suggestions", "fix", "fixes", "copyrecovery", "copysuggestions"].contains($0)
        } ?? false
        guard pathCommand == nil || isCopyPathCommand || isRecoveryPathCommand || isSummaryPathCommand else {
            throw AutomationURLParseError.unsupportedCommand
        }
        if copy == false { return .openPermissionHealth }
        if recovery ?? isRecoveryPathCommand { return .copyPermissionRecoverySuggestions }
        if summary ?? isSummaryPathCommand { return .copyBriefPermissionDiagnostics }
        return (copy ?? isCopyPathCommand) ? .copyPermissionDiagnostics : .openPermissionHealth
    }

    private static func normalizedCommandName(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
            .replacingOccurrences(of: " ", with: "-")
    }

    private static func modelPathSelection(_ segments: [String]) -> AutomationModelPathSelection {
        guard !segments.isEmpty else {
            return AutomationModelPathSelection(providerQuery: nil, modelQuery: nil)
        }
        let firstKey = segments[0].automationLookupKey
        if ["provider", "providerid"].contains(firstKey), segments.count >= 4 {
            let modelLabelIndex = segments[2].automationLookupKey
            if ["model", "modeloverride", "name"].contains(modelLabelIndex) {
                return AutomationModelPathSelection(providerQuery: segments[1],
                                                    modelQuery: segments.dropFirst(3).joined(separator: "/"))
            }
        }
        if ["model", "modeloverride", "name"].contains(firstKey), segments.count >= 2 {
            return AutomationModelPathSelection(providerQuery: nil,
                                                modelQuery: segments.dropFirst().joined(separator: "/"))
        }
        if segments.count >= 2 {
            return AutomationModelPathSelection(providerQuery: segments[0],
                                                modelQuery: segments.dropFirst().joined(separator: "/"))
        }
        return AutomationModelPathSelection(providerQuery: nil, modelQuery: segments[0])
    }

    private static func normalizedQueryParameterName(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .filter { $0 != "_" && $0 != "-" && !$0.isWhitespace }
    }

    private static func parseBoolValue(_ rawValue: String?) -> Bool? {
        guard let rawValue, !rawValue.isEmpty else { return true }
        switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "t", "yes", "y", "on", "enable", "enabled", "show", "visible", "start", "startup", "开启", "启用", "是", "真":
            return true
        case "0", "false", "f", "no", "n", "off", "disable", "disabled", "hide", "hidden", "stop", "关闭", "禁用", "否", "假":
            return false
        default:
            return nil
        }
    }

    private static func parseLanguage(_ raw: String) -> TargetLanguage? {
        let key = raw.automationLookupKey
        switch key {
        case "auto", "automatic", "autodetect", "自动", "自动(中英互译)":
            return .auto
        case "zh", "zhcn", "zhhans", "chinese", "chineselanguage", "simplifiedchinese", "simplifiedchineselanguage", "cn", "中文", "简体中文":
            return .chinese
        case "en", "eng", "english", "englishlanguage", "英语", "英文":
            return .english
        case "ja", "jp", "japanese", "japaneselanguage", "日本語", "日语", "日文":
            return .japanese
        case "ko", "kr", "korean", "koreanlanguage", "한국어", "韩语", "韩文":
            return .korean
        case "fr", "fra", "french", "frenchlanguage", "français", "法语", "法文":
            return .french
        case "de", "deu", "german", "germanlanguage", "deutsch", "德语", "德文":
            return .german
        case "es", "spa", "spanish", "spanishlanguage", "español", "西班牙语", "西文":
            return .spanish
        default:
            return TargetLanguage.allCases.first { $0.rawValue.automationLookupKey == key }
        }
    }

    private static func defaultActionQuery(for command: String) -> String? {
        switch command {
        case "ask":
            return "提问"
        case "translate":
            return "翻译"
        case "polish":
            return "润色"
        case "summarize":
            return "总结"
        case "explain":
            return "解释代码"
        default:
            return nil
        }
    }
}

extension AIAction {
    package func applyingAutomationOptions(_ options: AutomationRunOptions, settings: AppSettings) throws -> AIAction {
        var action = self
        if options.modelQuery != nil {
            guard let selection = AutomationModelSelection.resolve(providerQuery: options.providerQuery,
                                                                    modelQuery: options.modelQuery, settings: settings) else {
                throw AutomationURLParseError.missingModel
            }
            action.providerID = selection.providerID
            action.modelOverride = selection.modelName
        } else if let name = options.providerQuery {
            guard let provider = AutomationModelSelection.provider(name, in: settings),
                  !provider.enabledModelNames.isEmpty else { throw AutomationURLParseError.missingModel }
            if provider.id != action.providerID { action.modelOverride = nil }
            action.providerID = provider.id
        }
        if let saveHistory = options.saveHistory {
            action.saveHistory = saveHistory
        }
        if let targetLanguage = options.targetLanguage {
            action.isTranslation = true
            action.targetLanguage = targetLanguage
        }
        if let replaceByDefault = options.replaceByDefault {
            action.replaceByDefault = replaceByDefault
        }
        return action
    }
}

private extension String {
    var trimmedNonEmpty: String? {
        let value = trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    func automationMatches(_ query: String) -> Bool {
        !query.automationLookupKey.isEmpty && automationLookupKey == query.automationLookupKey
    }

    var automationLookupKey: String {
        lowercased().filter {
            !$0.isWhitespace &&
            $0 != "-" &&
            $0 != "_" &&
            $0 != "/" &&
            $0 != "."
        }
    }
}
