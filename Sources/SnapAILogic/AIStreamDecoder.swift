import Foundation

package enum AIStreamDecodingError: LocalizedError, Equatable {
    case invalidEvent
    case eventTooLarge
    case interrupted
    case emptyResponse
    case outputLimitReached
    case contentFiltered
    case unsupportedToolCall

    package var errorDescription: String? {
        switch self {
        case .invalidEvent: return "服务返回了无法解析的流式数据，请重试。"
        case .eventTooLarge: return "服务返回的单个流式事件过大，已停止接收。"
        case .interrupted: return "连接在服务确认完成前中断，请重试。"
        case .emptyResponse: return "服务没有返回可显示的文本，请检查模型设置后重试。"
        case .outputLimitReached: return "输出已达到模型的 token 上限，当前为部分结果。可提高输出上限后重试。"
        case .contentFiltered: return "服务中止了这次输出，当前内容可能不完整。"
        case .unsupportedToolCall: return "模型请求了工具调用，但当前动作仅支持文本输出。请更换模型后重试。"
        }
    }
}

package struct ServerSentEvent: Equatable {
    package var name: String?
    package var data: String
}

/// AsyncBytes.lines 会跳过 SSE 的空行分隔符，因此在 UTF-8 字节层保留事件边界。
package struct ServerSentEventParser {
    package static let maximumEventBytes = 1_048_576

    private var line: [UInt8] = []
    private var dataLines: [String] = []
    private var eventName: String?
    private var eventByteCount = 0
    private var previousWasCarriageReturn = false
    private var isFirstLine = true

    package mutating func append(_ byte: UInt8) throws -> ServerSentEvent? {
        if previousWasCarriageReturn {
            previousWasCarriageReturn = false
            if byte == 0x0A { return nil }
        }
        if byte == 0x0D || byte == 0x0A {
            previousWasCarriageReturn = byte == 0x0D
            return try consumeLine()
        }
        guard line.count < Self.maximumEventBytes else {
            throw AIStreamDecodingError.eventTooLarge
        }
        line.append(byte)
        return nil
    }

    package mutating func finish() throws -> ServerSentEvent? {
        if !line.isEmpty, let event = try consumeLine() { return event }
        return dispatchEvent()
    }

    private mutating func consumeLine() throws -> ServerSentEvent? {
        defer { line.removeAll(keepingCapacity: true) }
        guard var value = String(bytes: line, encoding: .utf8) else {
            throw AIStreamDecodingError.invalidEvent
        }
        if isFirstLine {
            isFirstLine = false
            if value.hasPrefix("\u{FEFF}") { value.removeFirst() }
        }
        if value.isEmpty { return dispatchEvent() }
        if value.hasPrefix(":") { return nil }

        let separator = value.firstIndex(of: ":") ?? value.endIndex
        let field = value[..<separator]
        var content = separator == value.endIndex ? ""[...] : value[value.index(after: separator)...]
        if content.first == " " { content = content.dropFirst() }
        switch field {
        case "data":
            let addedBytes = content.utf8.count + 1
            guard addedBytes <= Self.maximumEventBytes - eventByteCount else {
                throw AIStreamDecodingError.eventTooLarge
            }
            eventByteCount += addedBytes
            dataLines.append(String(content))
        case "event":
            eventName = content.isEmpty ? nil : String(content)
        default:
            break
        }
        return nil
    }

    private mutating func dispatchEvent() -> ServerSentEvent? {
        defer {
            dataLines.removeAll(keepingCapacity: true)
            eventName = nil
            eventByteCount = 0
        }
        guard !dataLines.isEmpty else { return nil }
        return ServerSentEvent(name: eventName, data: dataLines.joined(separator: "\n"))
    }
}

package struct AIStreamDelta: Equatable {
    package var content = ""
    package var thinking = ""
    package var usage: AIUsage?

    package var isEmpty: Bool { content.isEmpty && thinking.isEmpty && usage == nil }
}

