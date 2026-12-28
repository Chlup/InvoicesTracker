import Foundation
import Testing
@testable import InvoicesTracker

struct YearMonthTests {
    @Test func aMonthIsReadAndWrittenAsYearAndMonth() {
        let october = YearMonth(iso: "2026-10")
        #expect(october == YearMonth(year: 2026, month: 10))
        #expect(october?.year == 2026)
        #expect(october?.month == 10)
        #expect(october?.iso == "2026-10")
        #expect(YearMonth(year: 987, month: 3)?.iso == "0987-03")
        for text in ["2026-13", "2026-00", "2026-1", "26-10", "2026-10-01", "0000-01", "2026/10", " 2026-10", ""] {
            #expect(YearMonth(iso: text) == nil, "\(text)")
        }
    }

    @Test func aMonthExistsOnlyWithinTheSupportedYearsAndMonths() {
        #expect(YearMonth(year: 1, month: 1) != nil)
        #expect(YearMonth(year: 9999, month: 12) != nil)
        #expect(YearMonth(year: 0, month: 12) == nil)
        #expect(YearMonth(year: 10_000, month: 1) == nil)
        #expect(YearMonth(year: 2026, month: 0) == nil)
        #expect(YearMonth(year: 2026, month: 13) == nil)
    }

    @Test func monthsAreOrderedByTheYearAndThenByTheMonth() {
        #expect(YearMonth(year: 2026, month: 12)! < YearMonth(year: 2027, month: 1)!)
        #expect(YearMonth(year: 2026, month: 9)! < YearMonth(year: 2026, month: 10)!)
        #expect(!(YearMonth(year: 2026, month: 10)! < YearMonth(year: 2026, month: 10)!))
    }

    @Test func aMonthHasItsDaysFromTheFirstToTheLast() {
        let february = YearMonth(of: CivilDate(iso: "2028-02-17")!)
        #expect(february == YearMonth(year: 2028, month: 2))
        #expect(february.firstDay == CivilDate(iso: "2028-02-01"))
        #expect(february.lastDay == CivilDate(iso: "2028-02-29"))
        #expect(february.days.count == 29)
        #expect(february.days.first == february.firstDay)
        #expect(february.days.last == february.lastDay)
        #expect(february.days == february.days.sorted())
        #expect(february.contains(CivilDate(iso: "2028-02-29")!))
        #expect(!february.contains(CivilDate(iso: "2028-03-01")!))
        #expect(!february.contains(CivilDate(iso: "2027-02-17")!))
    }
}
