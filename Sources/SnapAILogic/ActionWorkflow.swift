import Foundation

package struct ActionWorkflow: Codable, Identifiable, Equatable {
    package struct Model: Codable, Hashable {
        package let providerID: String
        package let name: String
        package init(providerID: String, name: String) {
            self.providerID = providerID
            self.name = name
        }
        package func available(in settings: AppSettings) -> Bool {
            settings.switchableEntries.contains { $0.provider.id == providerID && $0.model == name }
        }
    }

    package struct Step: Codable, Identifiable, Equatable {
        package let id: UUID
        package var actionID: String
        package var review: Bool
        package var model: Model?
        package init(actionID: String, review: Bool = false) {
            id = UUID()
            self.actionID = actionID
            self.review = review
        }
    }

    package let id: UUID
    package var name: String
    package var steps: [Step]

    package init(name: String, steps: [Step]) {
        id = UUID()
        self.name = name
        self.steps = steps
    }

    package static func cleaned(_ input: [Self]) -> [Self] {
        var known = Set<UUID>()
        return input.prefix(40).compactMap { flow in
            guard known.insert(flow.id).inserted, flow.steps.count <= 24,
                  Set(flow.steps.map(\.id)).count == flow.steps.count,
                  flow.steps.allSatisfy({ !$0.actionID.isEmpty && $0.actionID.count <= 512 }) else { return nil }
            var copy = flow
            copy.name = String(copy.name.prefix(80))
            return copy
        }
    }
}
