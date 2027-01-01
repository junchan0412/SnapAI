import Foundation
import CryptoKit

package struct ModelAccessVerification: Codable, Equatable {
    package enum Status: String, Codable, CaseIterable {
        case available, denied, missing, failed

        package var title: String {
            switch self {
            case .available: return "模型可调用"
            case .denied: return "权限拒绝"
            case .missing: return "模型或端点不存在"
            case .failed: return "验证失败"
            }
        }
    }

    package var status: Status
    package var checkedAt: Date
    package var configuration: String
    package var httpStatus: Int?

    package static func fingerprint(_ provider: AIProvider) -> String {
        let fields = [provider.baseURL, provider.apiProtocol.rawValue,
                      provider.openAIAPIMode.rawValue, provider.apiKey,
                      provider.customUserAgent, String(provider.preserveExactBaseURL),
                      String(describing: provider.maxTokens), String(describing: provider.temperature),
                      provider.outputTokenParameterMode.rawValue]
            + provider.customHeaders.map { $0.name + ":" + $0.value }
        let data = (try? JSONEncoder().encode(fields)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    package static func make(provider: AIProvider, error: Error? = nil, now: Date = Date()) -> Self {
        let code: Int?
        if let error = error as? AIClient.AIError, case .badResponse(let status, _) = error {
            code = status
        } else { code = nil }
        return Self(status: error == nil ? .available : [401, 403].contains(code ?? 0) ? .denied : code == 404 ? .missing : .failed,
                    checkedAt: now, configuration: fingerprint(provider), httpStatus: code)
    }

    package func isCurrent(for provider: AIProvider, now: Date = Date()) -> Bool {
        configuration == Self.fingerprint(provider) && checkedAt <= now
            && now.timeIntervalSince(checkedAt) < 86_400
    }
}

package enum FallbackBoundary: String, Codable, CaseIterable {
    case allProviders, sameProvider, allowlist

    package var title: String {
        switch self {
        case .allProviders: return "允许跨服务商"
        case .sameProvider: return "仅同服务商"
        case .allowlist: return "服务商白名单"
        }
    }

    package func permits(primary: String, candidate: String, allowed: Set<String>) -> Bool {
        primary == candidate || self == .allProviders || (self == .allowlist && allowed.contains(candidate))
    }
}

package enum FallbackErrorPolicy: String, Codable, CaseIterable {
    case anyFailure, retryableOnly

    package var title: String { self == .retryableOnly ? "仅可重试错误" : "所有无输出错误" }

    package func permits(_ error: Error) -> Bool {
        guard self == .retryableOnly else { return !(error is CancellationError) }
        if let error = error as? AIClient.AIError {
            switch error {
            case .badResponse(let status, _): return [408, 429].contains(status) || (500...599).contains(status)
            default: return false
            }
        }
        guard let error = error as? URLError else { return false }
        return [.timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost,
                .dnsLookupFailed, .notConnectedToInternet].contains(error.code)
    }
}
