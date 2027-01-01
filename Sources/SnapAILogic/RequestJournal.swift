import Foundation
import Combine

package final class RequestJournal: ObservableObject {
    package enum Status: String, Codable, CaseIterable { case succeeded, failed, cancelled }
    package struct Hop: Codable {
        package let model: String
        package let local: Bool
        package let state: String
        package let durationMS: Int?
        package let fallback: String?
        package var provider: String? = nil
    }
    package struct Entry: Identifiable, Codable {
        package let id: UUID
        package let start: Date
        package let retry: Bool
        package var status: Status = .failed
        package var elapsedMS = 0
        package var firstTokenMS: Int?
        package var routes: [Hop] = []
        package var selectedRoute: String? = nil
        package var routeSummary: String? = nil
        package init(retry: Bool, start: Date = Date()) {
            self.id = UUID()
            self.start = start
            self.retry = retry
        }
    }
    @Published package private(set) var entries: [Entry] = []
    @MainActor package func clear() { entries = [] }
    @MainActor package func finish(_ entry: Entry, status: Status, first: Date?, diagnostics: AIRequestDiagnostics?) {
        var copy = entry
        copy.status = status
        copy.elapsedMS = Int(max(0, Date().timeIntervalSince(entry.start)) * 1000)
        copy.firstTokenMS = first.map { Int(max(0, $0.timeIntervalSince(entry.start)) * 1000) }
        copy.routes = (diagnostics?.attempts ?? []).map {
            Hop(model: $0.route.diagnosticModelName, local: $0.route.isLocalEndpoint,
                state: $0.status == .running ? status.rawValue : $0.status.rawValue,
                durationMS: $0.elapsedMilliseconds, fallback: $0.fallbackDecision?.diagnosticCode,
                provider: $0.route.diagnosticProviderName)
        }
        copy.selectedRoute = diagnostics?.candidateRoutes.first.map { $0.diagnosticProviderName + " / " + $0.diagnosticModelName }
        copy.routeSummary = diagnostics?.finalRouteSummary
        entries = [copy] + entries.prefix(199)
    }

    // Model names are user-controlled. Export opaque per-file aliases only.
    package static func export(_ entries: [Entry]) throws -> Data {
        var aliases: [String: Int] = [:]
        let safe = entries.map { entry in
            var copy = entry
            copy.selectedRoute = nil
            copy.routeSummary = nil
            copy.routes = entry.routes.map { hop in
                if aliases[hop.model] == nil { aliases[hop.model] = aliases.count + 1 }
                return Hop(model: "model-\(aliases[hop.model] ?? 0)", local: hop.local,
                           state: hop.state, durationMS: hop.durationMS, fallback: hop.fallback)
            }
            return copy
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(safe)
    }
}
