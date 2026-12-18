import Foundation

/// 一条对话消息
package struct ChatMessage: Sendable, Equatable {
    package enum Role: String, Sendable { case system, user, assistant }
    package var role: Role
    package var content: String
    package var imageData: Data?        // #3 图片内容(base64 后发给 API)
    package var imageMimeType: String

    package init(role: Role,
                 content: String,
                 imageData: Data? = nil,
                 imageMimeType: String = "image/png") {
        self.role = role
        self.content = content
        self.imageData = imageData
        self.imageMimeType = imageMimeType
    }
}

/// 把 ChatMessage 转成 OpenAI Chat Completions 格式的字典(自动处理图片)
private func openAIMessageDict(_ msg: ChatMessage) -> [String: Any] {
    if let img = msg.imageData {
        let b64 = img.base64EncodedString()
        let content: [[String: Any]] = [
            ["type": "text", "text": msg.content],
            ["type": "image_url", "image_url": ["url": "data:\(msg.imageMimeType);base64,\(b64)"]]
        ]
        return ["role": msg.role.rawValue, "content": content]
    }
    return ["role": msg.role.rawValue, "content": msg.content]
}

/// 把 ChatMessage 转成 OpenAI Responses API 的 input 消息项(自动处理图片与多轮角色)
private func openAIResponsesInputDict(_ msg: ChatMessage) -> [String: Any] {
    if msg.role == .assistant {
        return [
            "role": "assistant",
            "content": [["type": "output_text", "text": msg.content]]
        ]
    }
    var content: [[String: Any]] = []
    if !msg.content.isEmpty || msg.imageData == nil {
        content.append(["type": "input_text", "text": msg.content])
    }
    if let img = msg.imageData {
        let b64 = img.base64EncodedString()
        content.append([
            "type": "input_image",
            "image_url": "data:\(msg.imageMimeType);base64,\(b64)"
        ])
    }
    return ["role": "user", "content": content]
}

/// 把 ChatMessage 转成 Anthropic 格式的字典(自动处理图片)
private func anthropicMessageDict(_ msg: ChatMessage) -> [String: Any] {
    if let img = msg.imageData {
        let b64 = img.base64EncodedString()
        let content: [[String: Any]] = [
            ["type": "image", "source": ["type": "base64", "media_type": msg.imageMimeType, "data": b64]],
            ["type": "text", "text": msg.content]
        ]
        return ["role": msg.role.rawValue, "content": content]
    }
    return ["role": msg.role.rawValue, "content": msg.content]
}

/// 把 ChatMessage 转成 Google Gemini 原生格式字典(自动处理图片)
private func geminiContentDict(_ msg: ChatMessage) -> [String: Any] {
    let role = msg.role == .assistant ? "model" : "user"
    var parts: [[String: Any]] = []
    if !msg.content.isEmpty || msg.imageData == nil {
        parts.append(["text": msg.content])
    }
    if let img = msg.imageData {
        parts.append([
            "inlineData": [
                "mimeType": msg.imageMimeType,
                "data": img.base64EncodedString()
            ]
        ])
    }
    return ["role": role, "parts": parts]
}

