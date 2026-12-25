import Carbon.HIToolbox
import Foundation

/// AI 协议类型
package enum APIProtocol: String, Codable, CaseIterable, Identifiable {
    case openAI = "OpenAI 兼容"
    case anthropic = "Anthropic 原生"
    case gemini = "Google Gemini 原生"
    package var id: String { rawValue }

    package var shortLabel: String {
        switch self {
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .gemini: return "Gemini"
        }
    }

    package var defaultBaseURLPlaceholder: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1 或 http://localhost:11434/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        }
    }

    package var defaultAPIKeyPlaceholder: String {
        switch self {
        case .openAI: return "sk-…"
        case .anthropic: return "sk-ant-…"
        case .gemini: return "AIza…"
        }
    }
}

/// OpenAI 兼容服务商的接口模式：Chat Completions (/chat/completions) 或 Responses (/responses)
package enum OpenAIAPIMode: String, Codable, CaseIterable, Identifiable {
    case chatCompletions = "chat_completions"
    case responses = "responses"

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .chatCompletions: return "Chat Completions"
        case .responses: return "Responses"
        }
    }

    package var endpointPath: String {
        switch self {
        case .chatCompletions: return "/chat/completions"
        case .responses: return "/responses"
        }
    }
}

/// 应用图标主题风格
public enum AppIconStyle: String, Codable, CaseIterable, Identifiable {
    case aurora
    case obsidian
    case emerald
    case sunset
    case pearl
    case orbit

    public var id: String { rawValue }

    package var title: String {
        switch self {
        case .aurora: return "极光"
        case .obsidian: return "曜石"
        case .emerald: return "翡翠"
        case .sunset: return "落日"
        case .pearl: return "珍珠"
        case .orbit: return "轨道"
        }
    }

    package var subtitle: String {
        switch self {
        case .aurora: return "海蓝与薄荷青"
        case .obsidian: return "石墨与香槟金"
        case .emerald: return "松绿与青柠"
        case .sunset: return "珊瑚与琥珀"
        case .pearl: return "白底与石墨"
        case .orbit: return "白底与天青"
        }
    }

    package var resourcePrefix: String {
        switch self {
        case .aurora: return "AppIcon-Aurora"
        case .obsidian: return "AppIcon-Obsidian"
        case .emerald: return "AppIcon-Emerald"
        case .sunset: return "AppIcon-Sunset"
        case .pearl: return "AppIcon-Pearl"
        case .orbit: return "AppIcon-Orbit"
        }
    }

    package var keywords: String {
        switch self {
        case .aurora: return "icon theme style aurora default blue mint 图标 主题 海蓝 薄荷青 默认"
        case .obsidian: return "icon theme style obsidian graphite brass 图标 主题 石墨 香槟金"
        case .emerald: return "icon theme style emerald pine green lime 图标 主题 松绿 青柠"
        case .sunset: return "icon theme style sunset amber coral 图标 主题 琥珀 珊瑚"
        case .pearl: return "icon theme style pearl white light graphite chat 图标 主题 白底 石墨 浅色"
        case .orbit: return "icon theme style orbit white light sky blue 图标 主题 白底 天青 浅色"
        }
    }

    package func resourceName(isDark: Bool) -> String {
        "\(resourcePrefix)-\(isDark ? "Dark" : "Light")"
    }
}

/// 应用图标外观模式
public enum AppIconAppearance: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    package var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    package func resolvesToDark(systemIsDark: Bool) -> Bool {
        switch self {
        case .system: return systemIsDark
        case .light: return false
        case .dark: return true
        }
    }

    package func resourceName(for style: AppIconStyle, systemIsDark: Bool) -> String {
        style.resourceName(isDark: resolvesToDark(systemIsDark: systemIsDark))
    }
}

/// 打字机动画速度
public enum TypewriterSpeed: String, Codable, CaseIterable, Identifiable {
    case off = "关闭"
    case slow = "慢"
    case normal = "标准"
    case fast = "快"
    public var id: String { rawValue }

