import Foundation
import Testing
@testable import InvoicesTracker

/// Dollar rates on invented days, `rate` crowns for a dollar on every Czech business day from `first` through `last`,
/// except on the days of `overrides`, which have their own.
func dollarRows(
    from first: String, through last: String, rate: String, overrides: [String: String] = [:]
) -> [CNBRateRow] {
    let start = civilDate(first)
    return (0...civilDate(last).days(since: start))
        .map { start.adding(days: $0) }
        .filter { CzechCalendar.isBusinessDay($0) }
        .map { day in
            CNBRateRow(declaredOn: day, currency: .usd, amount: 1, rate: decimal(overrides[day.iso] ?? rate))
        }
}

/// The dollar rate of a day as the balance in dollars reads it: the app's one rule, a stand-in for a day the ČNB has
/// not declared yet, and the years whose rates have to be downloaded. The rows are the real ČNB files in the test
/// fixtures.
struct UsdRatesTests {
    private static func dollars(_ years: [Int]) throws -> [CNBRateRow] {
        try cnbYearlyRows(years).filter { $0.currency == .usd }
    }

    private static func dollar(_ rate: String) -> ExchangeRate {
        ExchangeRate(currency: .usd, amount: 1, rate: decimal(rate))
    }

    @Test func theRateOfEveryDayOfAYearIsTheOneTheDatabaseGives() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        try await database.insertCNBRates(try cnbYearlyRows([2025]))
        let rows = try await database.usdRateRows(from: civilDate("2025-01-01"), through: civilDate("2025-12-31"))
        let rates = UsdRates(rows: rows)

        let start = civilDate("2025-01-01")
        for offset in 0..<365 {
            let day = start.adding(days: offset)
            switch try await database.cnbRate(.usd, on: day) {
            case .declared(let rate, let declaredOn):
                #expect(rates.rate(on: day) == UsdDayRate(rate: rate, declaredOn: declaredOn, isStandIn: false))
            case .notYetAvailable, .notPublished:
                #expect(rates.rate(on: day) == nil, "\(day)")
            }
        }
    }

    @Test func aDayAfterTheNewestRateTakesItAsAStandIn() throws {
        let rates = UsdRates(rows: try Self.dollars([2025]))
        let latest = try #require(rates.latest)

        #expect(latest.declaredOn == civilDate("2025-12-31"))
        #expect(!latest.isStandIn)
        #expect(
            rates.rate(on: civilDate("2026-03-10"))
                == UsdDayRate(rate: latest.rate, declaredOn: latest.declaredOn, isStandIn: true))
        #expect(rates.rate(on: civilDate("2026-01-01")) == latest)
    }

    @Test func thereIsNoRateWithoutRows() {
        let rates = UsdRates(rows: [])

        #expect(rates.latest == nil)
        #expect(rates.rate(on: civilDate("2026-03-10")) == nil)
    }

    @Test func onlyDollarRowsCount() throws {
        let rates = UsdRates(rows: try cnbYearlyRows([2025]))

        #expect(rates.latest?.rate.currency == .usd)
        #expect(rates.rate(on: civilDate("2025-06-10"))?.rate.currency == .usd)
    }

    @Test func aHoleInTheMiddleHasNoRateAndNamesItsYear() throws {
        let holed: Set = ["2025-03-10", "2025-03-11", "2025-03-12", "2025-03-13"]
        let rates = UsdRates(rows: try Self.dollars([2025]).filter { !holed.contains($0.declaredOn.iso) })

        #expect(rates.rate(on: civilDate("2025-03-12")) == nil)
        #expect(
            rates.missingYears(
                from: civilDate("2025-01-02"), through: civilDate("2025-12-31"),
                expectedNewest: civilDate("2025-12-31")) == [2025])
    }

    @Test func everyYearWithoutRatesBetweenTheFirstDayAndTodayIsMissing() throws {
        let rates = UsdRates(rows: try Self.dollars([2022, 2025, 2026]))

        #expect(
            rates.missingYears(
                from: civilDate("2022-03-01"), through: civilDate("2026-10-16"),
                expectedNewest: civilDate("2026-10-16")) == [2023, 2024])
    }

    @Test func aDayOfNewYearThatNeedsTheYearBeforeNamesThatYear() throws {
        let rates = UsdRates(rows: try Self.dollars([2025]))

        #expect(
            rates.missingYears(
                from: civilDate("2025-01-01"), through: civilDate("2025-12-31"),
                expectedNewest: civilDate("2025-12-31")) == [2024])
    }

    @Test func noYearIsMissingOnNewYearsDayBeforeTheFirstDeclaration() throws {
        let rates = UsdRates(rows: try Self.dollars([2025]))

        #expect(
            rates.missingYears(
                from: civilDate("2025-06-02"), through: civilDate("2026-01-01"),
                expectedNewest: civilDate("2025-12-31")).isEmpty)
    }

    @Test func aYearWithoutRowsIsMissingOnceItsFirstRateShouldBeThere() throws {
        let rates = UsdRates(rows: try Self.dollars([2025]))

        #expect(
            rates.missingYears(
                from: civilDate("2025-06-02"), through: civilDate("2026-01-02"),
                expectedNewest: civilDate("2026-01-02")) == [2026])
    }

    @Test func theRatesAreCompleteFromTheDayAfterTheLastOneWithoutARate() throws {
        let rates = UsdRates(rows: try Self.dollars([2022, 2025]))

        #expect(
            rates.firstCompleteDay(from: civilDate("2022-03-01"), through: civilDate("2025-12-31"))
                == civilDate("2025-01-02"))
        #expect(
            rates.firstCompleteDay(from: civilDate("2025-06-02"), through: civilDate("2025-12-31"))
                == civilDate("2025-06-02"))
        #expect(rates.firstCompleteDay(from: civilDate("2024-03-01"), through: civilDate("2024-12-31")) == nil)
    }

    @Test func theRateOfADayIsTheOneDeclaredThatDay() {
        let rates = UsdRates(
            rows: dollarRows(
                from: "2026-05-04", through: "2026-05-15", rate: "21.000", overrides: ["2026-05-11": "21.400"]))

        #expect(rates.rate(on: civilDate("2026-05-11"))?.rate == Self.dollar("21.400"))
    }
}
