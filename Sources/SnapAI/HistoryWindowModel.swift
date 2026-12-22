import Foundation
import Combine
import SnapAILogic

struct HistoryWindowPresentation: Sendable {
    var criteria: HistoryFilterCriteria
    var entries: [HistoryEntry]
    var actionNames: [String]
    var modelNames: [String]
    var tagNames: [String]
    var canCreateContextProfile: Bool
    var totalCount: Int
}

@MainActor
final class HistoryWindowModel: ObservableObject {
    @Published var selectedEntryID: String?
    @Published var criteria = HistoryFilterCriteria() {
        didSet {
            guard criteria != oldValue else { return }
            scheduleRefresh(delay: HistoryWindowRefreshPolicy.delay(queryChanged: criteria.query != oldValue.query))
        }
    }
    @Published private(set) var presentation: HistoryWindowPresentation
    @Published private(set) var isRefreshing = false
    var tagDrafts: [String: String] = [:]

    private var sourceEntries: [HistoryEntry]
    private var sourceLimit: Int
    private let historyStore: HistoryStore
    private typealias Facets = (actions: [String], models: [String], tags: [String])
    private var cachedFacets: Facets?
    private var activeSearch: Progress?
    private var historyObservation: AnyCancellable?
    private let refreshQueue = DispatchQueue(label: "com.snapai.history-window-refresh",
                                             qos: .userInitiated)

    init(settings: AppSettings) {
        sourceEntries = settings.history
        sourceLimit = settings.historyLimit
        historyStore = settings.persistenceHistoryStore
        presentation = Self.makePresentation(criteria: HistoryFilterCriteria(), entries: sourceEntries,
                                             filtered: sourceEntries, facets: ([], [], []))

        historyObservation = settings.$history
            .combineLatest(settings.$historyLimit)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] entries, limit in
                guard let self else { return }
                self.sourceEntries = entries
                self.sourceLimit = limit
                self.cachedFacets = nil
                self.scheduleRefresh(delay: 0)
            }

        scheduleRefresh(delay: 0)
    }

    deinit {
        activeSearch?.cancel()
    }

    func resetFilters() { criteria = HistoryFilterCriteria() }

    func refreshImmediately() { scheduleRefresh(delay: 0) }

    private func scheduleRefresh(delay: TimeInterval) {
        // Only the current request may publish either fast or semantic results.
        activeSearch?.cancel()
        let search = Progress(totalUnitCount: 1)
        activeSearch = search
        if !isRefreshing { isRefreshing = true }
        refreshQueue.asyncAfter(deadline: .now() + delay) {
            [weak self, criteria, entries = sourceEntries, limit = sourceLimit, historyStore, cachedFacets] in
            guard !search.isCancelled else { return }
            let facets = cachedFacets ?? (HistoryFilterCriteria.facetValues(entries.map(\.displayActionName)),
                                          HistoryFilterCriteria.facetValues(entries.map(\.displayModelFilterName)),
                                          HistoryFilterCriteria.facetValues(entries.flatMap(\.displayTags)))
            let publish = { [weak self] (filtered: [HistoryEntry], final: Bool) in
                guard !search.isCancelled else { return }
                let presentation = Self.makePresentation(criteria: criteria, entries: entries,
                                                         filtered: filtered, facets: facets)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.activeSearch === search else { return }
                    self.cachedFacets = facets
                    self.presentation = presentation
                    if final {
                        self.activeSearch = nil
                        self.isRefreshing = false
                    }
                }
            }
            let filtered = HistorySearch.filteredEntries(
                criteria: criteria, memoryEntries: entries, limit: limit,
                searchStore: historyStore.search,
                shouldCancel: { search.isCancelled },
                onFastResults: { publish($0, false) })
            publish(filtered, true)
        }
    }

    nonisolated private static func makePresentation(criteria: HistoryFilterCriteria,
                                         entries: [HistoryEntry],
                                         filtered: [HistoryEntry],
                                         facets: Facets) -> HistoryWindowPresentation {
        return HistoryWindowPresentation(
            criteria: criteria,
            entries: filtered,
            actionNames: facetOptions(allValue: HistoryFilterCriteria.allActions,
                                      values: facets.actions,
                                      currentValue: criteria.actionFilter),
            modelNames: facetOptions(allValue: HistoryFilterCriteria.allModels,
                                     values: facets.models,
                                     currentValue: criteria.modelFilter),
            tagNames: facetOptions(allValue: HistoryFilterCriteria.allTags,
                                   values: facets.tags,
                                   currentValue: criteria.tagFilter),
            canCreateContextProfile: filtered.contains(where: HistoryContextProfileBuilder.isUsableForContext),
            totalCount: entries.count
        )
    }

    nonisolated private static func facetOptions(allValue: String,
                                     values: [String],
                                     currentValue: String) -> [String] {
        var options = [allValue] + values
        if currentValue != allValue,
           HistoryFilterCriteria.normalizedFacetValue(currentValue) != nil,
           !options.contains(currentValue) {
            options.append(currentValue)
        }
        return options
    }
}
