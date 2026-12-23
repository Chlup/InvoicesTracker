import Foundation

/// The ČNB rate of the dollar as the balance in dollars uses it for one day.
nonisolated struct UsdDayRate: Sendable, Hashable {
    var rate: ExchangeRate

    /// The business day the ČNB declared the rate on.
    var declaredOn: CivilDate

    /// Whether the rate only stands in for one that is not stored yet, because the day is after the newest stored
    /// declaration. What is worked out from it is approximate until the right rate arrives.
    var isStandIn: Bool
}

/// The dollar rates the balance in dollars is valued with. The rate of a day is the one the app's one rule
/// (`RateLookup`) gives. The only addition is that a day after the newest stored declaration takes that newest rate as
/// a stand-in, so that today has a value before the ČNB declares its rate. Any other day whose rate the rows cannot
/// tell has none: an older rate is never used in its place.
nonisolated struct UsdRates: Sendable {
    private let table: RateTable

    /// The years that have at least one dollar row.
    private let storedYears: Set<Int>

    /// The newest declared rate, never a stand-in, or nil without rows.
    let latest: UsdDayRate?

    /// Takes the dollar rows of `rows`, in any order, and leaves the other currencies out.
    init(rows: [CNBRateRow]) {
        let dollarRows = rows.filter { $0.currency == .usd }
        let table = RateTable(rows: dollarRows)
        self.table = table
        storedYears = Set(dollarRows.map(\.declaredOn.year))
        if let newest = table.newestDeclaration,
            case .declared(let rate, let declaredOn) = table.lookup(.usd, on: newest)
        {
            latest = UsdDayRate(rate: rate, declaredOn: declaredOn, isStandIn: false)
        } else {
            latest = nil
        }
    }

    /// The rate of `day`, or nil when it is not stored.
    func rate(on day: CivilDate) -> UsdDayRate? {
        switch table.lookup(.usd, on: day) {
        case .declared(let rate, let declaredOn):
            return UsdDayRate(rate: rate, declaredOn: declaredOn, isStandIn: false)
        case .notYetAvailable:
            guard let latest, day > latest.declaredOn else { return nil }
            return UsdDayRate(rate: latest.rate, declaredOn: latest.declaredOn, isStandIn: true)
        case .notPublished:
            return nil
        }
    }

    /// The years whose yearly files of the ČNB are needed to value every day from `first` through `today`, oldest
    /// first. A year is missing when a day has no rate that a declaration of that year would give it, or when the year
    /// has no rows although its first rate should be there, that is, its first business day is not later than
    /// `expectedNewest`, the newest declaration the cache should have.
    func missingYears(from first: CivilDate, through today: CivilDate, expectedNewest: CivilDate) -> [Int] {
        guard first <= today else { return [] }
        var missing: Set<Int> = []
        for year in first.year...today.year where !storedYears.contains(year) {
            guard let newYear = CivilDate(year: year, month: 1, day: 1),
                CzechCalendar.nextBusinessDay(onOrAfter: newYear) <= expectedNewest
            else { continue }
            missing.insert(year)
        }
        for offset in 0...today.days(since: first) {
            let day = first.adding(days: offset)
            if rate(on: day) == nil {
                // New Year's Day and the weekend after it take the last rate of the year before.
                missing.insert(CzechCalendar.rateDeclarationDay(for: day).year)
            }
        }
        return missing.sorted()
    }

    /// The first day from which every day through `today` has a rate, not before `first`. Nil when `today` has none or
    /// `first` is after it.
    func firstCompleteDay(from first: CivilDate, through today: CivilDate) -> CivilDate? {
        guard first <= today else { return nil }
        var day = today
        var complete: CivilDate?
        while day >= first, rate(on: day) != nil {
            complete = day
            day = day.adding(days: -1)
        }
        return complete
    }
}
