import Foundation
import Testing
@testable import InvoicesTracker

/// The changes of Hodiny that wait to be saved, laid over what is stored: `HoursChanges.applied(to:)` must give what
/// the database reads once `Database.saveWork(pay:days:months:)` has stored the same changes, as the rules of storing
/// are written in both. Every case stores the hours and the pay it starts from in the editor's fixture, and is compared
/// for October 2026.
@Suite(.settlesBackups)
@MainActor
struct HoursChangesTests {
    /// Something stored and the changes made to it, in months of 2026.
    nonisolated struct Case: CustomTestStringConvertible, Sendable {
        /// A row of pay from a month on: of the crown template, or of the dollar one.
        nonisolated struct Pay: Sendable {
            var month: String
            var rate: Int64?
            var isCrowns = true
        }

        /// Hours of a day, or of a month, with the pay the month showed.
        nonisolated struct Hours: Sendable {
            var date: String
            var hours: Int
            var fixing: Pay?
        }

        var testDescription: String
        var storedPay: [Pay] = []
        var storedDays: [Hours] = []
        var storedMonths: [Hours] = []
        var pay: [Pay] = []
        var days: [Hours] = []
        var months: [Hours] = []
    }

    private nonisolated static let shown = Case.Pay(month: "2026-10", rate: 7_000, isCrowns: false)
    private nonisolated static let shownInSeptember = Case.Pay(month: "2026-09", rate: 6_000, isCrowns: false)

    /// The hours of November keep the year listed in the cases that remove those of October.
    private nonisolated static let november = Case.Hours(date: "2026-11-03", hours: 1)

    nonisolated static let cases = [
        Case(testDescription: "a deviation", days: [Case.Hours(date: "2026-10-07", hours: 2)]),
        Case(
            testDescription: "a deviation in place of another",
            storedDays: [Case.Hours(date: "2026-10-07", hours: 2), Case.Hours(date: "2026-10-08", hours: -4)],
            days: [Case.Hours(date: "2026-10-07", hours: -8)]),
        Case(
            testDescription: "a removed deviation",
            storedDays: [Case.Hours(date: "2026-10-07", hours: 2), november],
            days: [Case.Hours(date: "2026-10-07", hours: 0, fixing: shown)]),
        Case(testDescription: "further hours", months: [Case.Hours(date: "2026-10", hours: 12)]),
        Case(
            testDescription: "removed further hours", storedDays: [november],
            storedMonths: [Case.Hours(date: "2026-10", hours: 12)],
            months: [Case.Hours(date: "2026-10", hours: 0, fixing: shown)]),
        Case(
            testDescription: "hours of other months and years",
            days: [Case.Hours(date: "2026-09-08", hours: 1), Case.Hours(date: "2024-05-07", hours: 3)],
            months: [Case.Hours(date: "2025-12", hours: 5)]),
        Case(testDescription: "a rate", pay: [Case.Pay(month: "2026-10", rate: 80_000)]),
        Case(
            testDescription: "a rate beside an older row", storedPay: [Case.Pay(month: "2026-05", rate: 60_000)],
            pay: [Case.Pay(month: "2026-10", rate: 80_000)]),
        Case(
            testDescription: "a rate in place of the row of the month, before a later one",
            storedPay: [Case.Pay(month: "2026-10", rate: 60_000), Case.Pay(month: "2026-12", rate: 90_000)],
            pay: [Case.Pay(month: "2026-10", rate: nil, isCrowns: false)]),
        Case(
            testDescription: "a fixed pay without a row before it",
            storedPay: [Case.Pay(month: "2026-12", rate: 90_000)],
            days: [Case.Hours(date: "2026-10-07", hours: 2, fixing: shown)]),
        Case(
            testDescription: "a fixed pay of further hours",
            months: [Case.Hours(date: "2026-10", hours: 2, fixing: shown)]),
        Case(
            testDescription: "a fixed pay with a row before it",
            storedPay: [Case.Pay(month: "2026-05", rate: 60_000)],
            days: [Case.Hours(date: "2026-10-07", hours: 2, fixing: shown)],
            months: [Case.Hours(date: "2026-10", hours: 2, fixing: shown)]),
        Case(
            testDescription: "a fixed pay beside a new row of the month",
            pay: [Case.Pay(month: "2026-10", rate: 80_000)],
            days: [Case.Hours(date: "2026-10-07", hours: 2, fixing: shown)]),
        Case(
            testDescription: "fixed pays of two months",
            days: [
                Case.Hours(date: "2026-10-07", hours: 2, fixing: shown),
                Case.Hours(date: "2026-09-08", hours: 1, fixing: shownInSeptember),
            ]),
        Case(
            testDescription: "a day fixes the pay before the further hours of an earlier month",
            days: [Case.Hours(date: "2026-10-07", hours: 2, fixing: shown)],
            months: [Case.Hours(date: "2026-09", hours: 1, fixing: shownInSeptember)]),
    ]

