import Foundation
import SnapAILogic

@MainActor
extension ResultViewModel {
    var minimalFailureDiagnostic: String {
        let provider = settings.providers.first { $0.id == activeRequestProviderID }
        let detail = SensitiveTextSanitizer.sanitizedMessage(errorMessage ?? "无错误", limit: 300)
        let status = detail.range(of: #"HTTP \d{3}"#, options: .regularExpression).map { String(detail[$0]) } ?? "未知"
        let model = SensitiveTextSanitizer.sanitizedMessage(activeModelName, limit: 120)
        return "协议：\(provider?.protocolDisplayBadge ?? "未知")\n模型：\(MarkdownExportSafety.metadata(model, fallback: "未选择", maxLength: 120))\n状态：\(status)\n类别：\(errorRecoveryCode ?? "未知")"
    }
    func copyMinimalFailureDiagnostic() {
        operationCoordinator.copy(text: minimalFailureDiagnostic, successMessage: "已复制最小失败摘要", emptyMessage: "暂无失败摘要")
    }
    var privacyProtectionStatusText: String? {
        submissionPrivacy?.protectionSummaryText
    }
    var contentExportProtectionEnabled: Bool {
        submissionPrivacy?.contentExportProtectionEnabled == true
    }
    var errorRecoverySuggestionText: String? {
        AIRequestDiagnostics.visibleErrorRecoverySuggestion(diagnostics: requestDiagnostics,
                                                            errorMessage: errorMessage)
    }
    var errorRecoveryCode: String? {
        AIRequestDiagnostics.visibleErrorRecoveryCode(diagnostics: requestDiagnostics,
                                                      errorMessage: errorMessage)
    }
    var errorRecoverySettingsDescriptor: ResultRecoverySettingsDescriptor {
        ResultRecoveryCommand.openAISettingsDescriptor(recoveryCode: errorRecoveryCode)
    }
    var errorRecoveryRetryDescriptor: ResultRecoveryRetryDescriptor {
        ResultRecoveryCommand.retryDescriptor(recoveryCode: errorRecoveryCode)
    }
    var errorRecoveryPrimaryAction: ResultRecoveryPrimaryAction {
        ResultRecoveryCommand.primaryAction(recoveryCode: errorRecoveryCode)
    }
    var requestHealthStatusText: String {
        requestDiagnostics?.healthStatusLine ?? "none"
    }
    var routeExplanationText: String? {
        requestDiagnostics?.visibleRouteExplanation
    }
    var routeStatusTitle: String {
        if action.usesTranslator { return action.translationEngine.title }
        return requestDiagnostics?.visibleRouteStatusTitle ?? (settings.autoRouteEnabled ? "自动路由" : "固定模型")
    }
    var activeContextSummaryText: String? {
        guard !action.usesTranslator, settings.contextStatusSummary.hasActiveContext else { return nil }
        let summary = settings.contextStatusSummary
        return "\(summary.activeProfileName) · \(summary.activeContextCharacterCount) 字"
    }
}
