import SnapAILogic
import Foundation

struct ResultRunnableRouteAttempt {
    var index: Int
    var route: AIRequestRoute
    var diagnostics: AIRequestDiagnostics
    var scopedSettings: AppSettings
    var routeNote: String?
}

enum ResultRoutePreparation {
    case advance(nextIndex: Int, diagnostics: AIRequestDiagnostics, routeNote: String?)
    case unavailable(diagnostics: AIRequestDiagnostics, message: String)
    case ready(ResultRunnableRouteAttempt)
}

struct ResultRecordedRouteFailure {
    var failure: FallbackRouteFailure
    var diagnostics: AIRequestDiagnostics
}

@MainActor
final class ResultRouteAttemptCoordinator {
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    func prepare(index: Int,
                 routes: [AIRequestRoute],
                 diagnostics: AIRequestDiagnostics) -> ResultRoutePreparation {
        let route = routes[index]
        var updatedDiagnostics = diagnostics
        let hasNextRoute = routes.indices.contains(index + 1)

        if updatedDiagnostics.shouldSkipRouteBeforeRequest(route,
                                                           autoRouteEnabled: settings.autoRouteEnabled,
                                                           hasNextRoute: hasNextRoute) {
            updatedDiagnostics.mark(route: route,
                                    status: .skipped,
                                    message: updatedDiagnostics.routeSkipMessage(for: route))
            return .advance(nextIndex: index + 1,
                            diagnostics: updatedDiagnostics,
                            routeNote: updatedDiagnostics.routeSkipSwitchNote(for: route,
                                                                             nextRoute: routes[index + 1]))
        }

        updatedDiagnostics.mark(route: route, status: .running)
        guard let scopedSettings = AIRequestRouter.scopedSettings(from: settings, route: route) else {
            updatedDiagnostics.mark(route: route,
                                    status: .skipped,
                                    message: "路由模型不可用或供应商已禁用")
            if hasNextRoute {
                return .advance(nextIndex: index + 1,
                                diagnostics: updatedDiagnostics,
                                routeNote: nil)
            }
            return .unavailable(diagnostics: updatedDiagnostics,
                                message: "路由到的模型不可用,请检查供应商和模型设置。")
        }

        if updatedDiagnostics.requiresCloudRouteConfirmation(
            isLocalEndpoint: scopedSettings.activeProvider?.isLocalEndpoint == true
        ) {
            let message = "本地模型无法处理此请求；发送到云端前需要确认。请关闭自动路由并手动选择云端模型后重试。"
            updatedDiagnostics.mark(route: route,
                                    status: .failed,
                                    message: message,
                                    fallbackDecision: AIRequestFallbackDecision(reason: .cloudFallbackRequiresConfirmation))
            return .unavailable(diagnostics: updatedDiagnostics, message: message)
        }

        return .ready(ResultRunnableRouteAttempt(index: index,
                                                 route: route,
                                                 diagnostics: updatedDiagnostics,
                                                 scopedSettings: scopedSettings,
                                                 routeNote: updatedDiagnostics.routeDisplayNote(for: route)))
    }

    func recordSuccess(attempt: ResultRunnableRouteAttempt,
                       routeStartedAt: Date,
                       firstTokenMilliseconds: Int?,
                       outputCharacterCount: Int) -> AIRequestDiagnostics {
        let elapsedMilliseconds = AIRequestAttemptDiagnostic.elapsedMilliseconds(since: routeStartedAt)
        var diagnostics = attempt.diagnostics
        diagnostics.mark(route: attempt.route,
                         status: .succeeded,
                         elapsedMilliseconds: elapsedMilliseconds,
                         outputCharacterCount: outputCharacterCount)
        RoutingMetricsStore.shared.recordSuccess(route: attempt.route,
                                                 elapsedMilliseconds: elapsedMilliseconds,
                                                 firstTokenMilliseconds: firstTokenMilliseconds)
        recordAccess(attempt: attempt)
        return diagnostics
    }

    func recordFailure(error: Error,
                       outputText: String,
                       thinkingText: String,
                       routeStartedAt: Date,
                       routes: [AIRequestRoute],
                       attempt: ResultRunnableRouteAttempt,
                       firstTokenMilliseconds: Int?) -> ResultRecordedRouteFailure {
        let failure = FallbackRunner.routeFailure(
            error: error,
            outputText: outputText,
            thinkingText: thinkingText,
            routeStartedAt: routeStartedAt,
            route: attempt.route,
            routes: routes,
            index: attempt.index,
            diagnostics: attempt.diagnostics,
            fallbackEnabled: attempt.diagnostics.fallbackEnabled && settings.fallbackErrorPolicy.permits(error)
        )
        let diagnostics = failure.diagnosticsMarkingFailure(attempt.diagnostics,
                                                            route: attempt.route)
        recordAccess(attempt: attempt, error: error)
        RoutingMetricsStore.shared.recordFailure(route: attempt.route,
                                                 elapsedMilliseconds: failure.elapsedMilliseconds,
                                                 firstTokenMilliseconds: firstTokenMilliseconds,
                                                 reason: failure.safeErrorMessage)
        return ResultRecordedRouteFailure(failure: failure,
                                          diagnostics: diagnostics)
    }

    private func recordAccess(attempt: ResultRunnableRouteAttempt, error: Error? = nil) {
        guard let index = settings.providers.firstIndex(where: { $0.id == attempt.route.providerID }),
              let provider = attempt.scopedSettings.activeProvider,
              ModelAccessVerification.fingerprint(settings.providers[index]) == ModelAccessVerification.fingerprint(provider),
              let modelIndex = settings.providers[index].models.firstIndex(where: { $0.name == attempt.route.modelName }) else { return }
        settings.providers[index].models[modelIndex].verification = .make(provider: provider, error: error)
    }
}