    private let october = YearMonth(of: civilDate("2026-10-01"))

    /// What a source says of the hours and the pay, for comparing two of them.
    private struct Entries: Equatable {
        var deviations: [CivilDate: Int]
        var extraHours: Int
        var yearsWithHours: [Int]
        var pay: [WorkPay]

        init(_ source: HoursSource) {
            deviations = source.deviations
            extraHours = source.extraHours
            yearsWithHours = source.yearsWithHours
            pay = source.pay
        }
    }

    private func month(_ iso: String) throws -> YearMonth {
        try #require(YearMonth(iso: iso))
    }

    private func row(_ pay: Case.Pay, in f: EditorFixture) throws -> WorkPay {
        WorkPay(
            month: try month(pay.month), clientID: pay.isCrowns ? f.alfaID : f.bravoID,
            templateID: pay.isCrowns ? f.crownTemplate.id : f.dollarTemplate.id,
            currency: pay.isCrowns ? .czk : .usd, rateMinor: pay.rate)
    }

    private func changes(
        pay: [Case.Pay], days: [Case.Hours], months: [Case.Hours], in f: EditorFixture
    ) throws -> HoursChanges {
        var changes = HoursChanges()
        for pay in pay {
            let row = try row(pay, in: f)
            changes.pay[row.month] = row
        }
        for hours in days {
            let day = civilDate(hours.date)
            changes.days[day] = WorkDayChange(
                day: day, hours: hours.hours, fixing: try hours.fixing.map { try row($0, in: f) })
        }
        for hours in months {
            let month = try month(hours.date)
            changes.months[month] = WorkMonthChange(
                month: month, hours: hours.hours, fixing: try hours.fixing.map { try row($0, in: f) })
        }
        return changes
    }

    private func save(_ changes: HoursChanges, in f: EditorFixture) async throws -> HoursSource {
        try await f.database.saveWork(pay: changes.payRows, days: changes.dayChanges, months: changes.monthChanges)
        return try await f.database.hoursSource(month: october, today: f.app.today)
    }

    @Test(arguments: cases)
    func changesShowWhatTheDatabaseReadsOnceTheyAreStored(_ tested: Case) async throws {
        try await EditorFixture.with { f in
            let start = try changes(
                pay: tested.storedPay, days: tested.storedDays, months: tested.storedMonths, in: f)
            let before = try await save(start, in: f)
            let changes = try changes(pay: tested.pay, days: tested.days, months: tested.months, in: f)
            #expect(!changes.isEmpty)

            let shown = Entries(changes.applied(to: before))

            let after = try await save(changes, in: f)
            #expect(shown == Entries(after))
            #expect(shown != Entries(before))
            // A load that has read them already shows them once.
            #expect(Entries(changes.applied(to: after)) == shown)
        }
    }

    /// The one difference: only the database knows whether a year has hours in other months. The year stays listed
    /// until the next load.
    @Test func aYearWhoseLastHoursAreRemovedStaysListed() async throws {
        try await EditorFixture.with { f in
            let before = try await save(
                try changes(pay: [], days: [Case.Hours(date: "2026-10-07", hours: 2)], months: [], in: f), in: f)
            let removal = try changes(
                pay: [], days: [Case.Hours(date: "2026-10-07", hours: 0)], months: [], in: f)

            #expect(removal.applied(to: before).yearsWithHours == [2026])
            #expect(removal.applied(to: before).deviations.isEmpty)
            let after = try await save(removal, in: f)
            #expect(after.yearsWithHours.isEmpty)
        }
    }
}
