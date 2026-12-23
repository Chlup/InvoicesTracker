import Foundation

/// Loads daily prediction conversions through the same declaration rule used by stored payments.
@MainActor
final class PredictionRateLoader {
    /// The yearly files asked for, which other screens that miss rates ask by too.
    private let fetches: RateYearFetches

    init(fetches: RateYearFetches = RateYearFetches()) {
        self.fetches = fetches
    }

    /// Resolves the original keys, capping future dates at today and using a provisional rate only for today.
    func load(
        keys: Set<PredictionRateKey>, database: Database, today: CivilDate,
        fetchYears: @escaping @MainActor ([Int]) async -> Bool
    ) async throws -> [PredictionRateKey: StoredRate] {
        try Task.checkCancellation()
        let attempt = fetches.startLoad(database: database, today: today)
        var years: Set<Int> = []
        for key in keys {
            let day = min(key.day, today)
            let lookup = try await database.cnbRate(key.currency, on: day)
            try fetches.check(attempt)
            if lookup == .notYetAvailable {
                let expected = CzechCalendar.rateDeclarationDay(for: day)
                let previous = CzechCalendar.previousBusinessDay(onOrBefore: expected.adding(days: -1))
                let next = CzechCalendar.nextBusinessDay(onOrAfter: day.adding(days: 1))
                years.formUnion([day.year, expected.year, previous.year, next.year].filter { $0 <= today.year })
            }
        }
        try await fetches.fetch(years, for: attempt, fetchYears: fetchYears)
        var rates: [PredictionRateKey: StoredRate] = [:]
        for key in keys {
            let day = min(key.day, today)
            let lookup = try await database.cnbRate(key.currency, on: day)
            try fetches.check(attempt)
            switch lookup {
            case .declared(let rate, let declaredOn):
                rates[key] = StoredRate(rate: rate, declaredOn: declaredOn)
            case .notYetAvailable where day == today:
                rates[key] = try await database.latestCNBRate(key.currency, onOrBefore: today)
            case .notYetAvailable, .notPublished:
                break
            }
        }
        try fetches.check(attempt)
        return rates
    }
}
