import SnapAILogic
struct ResultRequestPreparationInput {
    var action: AIAction
    var sourceText: String
    var history: [ChatMessage]
    var explicitHasImage: Bool
    var captureMethod: TextCaptureMethod?
    var sourceContext: SelectionSourceContext?
    var submissionPrivacy: PrivacySubmissionDiagnostic?
    var selectedModel: (providerID: String, modelName: String)? = nil
    var allowsSelectedFallback = false
}

struct PreparedResultRequest {
    var routes: [AIRequestRoute]
    var diagnostics: AIRequestDiagnostics
    var submissionPrivacy: PrivacySubmissionDiagnostic?
}

enum ResultRequestPreparation {
    case ready(PreparedResultRequest)
    case unavailable(message: String,
                     diagnostics: AIRequestDiagnostics,
                     submissionPrivacy: PrivacySubmissionDiagnostic?)
}

@MainActor
final class ResultRequestPreparationCoordinator {
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    func prepare(_ input: ResultRequestPreparationInput) -> ResultRequestPreparation {
        let submissionPrivacy = refreshedSubmissionPrivacy(input.submissionPrivacy,
                                                           history: input.history)
        let contextDiagnostic = AIRequestContextDiagnostic.make(settings: settings)
        let requestHasImage = input.explicitHasImage || input.history.contains { $0.imageData != nil }
        let payloadDiagnostic = AIRequestPayloadDiagnostic.make(messages: input.history,
                                                                explicitHasImage: requestHasImage)
        let actionPipeline = ActionPipelineDiagnostic.make(action: input.action,
                                                           settings: settings,
                                                           hasImage: requestHasImage,
                                                           captureMethod: input.captureMethod,
                                                           sourceKind: input.sourceContext?.kind)
        var routes = AIRequestRouter.candidates(
            settings: settings,
            action: input.action,
            sourceText: input.sourceText,
            hasImage: requestHasImage,
            routingTextCharacterCount: payloadDiagnostic.textCharacterCount,
            routingMetrics: RoutingMetricsStore.shared.snapshot(),
            fallbackPrimaryProviderID: input.selectedModel?.providerID
        )
        if let selection = input.selectedModel {
            if let selected = AIRequestRouter.selectedRoute(settings: settings, providerID: selection.providerID,
                                                            modelName: selection.modelName) {
                routes = [selected] + (settings.fallbackEnabled && input.allowsSelectedFallback
                    ? routes.filter { $0.id != selected.id } : [])
            } else { routes = [] }
        }

        let diagnostics = makeDiagnostics(input: input,
                                          submissionPrivacy: submissionPrivacy,
                                          requestHasImage: requestHasImage,
                                          actionPipeline: actionPipeline,
                                          contextDiagnostic: contextDiagnostic,
                                          payloadDiagnostic: payloadDiagnostic,
                                          routes: routes)
        guard !routes.isEmpty else {
            return .unavailable(
                message: settings.localRoutesOnly ? "没有符合要求的本机模型。请启用本机模型并检查路由设置。"
                    : input.selectedModel != nil ? "所选服务商或模型已不可用，请检查模型设置后重试。"
                    : (settings.adaptiveRoutes && settings.autoRouteEnabled ? "没有符合图片或长度要求的可用模型，请检查路由设置。" : "没有可用的 AI 供应商或模型,请在设置中启用至少一个模型。"),
                diagnostics: diagnostics,
                submissionPrivacy: submissionPrivacy
            )
        }
        return .ready(PreparedResultRequest(routes: routes,
                                           diagnostics: diagnostics,
                                           submissionPrivacy: submissionPrivacy))
    }

    private func refreshedSubmissionPrivacy(_ privacy: PrivacySubmissionDiagnostic?,
                                            history: [ChatMessage]) -> PrivacySubmissionDiagnostic? {
        guard let privacy else { return nil }
        let counts = RequestSession.payloadCharacterCounts(messages: history)
        return privacy.withPayloadCharacterCounts(finalUserPromptCharacterCount: counts.finalUserPrompt,
                                                  systemPromptCharacterCount: counts.systemPrompt)
    }

    private func makeDiagnostics(input: ResultRequestPreparationInput,
                                 submissionPrivacy: PrivacySubmissionDiagnostic?,
                                 requestHasImage: Bool,
                                 actionPipeline: ActionPipelineDiagnostic,
                                 contextDiagnostic: AIRequestContextDiagnostic,
                                 payloadDiagnostic: AIRequestPayloadDiagnostic,
                                 routes: [AIRequestRoute]) -> AIRequestDiagnostics {
        let unavailabilitySummary = routes.isEmpty
            ? AIRequestDiagnostics.noCandidateRouteReasonSummary(providers: settings.providers)
            : "not-checked"
        let unavailabilityRecovery = routes.isEmpty
            ? AIRequestDiagnostics.noCandidateRouteRecoverySuggestion(providers: settings.providers)
            : ""
        var diagnostics = AIRequestDiagnostics(
            actionName: input.action.name,
            actionRequiresReasoning: input.action.thinkingMode,
            sourceCharacterCount: input.sourceText.count,
            hasImage: requestHasImage,
            fallbackEnabled: settings.fallbackEnabled && (input.selectedModel == nil || input.allowsSelectedFallback),
            autoRouteEnabled: settings.autoRouteEnabled,
            prefersLocalRoutes: settings.prefersLocalModelRoutes,
            routingPreference: settings.routingPreference,
            candidateCount: routes.count,
            actionPipeline: actionPipeline,
            context: contextDiagnostic,
            payload: payloadDiagnostic,
            submissionPrivacy: submissionPrivacy,
            candidateRoutes: routes,
            candidateUnavailabilitySummary: unavailabilitySummary,
            candidateUnavailabilityRecoverySuggestion: unavailabilityRecovery
        )
        diagnostics.fallbackRestriction = input.selectedModel != nil && !input.allowsSelectedFallback
            ? "手动限定，仅所选模型"
            : !settings.fallbackEnabled ? "自动备用关闭"
            : settings.fallbackBoundary.title + " / " + settings.fallbackErrorPolicy.title
        return diagnostics
    }
}