    /// 每次 tick 揭示的字符数
    /// 在保持相近视觉速度的前提下,提高每 tick 字符数并拉长间隔,降低 UI 刷新频率。
    package var charsPerTick: Int {
        switch self {
        case .off: return 0       // 0 表示不走打字机,直接整段显示
        case .slow: return 2
        case .normal: return 4
        case .fast: return 8
        }
    }

    /// tick 间隔(秒)
    package var tickInterval: TimeInterval {
        switch self {
        case .off: return 0
        case .slow: return 0.036
        case .normal: return 0.018
        case .fast: return 0.012
        }
    }
}

/// AI 自动路由偏好。
public enum AIRoutingPreference: String, Codable, CaseIterable, Identifiable {
    case fastest = "最快"
    case balanced = "均衡"
    case quality = "最佳质量"

    public var id: String { rawValue }

    package var description: String {
        switch self {
        case .fastest:
            return "优先低延迟和低成本模型"
        case .balanced:
            return "兼顾速度、成本和任务适配"
        case .quality:
            return "优先长上下文、推理和复杂任务能力"
        }
    }
}

/// 历史记录内容保存策略。
package enum HistoryContentStorage: String, Codable, CaseIterable, Identifiable {
    case full = "完整保存"
    case metadataOnly = "仅元信息"

    package var id: String { rawValue }

    package var description: String {
        switch self {
        case .full:
            return "保存原文和结果,便于搜索与回看"
        case .metadataOnly:
            return "只保存动作、模型、时间和隐私标签"
        }
    }
}

package struct WorkModeBehavior: Equatable {
    package var privacyPreviewEnabled: Bool
    package var redactionEnabled: Bool
    package var historyContentStorage: HistoryContentStorage
    package var autoRouteEnabled: Bool
    package var fallbackEnabled: Bool
    package var routingPreference: AIRoutingPreference
}

public enum WorkModePreset: String, Codable, CaseIterable, Identifiable {
    case standard
    case privacy
    case speed
    case quality

    public var id: String { rawValue }

    package var title: String {
        switch self {
        case .standard: return "标准模式"
        case .privacy: return "隐私模式"
        case .speed: return "极速模式"
        case .quality: return "质量模式"
        }
    }

    package var shortTitle: String {
        switch self {
        case .standard: return "标准"
        case .privacy: return "隐私"
        case .speed: return "极速"
        case .quality: return "质量"
        }
    }

    package var systemImage: String {
        switch self {
        case .standard: return "slider.horizontal.3"
        case .privacy: return "hand.raised"
        case .speed: return "bolt"
        case .quality: return "sparkles"
        }
    }

    package var summary: String {
        switch self {
        case .standard:
            return "平衡日常效率与完整历史记录。"
        case .privacy:
            return "发送前确认、本地脱敏,历史仅保存元信息。"
        case .speed:
            return "自动路由到低延迟模型,减少确认步骤。"
        case .quality:
            return "自动路由并优先质量,适合长文和复杂任务。"
        }
    }

    package var keywords: String {
        switch self {
        case .standard:
            return "work mode standard default balanced settings 模式 标准 默认 均衡"
        case .privacy:
            return "work mode privacy preview redaction metadata history safe 隐私 预览 脱敏 元信息"
        case .speed:
            return "work mode speed fastest route low latency quick 极速 快速 路由 低延迟"
        case .quality:
            return "work mode quality best route reasoning long context 质量 最佳 长文 推理"
        }
    }

