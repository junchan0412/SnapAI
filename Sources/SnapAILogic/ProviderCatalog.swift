import Foundation

package enum ProviderPresetCategory: String, CaseIterable, Identifiable {
    case international = "国际主流"
    case china = "国内主流"
    case aggregator = "聚合网关"
    case local = "本地与端侧"
    case custom = "自定义"

    package var id: String { rawValue }
}

package struct ProviderPresetDescriptor: Identifiable, Equatable {
    package var preset: AIProvider.Preset
    package var title: String
    package var subtitle: String
    package var category: ProviderPresetCategory
    package var apiProtocol: APIProtocol
    package var baseURL: String
    package var websiteURL: String
    package var apiKeyHelpURL: String?
    package var defaultSymbol: String
    package var brandAccentKey: String
    package var keywords: String
    package var recommendedModelPatterns: [String]

    package var id: String { preset.rawValue }
}

package enum ProviderCatalog {
    package static let descriptors: [ProviderPresetDescriptor] = [
        ProviderPresetDescriptor(
            preset: .openAI,
            title: "OpenAI",
            subtitle: "GPT-4.1、GPT-4o、o3 / o4 推理系列",
            category: .international,
            apiProtocol: .openAI,
            baseURL: "https://api.openai.com/v1",
            websiteURL: "https://openai.com",
            apiKeyHelpURL: "https://platform.openai.com/api-keys",
            defaultSymbol: "sparkles",
            brandAccentKey: "emerald",
            keywords: "openai gpt chatgpt o1 o3 o4 4o 4.1",
            recommendedModelPatterns: ["gpt-4.1", "gpt-4.1-mini", "gpt-4o", "gpt-4o-mini", "o4-mini"]
        ),
        ProviderPresetDescriptor(
            preset: .anthropic,
            title: "Anthropic",
            subtitle: "Claude Sonnet / Opus / Haiku 原生思考与长文本",
            category: .international,
            apiProtocol: .anthropic,
            baseURL: "https://api.anthropic.com/v1",
            websiteURL: "https://www.anthropic.com",
            apiKeyHelpURL: "https://console.anthropic.com/settings/keys",
            defaultSymbol: "brain.head.profile",
            brandAccentKey: "amber",
            keywords: "anthropic claude sonnet opus haiku 原生",
            recommendedModelPatterns: ["claude-sonnet-4-6", "claude-sonnet-4-5", "claude-sonnet-4", "claude-3-7-sonnet", "claude-haiku-4-5"]
        ),
        ProviderPresetDescriptor(
            preset: .gemini,
            title: "Google Gemini",
            subtitle: "Gemini 2.5 Pro / Flash 原生流式、思考与多模态",
            category: .international,
            apiProtocol: .gemini,
            baseURL: "https://generativelanguage.googleapis.com/v1beta",
            websiteURL: "https://ai.google.dev",
            apiKeyHelpURL: "https://aistudio.google.com/apikey",
            defaultSymbol: "diamond.fill",
            brandAccentKey: "blue",
            keywords: "google gemini aistudio flash pro 谷歌",
            recommendedModelPatterns: ["gemini-2.5-pro", "gemini-2.5-flash", "gemini-2.0-flash"]
        ),
        ProviderPresetDescriptor(
            preset: .xAI,
            title: "xAI",
            subtitle: "Grok 3 / Grok 3 Mini 实时知识与推理",
            category: .international,
            apiProtocol: .openAI,
            baseURL: "https://api.x.ai/v1",
            websiteURL: "https://x.ai",
            apiKeyHelpURL: "https://console.x.ai",
            defaultSymbol: "bolt.fill",
            brandAccentKey: "graphite",
            keywords: "xai grok twitter",
            recommendedModelPatterns: ["grok-3", "grok-3-mini", "grok-2"]
        ),
        ProviderPresetDescriptor(
            preset: .groq,
            title: "Groq",
            subtitle: "超低延迟 Llama / Qwen / DeepSeek 推理加速",
            category: .international,
            apiProtocol: .openAI,
            baseURL: "https://api.groq.com/openai/v1",
            websiteURL: "https://groq.com",
            apiKeyHelpURL: "https://console.groq.com/keys",
            defaultSymbol: "hare.fill",
            brandAccentKey: "orange",
            keywords: "groq fast llama low latency 极速",
            recommendedModelPatterns: ["llama-3.3-70b-versatile", "qwen-qwq-32b", "deepseek-r1-distill"]
        ),
        ProviderPresetDescriptor(
            preset: .deepseek,
            title: "DeepSeek",
            subtitle: "DeepSeek-V3 / R1 高性价比通用与深度推理",
            category: .china,
            apiProtocol: .openAI,
            baseURL: "https://api.deepseek.com/v1",
            websiteURL: "https://www.deepseek.com",
            apiKeyHelpURL: "https://platform.deepseek.com/api_keys",
            defaultSymbol: "waveform.path.ecg",
            brandAccentKey: "indigo",
            keywords: "deepseek r1 v3 深度求索 推理",
            recommendedModelPatterns: ["deepseek-chat", "deepseek-reasoner"]
        ),
        ProviderPresetDescriptor(
            preset: .siliconFlow,
            title: "硅基流动",
            subtitle: "DeepSeek、Qwen、GLM 等国内高速托管模型",
            category: .china,
            apiProtocol: .openAI,
            baseURL: "https://api.siliconflow.cn/v1",
            websiteURL: "https://siliconflow.cn",
            apiKeyHelpURL: "https://cloud.siliconflow.cn/account/ak",
            defaultSymbol: "cpu.fill",
            brandAccentKey: "purple",
            keywords: "siliconflow 硅基流动 deepseek qwen 国内",
            recommendedModelPatterns: ["deepseek-ai/DeepSeek-V3", "deepseek-ai/DeepSeek-R1", "Qwen/Qwen2.5-72B-Instruct"]
        ),
        ProviderPresetDescriptor(
            preset: .moonshot,
            title: "月之暗面 Kimi",
            subtitle: "Kimi 长上下文与中文写作优化",
            category: .china,
            apiProtocol: .openAI,
            baseURL: "https://api.moonshot.cn/v1",
            websiteURL: "https://www.moonshot.cn",
            apiKeyHelpURL: "https://platform.moonshot.cn/console/api-keys",
            defaultSymbol: "moon.stars.fill",
            brandAccentKey: "teal",
            keywords: "moonshot kimi 月之暗面 长文本",
            recommendedModelPatterns: ["kimi-latest", "moonshot-v1-auto", "moonshot-v1-32k"]
        ),
        ProviderPresetDescriptor(
            preset: .zhipu,
            title: "智谱 GLM",
            subtitle: "GLM-4 / GLM-Z1 通用与推理模型",
            category: .china,
            apiProtocol: .openAI,
            baseURL: "https://open.bigmodel.cn/api/paas/v4",
            websiteURL: "https://open.bigmodel.cn",
            apiKeyHelpURL: "https://open.bigmodel.cn/usercenter/apikeys",
            defaultSymbol: "cube.transparent.fill",
            brandAccentKey: "blue",
            keywords: "zhipu glm bigmodel 智谱 清华",
            recommendedModelPatterns: ["glm-4-plus", "glm-4-air", "glm-z1-air"]
        ),
        ProviderPresetDescriptor(
            preset: .dashScope,
            title: "阿里云百炼",
            subtitle: "通义千问 Qwen-Max / Qwen-Plus / QwQ",
            category: .china,
            apiProtocol: .openAI,
            baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
            websiteURL: "https://bailian.console.aliyun.com",
            apiKeyHelpURL: "https://bailian.console.aliyun.com/?apiKey=1",
            defaultSymbol: "cloud.fill",
            brandAccentKey: "orange",
            keywords: "aliyun dashscope qwen bailian 阿里云 百炼 通义千问",
            recommendedModelPatterns: ["qwen-max", "qwen-plus", "qwq-plus", "qwen-turbo"]
        ),
        ProviderPresetDescriptor(
            preset: .volcengine,
            title: "火山引擎豆包",
            subtitle: "字节跳动方舟 Ark 平台，豆包与 DeepSeek 接入",
            category: .china,
            apiProtocol: .openAI,
            baseURL: "https://ark.cn-beijing.volces.com/api/v3",
            websiteURL: "https://www.volcengine.com",
            apiKeyHelpURL: "https://console.volcengine.com/ark",
            defaultSymbol: "flame.fill",
            brandAccentKey: "coral",
            keywords: "volcengine doubao ark bytedance 火山引擎 豆包 方舟",
            recommendedModelPatterns: ["doubao-1-5-pro", "doubao-pro", "deepseek-r1"]
        ),
        ProviderPresetDescriptor(
            preset: .openRouter,
            title: "OpenRouter",
            subtitle: "一个密钥接入 Claude、GPT、Gemini、DeepSeek 等数百家模型",
            category: .aggregator,
            apiProtocol: .openAI,
            baseURL: "https://openrouter.ai/api/v1",
            websiteURL: "https://openrouter.ai",
            apiKeyHelpURL: "https://openrouter.ai/keys",
            defaultSymbol: "point.3.connected.trianglepath.dotted",
            brandAccentKey: "violet",
            keywords: "openrouter aggregator router gateway 聚合 路由 网关",
            recommendedModelPatterns: ["anthropic/claude-sonnet-4", "openai/gpt-4.1", "google/gemini-2.5-flash", "deepseek/deepseek-chat"]
        ),
        ProviderPresetDescriptor(
            preset: .ollama,
            title: "Ollama 本地",
            subtitle: "本机离线运行 Llama / Qwen / DeepSeek，免 API Key",
            category: .local,
            apiProtocol: .openAI,
            baseURL: "http://localhost:11434/v1",
            websiteURL: "",
            apiKeyHelpURL: nil,
            defaultSymbol: "desktopcomputer",
            brandAccentKey: "mint",
            keywords: "ollama local offline 本地 离线 隐私",
            recommendedModelPatterns: ["qwen3", "llama3", "deepseek-r1", "gemma3"]
        ),
        ProviderPresetDescriptor(
            preset: .lmStudio,
            title: "LM Studio 本地",
            subtitle: "本机图形化模型服务，免 API Key",
            category: .local,
            apiProtocol: .openAI,
            baseURL: "http://localhost:1234/v1",
            websiteURL: "",
            apiKeyHelpURL: nil,
            defaultSymbol: "macmini.fill",
            brandAccentKey: "cyan",
            keywords: "lmstudio lm studio local offline 本地 离线",
            recommendedModelPatterns: ["qwen", "llama", "deepseek", "gemma"]
        ),
        ProviderPresetDescriptor(
            preset: .apple,
            title: "Apple 本机模型",
            subtitle: "macOS 26+ Apple Intelligence 端侧基础模型，完全离线",
            category: .local,
            apiProtocol: .openAI,
            baseURL: AppleOnDeviceModel.placeholderBaseURL,
            websiteURL: "",
            apiKeyHelpURL: nil,
            defaultSymbol: "apple.intelligence",
            brandAccentKey: "pink",
            keywords: "apple intelligence foundation models on-device 端侧 本机",
            recommendedModelPatterns: [AppleOnDeviceModel.modelName]
        ),
        ProviderPresetDescriptor(
            preset: .blank,
            title: "自定义兼容服务",
            subtitle: "接入私有代理、One API / New API、企业网关或自建端点",
            category: .custom,
            apiProtocol: .openAI,
            baseURL: "",
            websiteURL: "",
            apiKeyHelpURL: nil,
            defaultSymbol: "server.rack",
            brandAccentKey: "neutral",
            keywords: "custom blank proxy gateway oneapi newapi 自定义 代理 网关 空白",
            recommendedModelPatterns: []
        )
    ]

    package static func descriptor(for preset: AIProvider.Preset) -> ProviderPresetDescriptor {
        descriptors.first(where: { $0.preset == preset }) ?? descriptors.last!
    }

    package static func descriptor(for provider: AIProvider) -> ProviderPresetDescriptor? {
        if let presetID = provider.presetID,
           let matched = descriptors.first(where: { $0.preset.rawValue == presetID }) {
            return matched
        }
        if provider.isAppleOnDevice { return descriptor(for: .apple) }
        let host = provider.displayHost?.lowercased() ?? ""
        let lowerName = provider.name.lowercased()
        if !host.isEmpty {
            if let byHost = descriptors.first(where: { desc in
                guard !desc.baseURL.isEmpty,
                      let url = URL(string: desc.baseURL),
                      let descHost = url.host?.lowercased() else { return false }
                if descHost == "localhost" {
                    return host == "localhost" && desc.baseURL.contains(":\(URL(string: AIClient.normalizedBase(provider.baseURL, proto: provider.apiProtocol, preserveExact: provider.preserveExactBaseURL))?.port ?? -1)")
                }
                return host == descHost || host.hasSuffix("." + descHost)
            }) {
                return byHost
            }
        }
        if lowerName.contains("ollama") { return descriptor(for: .ollama) }
        if lowerName.contains("lm studio") || lowerName.contains("lmstudio") { return descriptor(for: .lmStudio) }
        if lowerName.contains("anthropic") || lowerName.contains("claude") { return descriptor(for: .anthropic) }
        if lowerName.contains("gemini") || lowerName.contains("google") { return descriptor(for: .gemini) }
        if lowerName.contains("deepseek") { return descriptor(for: .deepseek) }
        if lowerName.contains("openrouter") { return descriptor(for: .openRouter) }
        if lowerName.contains("openai") { return descriptor(for: .openAI) }
        return nil
    }

    package static func filteredDescriptors(category: ProviderPresetCategory?, query: String) -> [ProviderPresetDescriptor] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return descriptors.filter { desc in
            if let category, desc.category != category { return false }
            guard !trimmed.isEmpty else { return true }
            let haystack = "\(desc.title) \(desc.subtitle) \(desc.keywords) \(desc.apiProtocol.rawValue) \(desc.baseURL)".lowercased()
            return trimmed.split(whereSeparator: \.isWhitespace).allSatisfy { token in
                haystack.contains(token)
            }
        }
    }

    package static func uniqueProviderName(base: String, existingNames: [String]) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = trimmed.isEmpty ? "新服务商" : trimmed
        let existing = Set(existingNames)
        guard existing.contains(root) else { return root }
        var suffix = 2
        while existing.contains("\(root) \(suffix)") {
            suffix += 1
        }
        return "\(root) \(suffix)"
    }
}

