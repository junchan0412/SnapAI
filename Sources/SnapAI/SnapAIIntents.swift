import AppIntents
import AppKit
import SnapAILogic

enum SnapAIIntentOutputFormat: String, AppEnum {
    case text
    case json

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "返回格式")
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .text: "AI 正文", .json: "JSON（含错误信息）"
    ]
}

/// 用指定动作处理一段文本(默认取剪贴板)。
struct SnapAIRunActionIntent: AppIntent {
    static var title: LocalizedStringResource = "用 SnapAI 处理文本"
    static var description = IntentDescription("用指定的 SnapAI 动作处理文本并等待 AI 正文，可供下一步使用。默认读取剪贴板。")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "文本", description: "省略时读取剪贴板，纯空白文本会报错。")
    var text: String?

    @Parameter(title: "动作", description: "留空则使用第一个启用的动作。")
    var action: String?

    @Parameter(title: "返回格式", default: .text)
    var outputFormat: SnapAIIntentOutputFormat

    @Parameter(title: "等待秒数", description: "隐私确认后等待生成完成的最长时间，范围 1–600 秒。", default: 120)
    var timeoutSeconds: Int

    static func resolveText(_ text: String?, clipboard: () -> String?) throws -> String {
        guard let source = text ?? clipboard(), !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SnapAIIntentError.emptyInput("请传入有效文本，或省略文本参数并先复制内容。")
        }
        return source
    }

    static var parameterSummary: some ParameterSummary {
        Summary("用\(\.$action)处理\(\.$text)") {
            \.$outputFormat
            \.$timeoutSeconds
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let started = ProcessInfo.processInfo.systemUptime
        var actionID: String?
        do {
            try Task.checkCancellation()
            guard (1...600).contains(timeoutSeconds) else { throw SnapAIIntentError.invalidTimeout }
            let resolved = try Self.resolveText(text) { NSPasteboard.general.string(forType: .string) }
            guard let delegate = NSApp.delegate as? AppDelegate else {
                throw SnapAIIntentError.appUnavailable("SnapAI 未在运行。")
            }
            actionID = delegate.actionForAutomation(query: action?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty)?.id
            let output = try await delegate.runAutomationAction(
                actionQuery: action?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                text: resolved,
                timeout: TimeInterval(timeoutSeconds)
            )
            return .result(value: outputFormat == .json ? try AutomationActionResult(text: output).json(actionID: actionID, started: started) : output)
        } catch {
            let failure = SnapAIIntentError.normalized(error)
            guard outputFormat == .json else { throw failure }
            return .result(value: try AutomationActionResult(error: failure).json(actionID: actionID, started: started))
        }
    }
}

/// 打开快捷提问面板(可预填文本)。
struct SnapAIOpenQuickInputIntent: AppIntent {
    static var title: LocalizedStringResource = "打开 SnapAI 快捷提问"
    static var description = IntentDescription("打开 SnapAI 快捷提问面板,可选预填文本。")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "预填文本")
    var text: String?

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let delegate = NSApp.delegate as? AppDelegate else {
            throw SnapAIIntentError.appUnavailable("SnapAI 未在运行。")
        }
        try delegate.runAutomationCommand(.openQuickInput(text: text))
        return .result()
    }
}

/// 切换模型(只匹配已启用的供应商和模型)。
struct SnapAISwitchModelIntent: AppIntent {
    static var title: LocalizedStringResource = "切换 SnapAI 模型"
    static var description = IntentDescription("切换 SnapAI 当前使用的供应商与模型。")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "供应商", description: "留空则只按模型名匹配。")
    var provider: String?

    @Parameter(title: "模型", description: "填写已启用的模型名，例如 gpt-4o。")
    var model: String

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let delegate = NSApp.delegate as? AppDelegate else {
            throw SnapAIIntentError.appUnavailable("SnapAI 未在运行。")
        }
        let providerQuery = provider?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let modelQuery = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelQuery.isEmpty else { throw AutomationURLParseError.missingModel }
        let outcome = try delegate.switchModelFromAutomation(providerQuery: providerQuery, modelQuery: modelQuery)
        return .result(value: outcome)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// 快捷指令快捷方式(Shortcuts App 边栏):三个 Intent 一键可达。
struct SnapAIContextIntent: AppIntent {
    static var title: LocalizedStringResource = "切换 SnapAI 上下文"
    @Parameter(title: "上下文名称或 ID") var profile: String?
    @Parameter(title: "取消使用当前上下文", default: false) var clear: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        try Task.checkCancellation()
        guard let app = NSApp.delegate as? AppDelegate else { throw SnapAIIntentError.appUnavailable("请启动 SnapAI。") }
        if clear {
            app.clearContextFromAutomation()
            return .result(value: "")
        }
        guard let value = AutomationContextSelection.resolve(profileQuery: profile, settings: app.settings) else {
            throw SnapAIIntentError.contextUnavailable
        }
        app.switchContextFromAutomation(profileQuery: value.profileID)
        return .result(value: value.profileID)
    }
}

struct SnapAIShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: SnapAIRunActionIntent(),
                    phrases: ["用 SnapAI 处理剪贴板", "用 SnapAI 总结文本"],
                    shortTitle: "SnapAI 处理文本",
                    systemImageName: "wand.and.stars")
        AppShortcut(intent: SnapAIOpenQuickInputIntent(),
                    phrases: ["打开 SnapAI 快捷提问"],
                    shortTitle: "SnapAI 快捷提问",
                    systemImageName: "text.bubble")
        AppShortcut(intent: SnapAIContextIntent(), phrases: ["切换 SnapAI 上下文"],
                    shortTitle: "切换 SnapAI 上下文", systemImageName: "text.book.closed")
        AppShortcut(intent: SnapAISwitchModelIntent(),
                    phrases: ["切换 SnapAI 模型"],
                    shortTitle: "切换 SnapAI 模型",
                    systemImageName: "cpu")
    }
}
