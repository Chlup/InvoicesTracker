import Foundation

/// Which yearly files of the ČNB have been asked for on behalf of screens that miss rates the cache does not hold, so
/// that they ask by the same rules. A year is downloaded once for the open database and the day: a year that was
/// fetched is not asked for again, even when a rate is still missing in it, a fetch that is on its way is joined, and
/// after a failed one only a load that starts later tries again. Other data or another day starts over.
@MainActor
final class RateYearFetches {
    /// One load of a screen, which the fetches it asks for are counted by.
    struct Load: Sendable {
        /// The order of the load among all of them.
        fileprivate let id: Int

        /// The database and the day the load began with.
        fileprivate let scope: UUID
    }

    private weak var scopedDatabase: Database?
    private var scopedDay: CivilDate?
    private var scope = UUID()
    private var completedYears: Set<Int> = []
    private var inFlight: [Int: Fetch] = [:]
    private var latestLoadID = 0
    private var failedThroughLoad: [Int: Int] = [:]

    /// A retrieval's identity keeps an older completion from changing a newer scope's bookkeeping.
    private struct Fetch {
        let id: UUID
        let task: Task<Bool, Never>
    }

    /// Begins a load of the data in `database` as of `today`. Call it before the load reads anything, so that a fetch
    /// that fails while it reads counts for it too.
    func startLoad(database: Database, today: CivilDate) -> Load {
        if scopedDatabase !== database || scopedDay != today {
            scopedDatabase = database
            scopedDay = today
            scope = UUID()
            completedYears = []
            inFlight = [:]
            failedThroughLoad = [:]
        }
        latestLoadID += 1
        return Load(id: latestLoadID, scope: scope)
    }

    /// Throws `CancellationError` when the task of the caller was cancelled, or when another database or day has taken
    /// the place of those `load` began with: it must not publish its rates then.
    func check(_ load: Load) throws {
        try Task.checkCancellation()
        guard scope == load.scope else { throw CancellationError() }
    }

    /// Downloads the yearly files of `years` with `fetchYears`, one after the other and the oldest first, as far as the
    /// rules above allow, and returns once each of them is done. Throws as `check(_:)` does.
    func fetch(
        _ years: Set<Int>, for load: Load, fetchYears: @escaping @MainActor ([Int]) async -> Bool
    ) async throws {
        let loadScope = load.scope
        try check(load)
        for year in years.sorted() {
            guard !completedYears.contains(year), load.id > (failedThroughLoad[year] ?? 0) else { continue }
            let fetch: Fetch
            if let existing = inFlight[year] {
                fetch = existing
            } else {
                let id = UUID()
                let task = Task { @MainActor [weak self] in
                    let stored = await fetchYears([year])
                    if let self, self.scope == loadScope, self.inFlight[year]?.id == id {
                        self.inFlight[year] = nil
                        if stored {
                            self.completedYears.insert(year)
                            self.failedThroughLoad[year] = nil
                        } else {
                            // Loads already reading the database share this failure; a later load may retry.
                            self.failedThroughLoad[year] = self.latestLoadID
                        }
                    }
                    return stored
                }
                fetch = Fetch(id: id, task: task)
                inFlight[year] = fetch
            }
            _ = await fetch.task.value
            try check(load)
        }
    }
}