/// 统一的 AI 流式客户端,支持 OpenAI 兼容协议、Anthropic 原生协议与 Google Gemini 原生协议。
/// 通过 URLSession 的 bytes(for:) 增量解析 SSE 事件。
package final class AIClient {

    package enum AIError: LocalizedError {
        case missingAPIKey
        case missingProvider
        case missingModel
        case badResponse(Int, String)
        case streamError(String)
        case insecureHTTPHost(String)
        case invalidURL
        case imageTooLarge(Int)
        case encodedImageTooLarge(encodedBytes: Int, limitBytes: Int)
        package var errorDescription: String? {
            switch self {
            case .missingAPIKey: return "未配置 API Key,请在设置中填写。"
            case .missingProvider: return "没有可用的 AI 供应商,请在设置中启用至少一个供应商。"
            case .missingModel: return "未选择可用模型,请在设置中启用或添加模型。"
            case .badResponse(let code, let body): return "请求失败 (HTTP \(code)): \(body)"
            case .streamError(let body): return "流式响应错误: \(body)"
            case .insecureHTTPHost(let host): return "HTTP 明文端点仅允许用于本机地址。当前主机 \(host) 不安全,请改用 HTTPS。"
            case .invalidURL: return "Base URL 无效。"
            case .imageTooLarge(let bytes): return "图片过大(\(bytes / 1024 / 1024) MB),请压缩后重试。"
            case .encodedImageTooLarge(let encodedBytes, let limitBytes):
                return "图片编码后的请求体过大(\(encodedBytes / 1024 / 1024) MB),已超过 \(limitBytes / 1024 / 1024) MB 限制,请压缩或裁剪后重试。"
            }
        }
    }

    package static let maxImageBytes = 5_000_000
    package static let maxEncodedImagePayloadBytes = 6_700_000
    package static let defaultMaxTokens = 2048
    package static let defaultRequestTimeout: Double = 60
    package static let thinkingOutputTokenMargin = 1_024
    @MainActor package private(set) var latestUsage: AIUsage?
    private let settings: AppSettings
    private let session: URLSession
    /// 流式任务句柄。deinit 与 Task 回调都会访问，因此用独立锁保护；
    /// generation 计数仍由 @MainActor 串行保护，两者配合实现“旧回调自我作废”。
    private let taskLock = NSLock()
    private nonisolated(unsafe) var streamTask: Task<Void, Never>?
    @MainActor private var streamGeneration: UInt64 = 0

    package init(settings: AppSettings, session: URLSession = .shared) {
        self.settings = settings
        self.session = session
    }

    deinit {
        taskLock.lock()
        let running = streamTask
        taskLock.unlock()
        running?.cancel()
    }

    /// 取消正在进行的流式请求
    @MainActor
    package func cancel() {
        streamGeneration &+= 1
        taskLock.lock()
        let running = streamTask
        streamTask = nil
        taskLock.unlock()
        running?.cancel()
    }

    /// 实际使用的 temperature
    private var effectiveTemperature: Double {
        Self.effectiveTemperature(settings: settings)
    }

    /// 实际超时(秒),优先用供应商配置(#13)
    private var effectiveTimeout: Double {
        Self.effectiveTimeout(settings: settings)
    }

    package static func effectiveTemperature(settings: AppSettings) -> Double {
        let raw = settings.activeProvider?.temperature ?? settings.temperature
        return AppSettings.clampedTemperature(raw)
    }

    package static func effectiveMaxTokens(settings: AppSettings, minimum: Int? = nil) -> Int {
        let configured = AppSettings.sanitizedImportedMaxTokens(settings.activeProvider?.maxTokens) ?? defaultMaxTokens
        guard let minimum else { return configured }
        return min(max(configured, minimum), AppSettings.importedMaxTokensRange.upperBound)
    }

    package static func effectiveTimeout(settings: AppSettings) -> Double {
        AppSettings.sanitizedImportedRequestTimeout(settings.activeProvider?.requestTimeout) ?? defaultRequestTimeout
    }

    package static func openAIOutputTokenParameter(settings: AppSettings,
                                           value: Int? = nil) -> (key: String, value: Int)? {
        let mode = settings.activeProvider?.outputTokenParameterMode ?? .maxTokens
        guard let key = mode.parameterKey else { return nil }
        let tokenValue = value ?? effectiveMaxTokens(settings: settings)
        return (key, max(1, tokenValue))
    }

    package static func effectiveThinkingBudget(action: AIAction) -> Int {
        AIAction.sanitizedThinkingBudget(action.thinkingBudget)
    }

    package static func sanitizedResponseBody(_ body: String,
                                      limit: Int = 500,
                                      fallback: String = "响应体为空") -> String {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        if let structured = structuredResponseErrorMessage(from: trimmed,
                                                           limit: limit,
                                                           fallback: fallback) {
            return structured
        }
        let sanitized = SensitiveTextSanitizer.sanitizedMessage(body, limit: limit)
        return sanitized.isEmpty ? fallback : sanitized
    }

    package static func openAIStreamErrorMessage(from json: [String: Any]) -> String? {
        guard let error = json["error"], !(error is NSNull) else { return nil }
        return streamErrorMessage(from: error, envelope: json, fallback: "OpenAI 兼容服务返回了流式错误")
    }

    package static func anthropicStreamErrorMessage(from json: [String: Any]) -> String? {
        if let error = json["error"], !(error is NSNull) {
            return streamErrorMessage(from: error, envelope: json, fallback: "Anthropic 返回了流式错误")
        }
        guard (json["type"] as? String) == "error" else { return nil }
        return streamErrorMessage(from: json, envelope: json, fallback: "Anthropic 返回了流式错误")
    }

    package static func geminiStreamErrorMessage(from json: [String: Any]) -> String? {
        guard let error = json["error"], !(error is NSNull) else { return nil }
        return streamErrorMessage(from: error, envelope: json, fallback: "Google Gemini 返回了流式错误")
    }

    private static func structuredResponseErrorMessage(from body: String,
                                                       limit: Int,
                                                       fallback: String) -> String? {
        guard let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }

        if let dict = json as? [String: Any] {
            let payload = (dict["error"].map { $0 is NSNull ? dict : $0 }) ?? dict
            return streamErrorMessage(from: payload,
                                      envelope: dict,
                                      fallback: fallback,
                                      limit: limit)
        }

        if let array = json as? [Any],
           let serialized = compactJSONString(array) {
            return SensitiveTextSanitizer.sanitizedMessage(serialized, limit: limit)
        }

        return nil
    }

    private static func streamErrorMessage(from payload: Any,
                                           envelope: [String: Any],
                                           fallback: String,
                                           limit: Int = 300) -> String {
        var message = ""
        var metadata: [String] = []

        if let dict = payload as? [String: Any] {
            message = firstString(in: dict, keys: ["message", "error", "detail", "details"])
            metadata = ["type", "code", "param"]
                .compactMap { key in
                    guard let value = dict[key] as? String,
                          !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        return nil
                    }
                    return value
                }
        } else if let string = payload as? String {
            message = string
        }

        if message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            message = firstString(in: envelope, keys: ["message", "error", "detail", "details"])
        }
        if message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let serialized = compactJSONString(payload) {
            message = serialized
        }
        if message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            message = fallback
        }

        let prefix = metadata.isEmpty ? "" : metadata.joined(separator: ", ") + ": "
        return SensitiveTextSanitizer.sanitizedMessage(prefix + message, limit: limit)
    }

    private static func firstString(in dict: [String: Any], keys: [String]) -> String {
        for key in keys {
            if let value = dict[key] as? String,
               !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return value
            }
        }
        return ""
    }

    private static func compactJSONString(_ object: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return text
    }

    // MARK: - URL 规范化

    /// 把用户填写的端点地址规范化为 API 根地址(含版本段)。
    /// 支持:
    ///   - api.openai.com                                  -> https://api.openai.com/v1
    ///   - https://api.deepseek.com                        -> https://api.deepseek.com/v1
    ///   - http://localhost:11434                          -> http://localhost:11434/v1
    ///   - https://x.com/v1/chat/completions               -> https://x.com/v1 (剥掉具体方法)
    ///   - https://generativelanguage.googleapis.com       -> https://generativelanguage.googleapis.com/v1beta (Gemini)
    ///   - https://generativelanguage.googleapis.com/v1beta/openai -> 保持原样 (Gemini OpenAI 兼容端点)
    ///   - https://proxy.example.com/custom# 或 preserveExact=true -> 保留精确路径，不自动追加版本段
    package static func normalizedBase(_ raw: String,
                                       proto: APIProtocol,
                                       preserveExact: Bool = false) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return s }

        var exact = preserveExact
        if s.hasSuffix("#") {
            exact = true
            s = String(s.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !s.isEmpty else { return "" }

        // 补协议头
        let lower = s.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            s = "https://" + s
        }
        // 去尾部斜杠
        s = s.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)

        guard !exact else { return s }

        // 若用户把完整方法路径也填进来了,剥掉它
        let methodSuffixes: [String]
        switch proto {
        case .openAI, .anthropic:
            methodSuffixes = ["/chat/completions", "/responses", "/completions", "/messages", "/models"]
        case .gemini:
            methodSuffixes = ["/models"]
        }
        for suffix in methodSuffixes {
            if s.lowercased().hasSuffix(suffix) {
                s = String(s.dropLast(suffix.count))
                s = s.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
            }
        }
        if proto == .gemini,
           let range = s.range(of: "/models/[^/]+:(streamGenerateContent|generateContent)(\\?.*)?$",
                               options: [.regularExpression, .caseInsensitive]) {
            s = String(s[..<range.lowerBound])
            s = s.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        }

        // 已经带版本段（/v1、/v3、/v4、/v1beta、/v1alpha、/v1beta/openai 等）不再追加
        let hasVersion = s.range(of: "/v[0-9]+[a-z0-9-]*$", options: [.regularExpression, .caseInsensitive]) != nil
            || s.range(of: "/v[0-9]+[a-z0-9-]*/openai$", options: [.regularExpression, .caseInsensitive]) != nil
        if !hasVersion {
            switch proto {
            case .openAI, .anthropic:
                s += "/v1"
            case .gemini:
                s += "/v1beta"
            }
        }
        return s
    }

    package static func geminiModelPathSegment(_ rawModel: String) -> String {
        var name = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.lowercased().hasPrefix("models/") {
            name = String(name.dropFirst("models/".count))
        }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?#:")
        return name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name
    }

    /// 供设置页实时预览最终请求地址（帮助用户快速发现路径错误或确认 `#`/精确路径效果）。
    package static func resolvedEndpointPreview(for provider: AIProvider,
                                                model: String? = nil) -> ProviderEndpointPreview {
        if provider.isAppleOnDevice {
            return ProviderEndpointPreview(normalizedBaseURL: AppleOnDeviceModel.placeholderBaseURL,
                                           chatEndpointURL: "本机 Apple Intelligence（离线执行，无网络请求）",
                                           modelsEndpointURL: "本机固定模型（\(AppleOnDeviceModel.modelName)）",
                                           usesExactPath: false,
                                           isValid: true,
                                           validationMessage: nil)
        }
        let rawTrimmed = provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let usesExact = provider.preserveExactBaseURL || rawTrimmed.hasSuffix("#")
        let base = normalizedBase(rawTrimmed, proto: provider.apiProtocol, preserveExact: provider.preserveExactBaseURL)
        guard !base.isEmpty else {
            return ProviderEndpointPreview(normalizedBaseURL: "",
                                           chatEndpointURL: "",
                                           modelsEndpointURL: "",
                                           usesExactPath: usesExact,
                                           isValid: false,
                                           validationMessage: "请填写 API 端点地址")
        }
        guard let url = URL(string: base),
              let scheme = url.scheme?.lowercased(),
              let host = url.host, !host.isEmpty,
              (scheme == "http" || scheme == "https") else {
            return ProviderEndpointPreview(normalizedBaseURL: base,
                                           chatEndpointURL: "",
                                           modelsEndpointURL: "",
                                           usesExactPath: usesExact,
                                           isValid: false,
                                           validationMessage: "端点格式无效，请输入完整域名或 http/https 地址")
        }
        if scheme == "http" && !isLocalHTTPHost(host) {
            return ProviderEndpointPreview(normalizedBaseURL: base,
                                           chatEndpointURL: "",
                                           modelsEndpointURL: "",
                                           usesExactPath: usesExact,
                                           isValid: false,
                                           validationMessage: "远程地址仅允许 HTTPS；明文 HTTP 仅限本机 localhost / 127.0.0.1")
        }
        let sampleModel = (model?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? provider.enabledModelNames.first
            ?? "{model}"
        let chatURL: String
        switch provider.apiProtocol {
        case .openAI:
            chatURL = base + provider.openAIAPIMode.endpointPath
        case .anthropic:
            chatURL = base + "/messages"
        case .gemini:
            chatURL = base + "/models/\(geminiModelPathSegment(sampleModel)):streamGenerateContent?alt=sse"
        }
        let modelsURL = base + "/models"
        return ProviderEndpointPreview(normalizedBaseURL: base,
                                       chatEndpointURL: chatURL,
                                       modelsEndpointURL: modelsURL,
                                       usesExactPath: usesExact,
                                       isValid: true,
                                       validationMessage: nil)
    }

    /// 拼接具体方法路径
    private func endpoint(_ path: String) throws -> URL {
        let preserveExact = settings.activeProvider?.preserveExactBaseURL ?? false
        let base = Self.normalizedBase(settings.baseURL, proto: settings.apiProtocol, preserveExact: preserveExact)
        guard let url = URL(string: base + path),
              let scheme = url.scheme?.lowercased(),
              let host = url.host, !host.isEmpty else {
            throw AIError.invalidURL
        }
        if scheme == "http" && !Self.isLocalHTTPHost(host) {
            throw AIError.insecureHTTPHost(host)
        }
        guard scheme == "http" || scheme == "https" else { throw AIError.invalidURL }
        return url
    }

    private static func isLocalHTTPHost(_ host: String) -> Bool {
        let h = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        return h == "localhost" || h == "127.0.0.1" || h == "::1"
    }

    private func applyProtocolHeaders(to request: inout URLRequest, proto: APIProtocol, apiKey: String) {
        switch proto {
        case .openAI:
            if !apiKey.isEmpty {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
        case .anthropic:
            if !apiKey.isEmpty {
                request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            }
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .gemini:
            if !apiKey.isEmpty {
                request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            }
        }
    }

    private func applyCustomHeaders(to request: inout URLRequest, provider: AIProvider?) {
        guard let provider else { return }
        if let userAgent = provider.effectiveCustomUserAgent {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        for header in provider.customHeaders where header.isUsableForRequest {
            request.setValue(header.trimmedValue, forHTTPHeaderField: header.trimmedName)
        }
    }

    private func validateReady(requireModel: Bool, explicitModel: String? = nil) throws {
        guard let provider = settings.activeProvider else { throw AIError.missingProvider }
        if provider.requiresAPIKey && settings.apiKey.isEmpty {
            throw AIError.missingAPIKey
        }
        let targetModel = explicitModel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? settings.model
        if requireModel && targetModel.isEmpty {
            throw AIError.missingModel
        }
    }

    // MARK: - 连接测试

    /// 测试当前激活供应商的连通性:发一条极小的非流式请求,成功返回。
    /// 失败时抛出可读错误。
    package func testConnection() async throws {
        _ = try await testConnectionDetailed(model: settings.model, allowModelsFallback: false)
    }

    /// 增强型连接测试：记录往返耗时（ms），支持指定测试模型，
    /// 并在尚无启用模型时自动回退检测 `/models` 以验证端点和密钥有效性。
    package func testConnectionDetailed(model: String? = nil,
                                        allowModelsFallback: Bool = true) async throws -> ProviderConnectionTestResult {
        let startedAt = DispatchTime.now().uptimeNanoseconds
        func elapsedMs() -> Int {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now >= startedAt else { return 0 }
            return max(1, Int((now - startedAt) / 1_000_000))
        }

        // Apple 端侧模型:无网络,用系统三态 + 一句端侧问候验证。
        if settings.activeProvider?.isAppleOnDevice == true {
            let availability = AppleOnDeviceModel.availability()
            guard availability.isAvailable else {
                throw AIError.streamError(availability.displayText)
            }
            guard #available(macOS 26, *) else {
                throw AIError.streamError(AppleOnDeviceModel.availability().displayText)
            }
            _ = try await AppleOnDeviceModel.respond(to: "hi")
            return ProviderConnectionTestResult(mode: .appleOnDevice,
                                                testedModel: AppleOnDeviceModel.modelName,
                                                latencyMilliseconds: elapsedMs(),
                                                discoveredModelCount: 1)
        }

        let explicit = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetModel = (explicit?.isEmpty == false ? explicit! : settings.model)
        if targetModel.isEmpty && allowModelsFallback {
            let models = try await listModels()
            return ProviderConnectionTestResult(mode: .modelsEndpoint,
                                                testedModel: nil,
                                                latencyMilliseconds: elapsedMs(),
                                                discoveredModelCount: models.count)
        }

        try validateReady(requireModel: true, explicitModel: targetModel)
        let proto = settings.apiProtocol
        let apiKey = settings.apiKey
        let url: URL
        var req: URLRequest
        switch proto {
        case .openAI:
            let mode = settings.activeProvider?.openAIAPIMode ?? .chatCompletions
            switch mode {
            case .chatCompletions:
                url = try endpoint("/chat/completions")
                req = URLRequest(url: url)
                var body: [String: Any] = [
                    "model": targetModel,
                    "messages": [["role": "user", "content": "hi"]]
                ]
                if let outputTokens = Self.openAIOutputTokenParameter(settings: settings, value: 1) {
                    body[outputTokens.key] = outputTokens.value
                }
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
            case .responses:
                url = try endpoint("/responses")
                req = URLRequest(url: url)
                var body: [String: Any] = [
                    "model": targetModel,
                    "input": "hi",
                    "stream": false
                ]
                if (settings.activeProvider?.outputTokenParameterMode ?? .maxTokens) != .omitted {
                    // OpenAI Responses API 要求 max_output_tokens >= 16
                    body["max_output_tokens"] = 16
                }
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
        case .anthropic:
            url = try endpoint("/messages")
            req = URLRequest(url: url)
            let body: [String: Any] = [
                "model": targetModel,
                "max_tokens": 1,
                "messages": [["role": "user", "content": "hi"]]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        case .gemini:
            url = try endpoint("/models/\(Self.geminiModelPathSegment(targetModel)):generateContent")
            req = URLRequest(url: url)
            let body: [String: Any] = [
                "contents": [["role": "user", "parts": [["text": "hi"]]]],
                "generationConfig": ["maxOutputTokens": 8]
            ]
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyProtocolHeaders(to: &req, proto: proto, apiKey: apiKey)
        applyCustomHeaders(to: &req, provider: settings.activeProvider)
        req.timeoutInterval = min(20, max(5, effectiveTimeout))

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw AIError.badResponse(0, "无响应")
        }
        if !(200...299).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AIError.badResponse(http.statusCode, Self.sanitizedResponseBody(body, limit: 300))
        }
        return ProviderConnectionTestResult(mode: .chatCompletion,
                                            testedModel: targetModel,
                                            latencyMilliseconds: elapsedMs(),
                                            discoveredModelCount: nil)
    }

    // MARK: - 模型列表

    /// 拉取可用模型列表(GET /models; 本机 Ollama 自动兼容 /api/tags; Gemini 过滤支持 generateContent 的模型)。
    /// 返回模型 id 数组(已排序去重)。失败时抛错。
    package func listModels() async throws -> [String] {
        // Apple 端侧模型:模型列表固定,无需拉取。
        if settings.activeProvider?.isAppleOnDevice == true {
            let availability = AppleOnDeviceModel.availability()
            guard availability.isAvailable else {
                throw AIError.streamError(availability.displayText)
            }
            return [AppleOnDeviceModel.modelName]
        }
        try validateReady(requireModel: false)
        let proto = settings.apiProtocol
        let apiKey = settings.apiKey
        let provider = settings.activeProvider

        do {
            return try await fetchModelsFromStandardEndpoint(proto: proto, apiKey: apiKey, provider: provider)
        } catch let primaryError {
            // 本地 OpenAI 兼容服务（如旧版 Ollama 或非 /v1 根路径）回退尝试 Ollama 原生 /api/tags
            if proto == .openAI, provider?.isLocalEndpoint == true,
               let fallbackModels = try? await fetchModelsFromOllamaTags(provider: provider),
               !fallbackModels.isEmpty {
                return fallbackModels
            }
            throw primaryError
        }
    }

    private func fetchModelsFromStandardEndpoint(proto: APIProtocol,
                                                 apiKey: String,
                                                 provider: AIProvider?) async throws -> [String] {
        let url = try endpoint("/models")

        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        applyProtocolHeaders(to: &req, proto: proto, apiKey: apiKey)
        applyCustomHeaders(to: &req, provider: provider)

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw AIError.badResponse(http.statusCode, Self.sanitizedResponseBody(body, limit: 500))
        }

        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIError.badResponse(0, "返回格式无法解析")
        }
        let ids: [String]
        if proto == .gemini {
            let arr = (json["models"] as? [[String: Any]]) ?? (json["data"] as? [[String: Any]]) ?? []
            ids = arr.compactMap { item -> String? in
                if let methods = item["supportedGenerationMethods"] as? [String],
                   !methods.isEmpty,
                   !methods.contains(where: { $0.caseInsensitiveCompare("generateContent") == .orderedSame }) {
                    return nil
                }
                guard let raw = (item["name"] as? String) ?? (item["id"] as? String) else { return nil }
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.lowercased().hasPrefix("models/") {
                    return String(trimmed.dropFirst("models/".count))
                }
                return trimmed
            }
        } else {
            // OpenAI: { "data": [ {"id": "..."} ] }   Anthropic: { "data": [ {"id": "..."} ] }
            let arr = (json["data"] as? [[String: Any]]) ?? (json["models"] as? [[String: Any]]) ?? []
            ids = arr.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) }
        }
        let unique = Array(Set(ids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        if unique.isEmpty { throw AIError.badResponse(0, "未返回任何模型") }
        return unique
    }

    private func fetchModelsFromOllamaTags(provider: AIProvider?) async throws -> [String] {
        guard let provider else { return [] }
        let base = Self.normalizedBase(provider.baseURL,
                                       proto: provider.apiProtocol,
                                       preserveExact: provider.preserveExactBaseURL)
        guard var components = URLComponents(string: base),
              let scheme = components.scheme?.lowercased(),
              let host = components.host,
              (scheme == "http" || scheme == "https"),
              Self.isLocalHTTPHost(host) else {
            return []
        }
        components.path = "/api/tags"
        components.query = nil
        components.fragment = nil
        guard let tagsURL = components.url else { return [] }

        var req = URLRequest(url: tagsURL)
        req.httpMethod = "GET"
        req.timeoutInterval = 10
        applyCustomHeaders(to: &req, provider: provider)

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = json["models"] as? [[String: Any]] else {
            return []
        }
        let names = models.compactMap { ($0["name"] as? String) ?? ($0["model"] as? String) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return Array(Set(names)).sorted()
    }

    /// 发起流式对话。
    /// - action: 当前动作(用于 thinking 模式、per-action provider)
    /// - onToken: 主文本增量回调(主线程)
    /// - onThinking: 推理/thinking 文本回调(主线程)
    /// - onComplete: 结束回调(主线程)
    @MainActor
    package func stream(messages: [ChatMessage],
                action: AIAction? = nil,
                onToken: @escaping (String) -> Void,
                onThinking: ((String) -> Void)? = nil,
                onComplete: @escaping (Error?) -> Void) {
        latestUsage = nil
        // Apple 端侧模型:非流式单次 respond,一次性回吐(无 thinking)。
        if settings.activeProvider?.isAppleOnDevice == true {
            cancel()
            runAppleOnDevice(messages: messages, onToken: onToken, onComplete: onComplete)
            return
        }
        cancel()
        let requestGeneration = streamGeneration
        let configuration: StreamConfiguration
        do {
            configuration = try streamConfiguration(action: action)
        } catch {
            onComplete(error)
            return
        }
        let session = session
        taskLock.lock()
        streamTask = Task { [weak self] in
            do {
                try await Self.performStream(configuration: configuration,
                                             messages: messages,
                                             session: session) { [weak self] delta in
                    guard let self, !Task.isCancelled,
                          self.streamGeneration == requestGeneration else { return }
                    if let usage = delta.usage {
                        if self.latestUsage == nil { self.latestUsage = usage }
                        else { self.latestUsage?.merge(usage) }
                    }
                    if !delta.content.isEmpty { onToken(delta.content) }
                    guard !Task.isCancelled,
                          self.streamGeneration == requestGeneration else { return }
                    if !delta.thinking.isEmpty { onThinking?(delta.thinking) }
                }
                guard let self, !Task.isCancelled,
                      self.streamGeneration == requestGeneration else { return }
                // generation 守卫已保证：能走到这里就没有更新的请求接管，
                // 因此无条件清空句柄是安全的（与原 self.task = nil 同理）。
                // 注：Task 闭包是异步上下文，不能用 lock()/unlock()（Swift 6 报错），
                // 只能用 withLock 作用域锁（同步临界区，不跨越 suspension）。
                self.taskLock.withLock { self.streamTask = nil }
                onComplete(nil)
            } catch {
                guard let self, !Task.isCancelled,
                      self.streamGeneration == requestGeneration else { return }
                self.taskLock.withLock { self.streamTask = nil }
                onComplete(error)
            }
        }
        taskLock.unlock()
    }

    private static func validateImagePayloads(_ messages: [ChatMessage]) throws {
        for message in messages {
            guard let imageData = message.imageData else { continue }
            if imageData.count > Self.maxImageBytes {
                throw AIError.imageTooLarge(imageData.count)
            }
            let encodedBytes = Self.encodedImagePayloadByteCount(dataByteCount: imageData.count,
                                                                 mimeType: message.imageMimeType)
            if encodedBytes > Self.maxEncodedImagePayloadBytes {
                throw AIError.encodedImageTooLarge(encodedBytes: encodedBytes,
                                                   limitBytes: Self.maxEncodedImagePayloadBytes)
            }
        }
    }

    package static func encodedImagePayloadByteCount(dataByteCount: Int, mimeType: String) -> Int {
        let base64ByteCount = ((max(0, dataByteCount) + 2) / 3) * 4
        return "data:\(mimeType);base64,".utf8.count + base64ByteCount
    }

    /// Apple 端侧单次问答:拼 system + 用户文本,后台 respond,主线程回吐。
    @MainActor
    private func runAppleOnDevice(messages: [ChatMessage],
                                  onToken: @escaping (String) -> Void,
                                  onComplete: @escaping (Error?) -> Void) {
        let availability = AppleOnDeviceModel.availability()
        guard availability.isAvailable else {
            onComplete(AIError.streamError(availability.displayText))
            return
        }
        guard #available(macOS 26, *) else {
            onComplete(AIError.streamError(AppleOnDeviceModel.availability().displayText))
            return
        }
        let requestGeneration = streamGeneration
        let systemPrompt = messages.first(where: { $0.role == .system })?.content
        let userText = messages.filter { $0.role != .system }.map(\.content).joined(separator: "\n\n")
        let hasImage = messages.contains { $0.imageData != nil }
        streamTask = Task { [weak self] in
            do {
                guard !hasImage else {
                    throw AIError.streamError("Apple 本机模型不支持图片输入,已为你保留云端视觉模型路由。")
                }
                let text = try await AppleOnDeviceModel.respond(to: userText.isEmpty ? "hi" : userText,
                                                                systemPrompt: systemPrompt)
                guard let self, !Task.isCancelled,
                      self.streamGeneration == requestGeneration else { return }
                self.taskLock.withLock { self.streamTask = nil }
                onToken(text)
                onComplete(nil)
            } catch {
                guard let self, !Task.isCancelled,
                      self.streamGeneration == requestGeneration else { return }
                self.taskLock.withLock { self.streamTask = nil }
                onComplete(error)
            }
        }
    }

    private struct StreamConfiguration {
        var request: URLRequest
        var apiProtocol: APIProtocol
        var openAIAPIMode: OpenAIAPIMode
        var model: String
        var temperature: Double
        var maxTokens: Int
        var outputTokenParameter: (key: String, value: Int)?
        var thinkingBudget: Int?
        var includeUsage: Bool
    }

    @MainActor
    private func streamConfiguration(action: AIAction?) throws -> StreamConfiguration {
        try validateReady(requireModel: true)
        let apiProtocol = settings.apiProtocol
        let openAIAPIMode = settings.activeProvider?.openAIAPIMode ?? .chatCompletions
        let path: String
        switch apiProtocol {
        case .openAI:
            path = openAIAPIMode.endpointPath
        case .anthropic:
            path = "/messages"
        case .gemini:
            path = "/models/\(Self.geminiModelPathSegment(settings.model)):streamGenerateContent?alt=sse"
        }
        var request = URLRequest(url: try endpoint(path))
        request.httpMethod = "POST"
        request.timeoutInterval = effectiveTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let thinkingBudget = action.flatMap { $0.thinkingMode ? Self.effectiveThinkingBudget(action: $0) : nil }
        applyProtocolHeaders(to: &request, proto: apiProtocol, apiKey: settings.apiKey)
        if apiProtocol == .anthropic, thinkingBudget != nil {
            request.setValue("interleaved-thinking-2025-05-14", forHTTPHeaderField: "anthropic-beta")
        }
        applyCustomHeaders(to: &request, provider: settings.activeProvider)
        return StreamConfiguration(request: request,
                                   apiProtocol: apiProtocol,
                                   openAIAPIMode: openAIAPIMode,
                                   model: settings.model,
                                   temperature: effectiveTemperature,
                                   maxTokens: Self.effectiveMaxTokens(settings: settings,
                                       minimum: thinkingBudget.map { $0 + Self.thinkingOutputTokenMargin }),
                                   outputTokenParameter: Self.openAIOutputTokenParameter(settings: settings),
                                   thinkingBudget: thinkingBudget,
                                   includeUsage: settings.activeProvider?.streamUsageEnabled ?? true)
    }

    private static func performStream(configuration: StreamConfiguration,
                                      messages: [ChatMessage],
                                      session: URLSession,
                                      onDelta: @escaping @MainActor (AIStreamDelta) -> Void) async throws {
        try Task.checkCancellation()
        try validateImagePayloads(messages)
        var request = configuration.request
        var body: [String: Any]
        switch configuration.apiProtocol {
        case .openAI:
            switch configuration.openAIAPIMode {
            case .chatCompletions:
                body = [
                    "model": configuration.model,
                    "temperature": configuration.temperature,
                    "stream": true,
                    "messages": messages.map(openAIMessageDict)
                ]
                if configuration.includeUsage { body["stream_options"] = ["include_usage": true] }
                if let parameter = configuration.outputTokenParameter { body[parameter.key] = parameter.value }
            case .responses:
                let systemText = messages.filter { $0.role == .system }.map(\.content).joined(separator: "\n")
                let conversation = messages.filter { $0.role != .system }
                body = [
                    "model": configuration.model,
                    "stream": true,
                    "input": conversation.map(openAIResponsesInputDict)
                ]
                if !systemText.isEmpty {
                    body["instructions"] = systemText
                }
                if configuration.outputTokenParameter != nil {
                    body["max_output_tokens"] = max(16, configuration.maxTokens)
                }
                if configuration.thinkingBudget != nil {
                    body["reasoning"] = ["effort": "medium", "summary": "auto"]
                } else {
                    body["temperature"] = configuration.temperature
                }
            }
        case .anthropic:
            body = [
                "model": configuration.model,
                "temperature": configuration.temperature,
                "stream": true,
                "messages": messages.filter { $0.role != .system }.map(anthropicMessageDict),
                "max_tokens": configuration.maxTokens
            ]
            let systemText = messages.filter { $0.role == .system }.map(\.content).joined(separator: "\n")
            if !systemText.isEmpty { body["system"] = systemText }
            if let budget = configuration.thinkingBudget {
                body["thinking"] = ["type": "enabled", "budget_tokens": budget]
                body.removeValue(forKey: "temperature")
            }
        case .gemini:
            var generationConfig: [String: Any] = [
                "temperature": configuration.temperature,
                "maxOutputTokens": configuration.maxTokens
            ]
            if let budget = configuration.thinkingBudget {
                generationConfig["thinkingConfig"] = [
                    "includeThoughts": true,
                    "thinkingBudget": budget
                ]
            }
            body = [
                "contents": messages.filter { $0.role != .system }.map(geminiContentDict),
                "generationConfig": generationConfig
            ]
            let systemText = messages.filter { $0.role == .system }.map(\.content).joined(separator: "\n")
            if !systemText.isEmpty {
                body["systemInstruction"] = ["parts": [["text": systemText]]]
            }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        try Task.checkCancellation()
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        try await checkStatus(response, bytes: bytes)

        var parser = ServerSentEventParser()
        var decoder = AIStreamDecoder(apiProtocol: configuration.apiProtocol,
                                      openAIAPIMode: configuration.openAIAPIMode)
        var usageTailTimeout: Task<Void, Never>?
        defer { usageTailTimeout?.cancel() }
        do {
            for try await byte in bytes {
                try Task.checkCancellation()
                guard let event = try parser.append(byte) else { continue }
                let delta = try decoder.decode(event)
                if !delta.isEmpty { await onDelta(delta) }
                if decoder.streamTerminated { break }
                if decoder.isFinished {
                    let waitsForOpenAIChatUsageTail = configuration.apiProtocol == .openAI
                        && configuration.openAIAPIMode == .chatCompletions
                        && configuration.includeUsage
                        && delta.usage?.isComplete != true
                    if !waitsForOpenAIChatUsageTail {
                        break
                    }
                    if usageTailTimeout == nil {
                        usageTailTimeout = Task {
                            do { try await Task.sleep(for: .seconds(2)) }
                            catch { return }
                            bytes.task.cancel()
                        }
                    }
                }
            }
        } catch is URLError where decoder.isFinished {
            // 正文已由 finish_reason 确认；尾部 usage 缺失不把完整回答降为失败。
            try Task.checkCancellation()
        }
        try Task.checkCancellation()
        if !decoder.streamTerminated, let event = try parser.finish() {
            let delta = try decoder.decode(event)
            if !delta.isEmpty { await onDelta(delta) }
        }
        try decoder.validateCompletion()
    }

    private static func checkStatus(_ response: URLResponse, bytes: URLSession.AsyncBytes) async throws {
        guard let http = response as? HTTPURLResponse else {
            throw AIError.badResponse(0, "无响应")
        }
        guard !(200...299).contains(http.statusCode) else { return }
        var body = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            body.append(byte)
            if body.count >= 8_192 { break }
        }
        throw AIError.badResponse(http.statusCode,
                                 sanitizedResponseBody(String(decoding: body, as: UTF8.self), limit: 800))
    }
}
