import Foundation
import Testing
@testable import InvoicesTracker

struct WorkHoursTests {
    /// The holiday of 28 October 2026, a Wednesday, is a working day of eight hours like any other.
    @Test func aMonthHasEightHoursForEveryDayFromMondayToFriday() {
        let expected = [(2026, 10, 22, 176), (2026, 11, 21, 168), (2026, 2, 20, 160), (2026, 8, 21, 168)]
        for (year, month, days, hours) in expected {
            let summary = WorkMonthSummary(month: YearMonth(year: year, month: month)!, deviations: [:], extraHours: 0)
            #expect(summary.workingDays == days, "\(year)-\(month)")
            #expect(summary.regularHours == hours, "\(year)-\(month)")
            #expect(summary.billableHours == hours, "\(year)-\(month)")
            #expect(!summary.hasEntries, "\(year)-\(month)")
        }
        #expect(WorkHours.dailyHours == 8)
        #expect(WorkHours.regularHours(on: CivilDate(iso: "2026-10-28")!) == 8)
        #expect(WorkHours.regularHours(on: CivilDate(iso: "2026-10-09")!) == 8)
        #expect(WorkHours.regularHours(on: CivilDate(iso: "2026-10-10")!) == 0)
        #expect(WorkHours.regularHours(on: CivilDate(iso: "2026-10-11")!) == 0)
    }

    @Test func overtimeAndMissingHoursAreCountedApart() {
        var deviations: [CivilDate: Int] = [:]
        for (day, hours) in [(1, 2), (7, -4), (9, 1), (10, 3), (13, 2), (15, -2)] {
            deviations[CivilDate(year: 2026, month: 10, day: day)!] = hours
        }
        deviations[CivilDate(iso: "2026-11-01")!] = 5
        let summary = WorkMonthSummary(month: YearMonth(year: 2026, month: 10)!, deviations: deviations, extraHours: 0)
        #expect(summary.workingDays == 22)
        #expect(summary.regularHours == 176)
        #expect(summary.overtimeHours == 8)
        #expect(summary.overtimeDays == 4)
        #expect(summary.missingHours == -6)
        #expect(summary.missingDays == 2)
        #expect(summary.billableHours == 178)
        #expect(summary.hasEntries)
    }

    @Test func aDayOfNoDeviationCountsAsNeitherOvertimeNorMissing() {
        let month = YearMonth(year: 2026, month: 10)!
        let summary = WorkMonthSummary(month: month, deviations: [CivilDate(iso: "2026-10-07")!: 0], extraHours: 0)
        #expect(summary == WorkMonthSummary(month: month, deviations: [:], extraHours: 0))
        #expect(!summary.hasEntries)
    }

    @Test func furtherHoursOfAMonthAreAddedToTheHoursToBill() {
        let summary = WorkMonthSummary(
            month: YearMonth(year: 2026, month: 10)!,
            deviations: [CivilDate(iso: "2026-10-01")!: 8, CivilDate(iso: "2026-10-07")!: -6], extraHours: 6)

        #expect(summary.extraHours == 6)
        #expect(summary.regularHours == 176)
        #expect(summary.overtimeHours == 8)
        #expect(summary.missingHours == -6)
        #expect(summary.billableHours == 184)
    }

    @Test func furtherHoursAloneCountAsAnEntry() {
        let month = YearMonth(year: 2026, month: 10)!

        #expect(WorkMonthSummary(month: month, deviations: [:], extraHours: 1).hasEntries)
        #expect(!WorkMonthSummary(month: month, deviations: [:], extraHours: 0).hasEntries)
        #expect(WorkHours.extraHoursRange == 0...999)
    }

    @Test func aDayTakesWhatFitsIntoTwentyFourHours() {
        #expect(WorkHours.deviationRange(on: CivilDate(iso: "2026-10-07")!) == -8...16)
        #expect(WorkHours.deviationRange(on: CivilDate(iso: "2026-10-10")!) == 0...24)
        #expect(WorkHours.deviationRange(on: CivilDate(iso: "2026-10-28")!) == -8...16)
    }
}