    package var behavior: WorkModeBehavior {
        switch self {
        case .standard:
            return WorkModeBehavior(privacyPreviewEnabled: false,
                                    redactionEnabled: false,
                                    historyContentStorage: .full,
                                    autoRouteEnabled: false,
                                    fallbackEnabled: true,
                                    routingPreference: .balanced)
        case .privacy:
            return WorkModeBehavior(privacyPreviewEnabled: true,
                                    redactionEnabled: true,
                                    historyContentStorage: .metadataOnly,
                                    autoRouteEnabled: true,
                                    fallbackEnabled: true,
                                    routingPreference: .balanced)
        case .speed:
            return WorkModeBehavior(privacyPreviewEnabled: false,
                                    redactionEnabled: false,
                                    historyContentStorage: .full,
                                    autoRouteEnabled: true,
                                    fallbackEnabled: true,
                                    routingPreference: .fastest)
        case .quality:
            return WorkModeBehavior(privacyPreviewEnabled: false,
                                    redactionEnabled: false,
                                    historyContentStorage: .full,
                                    autoRouteEnabled: true,
                                    fallbackEnabled: true,
                                    routingPreference: .quality)
        }
    }
}

package struct ContextStatusSummary: Equatable {
    package var profileCount: Int
    package var usableProfileCount: Int
    package var activeProfileName: String
    package var activeContextCharacterCount: Int
    package var globalSystemPromptCharacterCount: Int
    package var effectiveSystemPromptCharacterCount: Int

    package var hasActiveContext: Bool {
        activeContextCharacterCount > 0
    }

    package var activeProfileDisplayName: String {
        activeProfileName.isEmpty ? "无" : activeProfileName
    }

    package var shareableActiveContextState: String {
        hasActiveContext ? "set" : "none"
    }

    package var shareableActiveProfileNameCharacterCount: Int {
        hasActiveContext ? activeProfileName.count : 0
    }

    package static func make(settings: AppSettings) -> ContextStatusSummary {
        let usableProfiles = settings.contextProfiles.filter {
            $0.isEnabled && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let activeProfile = settings.activeContextProfile
        let activeName = activeProfile?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let activeCharacters = activeProfile?.content.trimmingCharacters(in: .whitespacesAndNewlines).count ?? 0
        return ContextStatusSummary(
            profileCount: settings.contextProfiles.count,
            usableProfileCount: usableProfiles.count,
            activeProfileName: activeName,
            activeContextCharacterCount: activeCharacters,
            globalSystemPromptCharacterCount: settings.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).count,
            effectiveSystemPromptCharacterCount: settings.effectiveSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).count
        )
    }
}

/// 一个可配置的快捷键(键码 + 修饰键)
package struct HotKeyCombo: Codable, Equatable, Hashable {
    package var keyCode: UInt32
    package var modifiers: UInt32   // Carbon 修饰键掩码 (cmdKey/optionKey/...)

    package static let askDefault = HotKeyCombo(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(optionKey))
    package static let translateDefault = HotKeyCombo(keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(optionKey))
    package static let polishDefault = HotKeyCombo(keyCode: UInt32(kVK_ANSI_P), modifiers: UInt32(optionKey))
    package static let summarizeDefault = HotKeyCombo(keyCode: UInt32(kVK_ANSI_S), modifiers: UInt32(optionKey))
    package static let explainCodeDefault = HotKeyCombo(keyCode: UInt32(kVK_ANSI_E), modifiers: UInt32(optionKey))

    /// 人类可读描述,如 "⌥A"
    package var displayString: String {
        if modifiers == 0 { return "未设置" }
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        s += KeyCodeMap.name(for: keyCode)
        return s
    }

    package init(keyCode: UInt32,
                 modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// 键码 → 名称 的最小映射(用于显示快捷键)
package enum KeyCodeMap {
    package static func name(for keyCode: UInt32) -> String {
        let map: [Int: String] = [
            kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D",
            kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H",
            kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
            kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P",
            kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
            kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
            kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
            kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
            kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
            kVK_ANSI_8: "8", kVK_ANSI_9: "9",
            kVK_Space: "Space", kVK_Return: "↩", kVK_Escape: "⎋",
            kVK_Delete: "Delete", kVK_ForwardDelete: "⌦"
        ]
        return map[Int(keyCode)] ?? "Key\(keyCode)"
    }
}