package struct AIStreamDecoder {
    package let apiProtocol: APIProtocol
    package let openAIAPIMode: OpenAIAPIMode
    package private(set) var isFinished = false
    package private(set) var streamTerminated = false
    private var hasContent = false
    private var stopReason: String?

    package init(apiProtocol: APIProtocol, openAIAPIMode: OpenAIAPIMode = .chatCompletions) {
        self.apiProtocol = apiProtocol
        self.openAIAPIMode = openAIAPIMode
    }

    package mutating func decode(_ event: ServerSentEvent) throws -> AIStreamDelta {
        guard !streamTerminated else { return AIStreamDelta() }
        let payload = event.data.trimmingCharacters(in: .whitespacesAndNewlines)
        if payload.isEmpty { return AIStreamDelta() }
        if event.name == "ping" || event.name == "keepalive" { return AIStreamDelta() }
        if event.name == "error" {
            throw AIClient.AIError.streamError(AIClient.sanitizedResponseBody(payload, fallback: "服务返回了流式错误"))
        }
        if apiProtocol == .openAI, payload == "[DONE]" {
            isFinished = true
            streamTerminated = true
            return AIStreamDelta()
        }
        guard let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AIStreamDecodingError.invalidEvent
        }

        var delta: AIStreamDelta
        switch apiProtocol {
        case .openAI:
            if openAIAPIMode == .responses {
                delta = try decodeOpenAIResponses(json, eventName: event.name)
            } else {
                if let message = AIClient.openAIStreamErrorMessage(from: json) {
                    throw AIClient.AIError.streamError(message)
                }
                let wasFinished = isFinished
                delta = wasFinished ? AIStreamDelta() : decodeOpenAI(json)
                if let usage = json["usage"] as? [String: Any] {
                    delta.usage = AIUsage.parse(usage, apiProtocol: .openAI)
                    delta.usage?.isFinal = isFinished || (json["choices"] as? [[String: Any]])?.isEmpty == true
                }
            }
        case .anthropic:
            if let message = AIClient.anthropicStreamErrorMessage(from: json) {
                throw AIClient.AIError.streamError(message)
            }
            delta = decodeAnthropic(json, eventName: event.name)
            if let usage = (json["usage"] as? [String: Any])
                ?? ((json["message"] as? [String: Any])?["usage"] as? [String: Any]) {
                delta.usage = AIUsage.parse(usage, apiProtocol: .anthropic)
                delta.usage?.isFinal = stopReason != nil
            }
        case .gemini:
            if let message = AIClient.geminiStreamErrorMessage(from: json) {
                throw AIClient.AIError.streamError(message)
            }
            delta = decodeGemini(json)
            if let usage = json["usageMetadata"] as? [String: Any] {
                delta.usage = AIUsage.parse(usage, apiProtocol: .gemini)
                delta.usage?.isFinal = isFinished
            }
        }
        if !hasContent, !delta.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            hasContent = true
        }
        return delta
    }

    package func validateCompletion() throws {
        guard isFinished else { throw AIStreamDecodingError.interrupted }
        switch stopReason {
        case "length", "max_tokens": throw AIStreamDecodingError.outputLimitReached
        case "content_filter", "refusal": throw AIStreamDecodingError.contentFiltered
        case "tool_calls", "function_call", "tool_use": throw AIStreamDecodingError.unsupportedToolCall
        default: break
        }
        guard hasContent else { throw AIStreamDecodingError.emptyResponse }
    }

    private mutating func decodeOpenAI(_ json: [String: Any]) -> AIStreamDelta {
        guard let choices = json["choices"] as? [[String: Any]],
              let choice = choices.first else { return AIStreamDelta() }
        if let reason = choice["finish_reason"] as? String, !reason.isEmpty {
            stopReason = reason
            // 部分兼容服务只发送 finish_reason，不另发 [DONE]。
            isFinished = true
        }
        guard let delta = choice["delta"] as? [String: Any] else { return AIStreamDelta() }
        return AIStreamDelta(content: delta["content"] as? String ?? "",
                             thinking: (delta["reasoning_content"] as? String)
                                ?? (delta["reasoning"] as? String) ?? "")
    }

    private mutating func decodeOpenAIResponses(_ json: [String: Any], eventName: String?) throws -> AIStreamDelta {
        let type = (json["type"] as? String) ?? eventName ?? ""
        if type == "error" {
            let message = AIClient.openAIStreamErrorMessage(from: json)
                ?? AIClient.sanitizedResponseBody((json["message"] as? String) ?? "", fallback: "OpenAI Responses 返回了流式错误")
            throw AIClient.AIError.streamError(message)
        }
        if let message = AIClient.openAIStreamErrorMessage(from: json) {
            throw AIClient.AIError.streamError(message)
        }

        switch type {
        case "response.output_text.delta":
            let text = json["delta"] as? String ?? ""
            return AIStreamDelta(content: text)

        case "response.output_text.done":
            if !hasContent, let text = json["text"] as? String, !text.isEmpty {
                return AIStreamDelta(content: text)
            }
            return AIStreamDelta()

        case "response.reasoning_summary_text.delta", "response.reasoning_text.delta", "response.reasoning.delta":
            let thought = json["delta"] as? String ?? ""
            return AIStreamDelta(thinking: thought)

        case "response.refusal.delta":
            stopReason = "refusal"
            return AIStreamDelta()

        case "response.failed":
            let responseObj = (json["response"] as? [String: Any]) ?? json
            if let message = AIClient.openAIStreamErrorMessage(from: responseObj) {
                throw AIClient.AIError.streamError(message)
            }
            throw AIClient.AIError.streamError("OpenAI Responses 请求失败")

        case "response.completed", "response.incomplete":
            let responseObj = (json["response"] as? [String: Any]) ?? json
            var delta = AIStreamDelta()
            if let usageObj = responseObj["usage"] as? [String: Any] {
                delta.usage = AIUsage.parse(usageObj, apiProtocol: .openAI)
                delta.usage?.isFinal = true
            }
            let status = (responseObj["status"] as? String)?.lowercased()
            if type == "response.incomplete" || status == "incomplete" {
                let reason = ((responseObj["incomplete_details"] as? [String: Any])?["reason"] as? String)?.lowercased()
                if reason == "content_filter" {
                    stopReason = "content_filter"
                } else {
                    stopReason = "max_tokens"
                }
            }
            if let outputItems = responseObj["output"] as? [[String: Any]] {
                var fallbackText = ""
                var sawFunctionCall = false
                for item in outputItems {
                    let itemType = (item["type"] as? String)?.lowercased()
                    if itemType == "function_call" || itemType == "custom_tool_call" {
                        sawFunctionCall = true
                    }
                    if !hasContent, let parts = item["content"] as? [[String: Any]] {
                        for part in parts {
                            if (part["type"] as? String) == "output_text",
                               let text = part["text"] as? String {
                                fallbackText += text
                            } else if (part["type"] as? String) == "refusal" {
                                stopReason = "refusal"
                            }
                        }
                    }
                }
                if !hasContent, !fallbackText.isEmpty {
                    delta.content = fallbackText
                } else if !hasContent, sawFunctionCall, stopReason == nil {
                    stopReason = "tool_calls"
                }
            }
            isFinished = true
            streamTerminated = true
            return delta

        default:
            return AIStreamDelta()
        }
    }

    private mutating func decodeAnthropic(_ json: [String: Any], eventName: String?) -> AIStreamDelta {
        let type = json["type"] as? String ?? eventName
        switch type {
        case "content_block_start":
            guard let block = json["content_block"] as? [String: Any] else { return AIStreamDelta() }
            return AIStreamDelta(content: block["text"] as? String ?? "",
                                 thinking: block["thinking"] as? String ?? "")
        case "content_block_delta":
            guard let delta = json["delta"] as? [String: Any] else { return AIStreamDelta() }
            return AIStreamDelta(content: delta["text"] as? String ?? "",
                                 thinking: delta["thinking"] as? String ?? "")
        case "message_delta":
            if let reason = (json["delta"] as? [String: Any])?["stop_reason"] as? String {
                stopReason = reason
            }
        case "message_stop":
            isFinished = true
            streamTerminated = true
        default:
            break
        }
        return AIStreamDelta()
    }

    private mutating func decodeGemini(_ json: [String: Any]) -> AIStreamDelta {
        if let promptFeedback = json["promptFeedback"] as? [String: Any],
           let blockReason = promptFeedback["blockReason"] as? String,
           !blockReason.isEmpty {
            stopReason = "content_filter"
            isFinished = true
            return AIStreamDelta()
        }
        guard let candidates = json["candidates"] as? [[String: Any]],
              let candidate = candidates.first else {
            return AIStreamDelta()
        }
        var content = ""
        var thinking = ""
        if let contentObj = candidate["content"] as? [String: Any],
           let parts = contentObj["parts"] as? [[String: Any]] {
            for part in parts {
                if let text = part["text"] as? String, !text.isEmpty {
                    if (part["thought"] as? Bool) == true {
                        thinking += text
                    } else {
                        content += text
                    }
                } else if part["functionCall"] != nil {
                    stopReason = "tool_calls"
                }
            }
        }
        if let reason = candidate["finishReason"] as? String, !reason.isEmpty, reason != "FINISH_REASON_UNSPECIFIED" {
            switch reason.uppercased() {
            case "STOP":
                isFinished = true
            case "MAX_TOKENS":
                stopReason = "max_tokens"
                isFinished = true
            case "SAFETY", "RECITATION", "PROHIBITED_CONTENT", "BLOCKLIST", "SPII", "IMAGE_SAFETY":
                stopReason = "content_filter"
                isFinished = true
            default:
                isFinished = true
            }
        }
        return AIStreamDelta(content: content, thinking: thinking)
    }
}
