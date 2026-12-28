import Foundation

/// A calendar month of a year from 1 to 9999, such as October 2026. It is written as `"YYYY-MM"`.
nonisolated struct YearMonth: Hashable, Comparable, Sendable {
    /// The year, 1 to 9999.
    let year: Int
    /// The month of the year, 1 to 12.
    let month: Int

    /// Returns nil unless `year` is 1 to 9999 and `month` is 1 to 12.
    init?(year: Int, month: Int) {
        guard CivilDate(year: year, month: month, day: 1) != nil else { return nil }
        self.year = year
        self.month = month
    }

    /// The month `day` falls in.
    init(of day: CivilDate) {
        year = day.year
        month = day.month
    }

    /// Parses exactly `YYYY-MM`: four and two ASCII digits separated by a hyphen, and nothing else.
    init?(iso: String) {
        guard iso.utf8.count == 7, let firstDay = CivilDate(iso: iso + "-01") else { return nil }
        self.init(of: firstDay)
    }

    /// The month as `"YYYY-MM"`, such as `"2026-10"`.
    var iso: String {
        String(firstDay.iso.prefix(7))
    }

    /// The first day of the month.
    var firstDay: CivilDate {
        guard let day = CivilDate(year: year, month: month, day: 1) else {
            preconditionFailure("\(year)-\(month) is not a month of the years 1 to 9999.")
        }
        return day
    }

    /// The last day of the month.
    var lastDay: CivilDate {
        firstDay.endOfMonth
    }

    /// Every day of the month, from the first to the last.
    var days: [CivilDate] {
        let first = firstDay
        return (0..<lastDay.day).map { first.adding(days: $0) }
    }

    /// Whether `day` falls in this month.
    func contains(_ day: CivilDate) -> Bool {
        day.year == year && day.month == month
    }

    /// Months are ordered in time.
    static func < (lhs: YearMonth, rhs: YearMonth) -> Bool {
        lhs.firstDay < rhs.firstDay
    }
}
