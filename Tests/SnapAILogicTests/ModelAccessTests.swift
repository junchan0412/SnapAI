import Foundation
#if !SNAPAI_MANUAL_TEST_MAIN
@testable import SnapAILogic
#endif

func testModelAccessAndFallbackPolicies() {
    var provider = AIProvider(id: "verified", name: "Fixture", baseURL: "https://fixture.test/v1",
                              apiKey: "fixture", models: [AIModelEntry(name: "model")])
    let now = Date()
    let record = ModelAccessVerification.make(provider: provider, now: now)
    expect(record.status == .available && record.isCurrent(for: provider, now: now), "successful verification is current")
    expect(!record.isCurrent(for: provider, now: now.addingTimeInterval(86_401)), "verification expires after 24 hours")
    provider.customUserAgent = "changed"
    expect(!record.isCurrent(for: provider, now: now), "changing UA invalidates verification")
    let denied = ModelAccessVerification.make(provider: provider, error: AIClient.AIError.badResponse(403, "denied"))
    expect(denied.status == .denied && denied.httpStatus == 403, "HTTP 403 is permission denial")
    expect(FallbackBoundary.sameProvider.permits(primary: "first", candidate: "first", allowed: []), "same provider retained")
    expect(!FallbackBoundary.sameProvider.permits(primary: "first", candidate: "second", allowed: []), "cross-provider route excluded")
    expect(FallbackBoundary.allowlist.permits(primary: "first", candidate: "second", allowed: ["second"]), "allowlisted provider retained")
    for status in [401, 403, 404, 400] {
        expect(!FallbackErrorPolicy.retryableOnly.permits(AIClient.AIError.badResponse(status, "fixture")), "permission or parameter errors do not retry")
    }
    for status in [408, 429, 500, 503] {
        expect(FallbackErrorPolicy.retryableOnly.permits(AIClient.AIError.badResponse(status, "fixture")), "transient HTTP error allows fallback")
    }
    expect(!FallbackErrorPolicy.retryableOnly.permits(CancellationError()), "cancel does not fallback")
    let settings = AppSettings()
    settings.providers = [provider]
    settings.activeProviderID = provider.id
    settings.activeModel = "model"
    settings.providers[0].models[0].verification = record
    settings.providers[0].models[0].verificationNote = "manual review"
    settings.fallbackBoundary = .allowlist
    settings.fallbackProviderAllowlist = ["verified"]
    settings.fallbackErrorPolicy = .anyFailure
    if let data = try? JSONEncoder().encode(settings), let restored = try? JSONDecoder().decode(AppSettings.self, from: data) {
        expect(restored.fallbackBoundary == .allowlist && restored.fallbackErrorPolicy == .anyFailure, "fallback policy persists")
        expect(restored.providers[0].models[0].verificationNote == "manual review", "model access note persists")
    } else { expect(false, "settings roundtrip works") }
    if let data = settings.exportConfigurationData(), let restored = try? JSONDecoder().decode(AppSettings.self, from: data) {
        expect(restored.providers[0].models[0].verification == nil, "exports omit device-local verification fingerprints")
    } else { expect(false, "export works") }
}