package enum ProviderModelFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case enabled = "已启用"
    case vision = "视觉"
    case reasoning = "推理"
    case longContext = "长上下文"

    package var id: String { rawValue }
}

package struct ProviderModelGroup: Identifiable, Equatable {
    package var name: String
    package var models: [AIModelEntry]
    package var id: String { name }
}

package enum ProviderModelCatalog {
    private static let nonChatKeywords = [
        "embedding", "embed", "whisper", "tts", "dall-e", "moderation",
        "rerank", "bge-", "transcribe", "speech", "audio-preview", "realtime",
        "imagen", "veo", "aqa", "text-similarity", "davinci-002", "babbage-002"
    ]

    package static func familyName(for modelID: String) -> String {
        let lower = modelID.lowercased()
        let baseName = lower.split(separator: "/").last.map(String.init) ?? lower
        if nonChatKeywords.contains(where: { lower.contains($0) }) { return "辅助 / 嵌入与语音" }
        if baseName.hasPrefix("gpt-") || baseName.contains("chatgpt") { return "GPT" }
        if baseName.range(of: "^o[134]($|[-.])", options: .regularExpression) != nil { return "OpenAI o 系列" }
        if baseName.contains("claude") { return "Claude" }
        if baseName.contains("gemini") { return "Gemini" }
        if baseName.contains("deepseek") { return "DeepSeek" }
        if baseName.contains("qwen") || baseName.contains("qwq") { return "Qwen / 通义" }
        if baseName.contains("glm") { return "GLM / 智谱" }
        if baseName.contains("kimi") || baseName.contains("moonshot") { return "Kimi / Moonshot" }
        if baseName.contains("doubao") { return "豆包" }
        if baseName.contains("grok") { return "Grok" }
        if baseName.contains("llama") { return "Llama" }
        if baseName.contains("gemma") { return "Gemma" }
        if baseName.contains("mistral") || baseName.contains("codestral") || baseName.contains("mixtral") { return "Mistral" }
        if lower.contains("/") {
            let prefix = String(lower.prefix(while: { $0 != "/" }))
            if !prefix.isEmpty { return prefix.capitalized }
        }
        return "其他模型"
    }

    package static func filteredModels(for provider: AIProvider,
                                       query: String,
                                       filter: ProviderModelFilter) -> [AIModelEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        return provider.models.filter { entry in
            switch filter {
            case .all: break
            case .enabled: guard entry.enabled else { return false }
            case .vision:
                guard ModelCapabilityRegistry.capability(for: entry.name, provider: provider).supportsVision else { return false }
            case .reasoning:
                guard ModelCapabilityRegistry.capability(for: entry.name, provider: provider).supportsReasoning else { return false }
            case .longContext:
                guard ModelCapabilityRegistry.capability(for: entry.name, provider: provider).supportsLongContext else { return false }
            }
            guard !tokens.isEmpty else { return true }
            let family = familyName(for: entry.name).lowercased()
            let haystack = "\(entry.name.lowercased()) \(family)"
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    /// Keep the provider's order within each group, including the automatic first choice.
    package static func enabledFirst(_ entries: [AIModelEntry]) -> [AIModelEntry] {
        entries.filter(\.enabled) + entries.filter { !$0.enabled }
    }

    package static func groupedModels(for provider: AIProvider,
                                      query: String = "",
                                      filter: ProviderModelFilter = .all) -> [ProviderModelGroup] {
        let items = filteredModels(for: provider, query: query, filter: filter)
        var buckets: [String: [AIModelEntry]] = [:]
        var order: [String] = []
        for item in items {
            let group = familyName(for: item.name)
            if buckets[group] == nil {
                order.append(group)
                buckets[group] = []
            }
            buckets[group]?.append(item)
        }
        let sortedNames = order.sorted { lhs, rhs in
            if lhs == "辅助 / 嵌入与语音" { return false }
            if rhs == "辅助 / 嵌入与语音" { return true }
            if lhs == "其他模型" { return false }
            if rhs == "其他模型" { return true }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        return sortedNames.compactMap { name in
            guard let models = buckets[name], !models.isEmpty else { return nil }
            return ProviderModelGroup(name: name, models: enabledFirst(models))
        }
    }

    package static func recommendedModels(from names: [String], provider: AIProvider, limit: Int = 3) -> [String] {
        guard !names.isEmpty, limit > 0 else { return [] }
        let chatCandidates = names.filter { name in
            let lower = name.lowercased()
            return !nonChatKeywords.contains(where: { lower.contains($0) })
        }
        let pool = chatCandidates.isEmpty ? names : chatCandidates
        var picked: [String] = []

        if let descriptor = ProviderCatalog.descriptor(for: provider) {
            for pattern in descriptor.recommendedModelPatterns {
                let lowerPattern = pattern.lowercased()
                if let exact = pool.first(where: { $0.lowercased() == lowerPattern && !picked.contains($0) }) {
                    picked.append(exact)
                } else if let partial = pool.first(where: { $0.lowercased().contains(lowerPattern) && !picked.contains($0) }) {
                    picked.append(partial)
                }
                if picked.count >= limit { return picked }
            }
        }

        let generalPreferences = [
            "claude-sonnet-4", "gpt-4.1", "gpt-4o", "gemini-2.5-flash", "gemini-2.5-pro",
            "deepseek-chat", "deepseek-v3", "deepseek-r1", "qwen3", "qwen-max", "qwen2.5",
            "glm-4", "grok-3", "llama-3.3", "kimi"
        ]
        for token in generalPreferences {
            if let match = pool.first(where: { $0.lowercased().contains(token) && !picked.contains($0) }) {
                picked.append(match)
            }
            if picked.count >= limit { return picked }
        }

        for candidate in pool where !picked.contains(candidate) {
            picked.append(candidate)
            if picked.count >= limit { break }
        }
        return picked
    }

    package static func formattedContextTokens(_ tokens: Int) -> String {
        if tokens >= 1_000_000 {
            let m = Double(tokens) / 1_000_000.0
            return m.rounded() == m ? "\(Int(m))M" : String(format: "%.1fM", m)
        }
        if tokens >= 1_000 {
            return "\(tokens / 1_000)K"
        }
        return "\(tokens)"
    }
}

package struct ProviderUserAgentPreset: Identifiable, Equatable {
    package var title: String
    package var value: String
    package var id: String { title }

    package static let presets: [ProviderUserAgentPreset] = [
        ProviderUserAgentPreset(title: "系统默认", value: ""),
        ProviderUserAgentPreset(title: "SnapAI 客户端", value: "SnapAI/" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "4.2.0")),
        ProviderUserAgentPreset(title: "Claude Code", value: "claude-cli/2.1.205 (external, cli)"),
        ProviderUserAgentPreset(title: "Codex 桌面端", value: "codex_desktop/0.179.0 (Mac OS; arm64)"),
        ProviderUserAgentPreset(title: "Codex CLI", value: "codex_cli_rs/0.179.0 (Mac OS; arm64)"),
        ProviderUserAgentPreset(title: "Chrome 浏览器 (macOS)",
                                value: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36"),
        ProviderUserAgentPreset(title: "OpenAI Node SDK", value: "OpenAI/JS 4.104.0"),
        ProviderUserAgentPreset(title: "OpenAI Python SDK", value: "OpenAI/Python 1.82.0"),
        ProviderUserAgentPreset(title: "Anthropic SDK", value: "Anthropic/JS 0.52.0"),
        ProviderUserAgentPreset(title: "curl", value: "curl/8.7.1")
    ]
}

package struct ProviderEndpointPreview: Equatable, Sendable {
    package var normalizedBaseURL: String
    package var chatEndpointURL: String
    package var modelsEndpointURL: String
    package var usesExactPath: Bool
    package var isValid: Bool
    package var validationMessage: String?
}

package struct ProviderConnectionTestResult: Equatable, Sendable {
    package enum Mode: String, Equatable, Sendable {
        case chatCompletion
        case modelsEndpoint
        case appleOnDevice
    }

    package var mode: Mode
    package var testedModel: String?
    package var latencyMilliseconds: Int
    package var discoveredModelCount: Int?

    package var summaryText: String {
        switch mode {
        case .chatCompletion:
            if let model = testedModel, !model.isEmpty {
                return "连接正常 · \(latencyMilliseconds) ms（\(model)）"
            }
            return "连接正常 · \(latencyMilliseconds) ms"
        case .modelsEndpoint:
            if let count = discoveredModelCount {
                return "端点与密钥有效 · 发现 \(count) 个模型 · \(latencyMilliseconds) ms"
            }
            return "端点与密钥有效 · \(latencyMilliseconds) ms"
        case .appleOnDevice:
            return "Apple 本机模型可用 · \(latencyMilliseconds) ms"
        }
    }

    package var compactBadgeText: String {
        switch mode {
        case .chatCompletion, .appleOnDevice:
            return "正常 · \(latencyMilliseconds) ms"
        case .modelsEndpoint:
            return "鉴权通过 · \(latencyMilliseconds) ms"
        }
    }
}

package struct ProviderConnectionErrorDiagnostic: Equatable, Sendable {
    package var categoryTitle: String
    package var suggestion: String
    package var sanitizedDetail: String

    package static func classify(_ error: Error, provider: AIProvider) -> Self {
        let detail = SensitiveTextSanitizer.sanitizedMessage(error.localizedDescription, limit: 220)
        if let aiError = error as? AIClient.AIError {
            switch aiError {
            case .missingAPIKey:
                return Self(categoryTitle: "缺少 API Key",
                            suggestion: "请先填写有效的 API Key 再测试连接。",
                            sanitizedDetail: detail)
            case .missingModel:
                return Self(categoryTitle: "未选择测试模型",
                            suggestion: "请先点击「从接口拉取」或手动添加并启用至少一个模型。",
                            sanitizedDetail: detail)
            case .invalidURL:
                return Self(categoryTitle: "端点地址无效",
                            suggestion: "请检查 Base URL 格式，例如 \(provider.apiProtocol.defaultBaseURLPlaceholder)。",
                            sanitizedDetail: detail)
            case .insecureHTTPHost:
                return Self(categoryTitle: "远程端点仅允许 HTTPS",
                            suggestion: "远程地址请使用 https://；明文 http:// 仅允许本机回环地址。",
                            sanitizedDetail: detail)
            case .badResponse(let code, _):
                switch code {
                case 401, 403:
                    return Self(categoryTitle: "鉴权失败 (HTTP \(code))",
                                suggestion: "请检查 API Key 是否正确、未过期，以及服务商账号是否具有该模型权限。",
                                sanitizedDetail: detail)
                case 404:
                    return Self(categoryTitle: "路径或模型不存在 (HTTP 404)",
                                suggestion: "请核对下方实际请求地址与协议类型；若使用自定义网关路径，可开启「保持完整路径」或检查模型 ID。",
                                sanitizedDetail: detail)
                case 429:
                    return Self(categoryTitle: "额度不足或频率受限 (HTTP 429)",
                                suggestion: "请检查账户余额、配额或稍后重试。",
                                sanitizedDetail: detail)
                case 500...599:
                    return Self(categoryTitle: "服务商暂时异常 (HTTP \(code))",
                                suggestion: "目标服务端返回错误，请稍后重试或切换备用服务商。",
                                sanitizedDetail: detail)
                default:
                    return Self(categoryTitle: code > 0 ? "请求失败 (HTTP \(code))" : "响应格式异常",
                                suggestion: "请检查端点地址、协议类型以及自定义请求头配置。",
                                sanitizedDetail: detail)
                }
            default:
                return Self(categoryTitle: "连接失败",
                            suggestion: "请检查服务商配置后重试。",
                            sanitizedDetail: detail)
            }
        }

        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorTimedOut:
                return Self(categoryTitle: "连接超时",
                            suggestion: "请检查网络或代理设置，或在高级参数中调大请求超时时间。",
                            sanitizedDetail: detail)
            case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost:
                if let local = LocalModelHealth.make(provider: provider) {
                    return Self(categoryTitle: "本机服务未响应",
                                suggestion: local.serviceStartHint,
                                sanitizedDetail: detail)
                }
                return Self(categoryTitle: "无法连接到服务器",
                            suggestion: "请确认域名、端口及网络代理可用。",
                            sanitizedDetail: detail)
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
                return Self(categoryTitle: "域名无法解析",
                            suggestion: "请检查 Base URL 拼写和当前网络 DNS 配置。",
                            sanitizedDetail: detail)
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateNotYetValid:
                return Self(categoryTitle: "TLS / 证书校验失败",
                            suggestion: "请确认服务商 HTTPS 证书有效且未受代理拦截。",
                            sanitizedDetail: detail)
            default:
                break
            }
        }

        return Self(categoryTitle: "连接测试失败",
                    suggestion: "请检查端点、密钥与网络连通性后重试。",
                    sanitizedDetail: detail)
    }
}
