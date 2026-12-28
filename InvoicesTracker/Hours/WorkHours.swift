import Foundation

/// The rules of working time, in whole hours. A working day is Monday to Friday and has eight of them, a public holiday
/// included: a holiday not worked is a deviation like any other missing day. A deviation is what a day differs from
/// that, more when positive and less when negative, and a day holds 0 to 24 hours. A month can also have further hours
/// that belong to no day.
nonisolated enum WorkHours {
    /// The hours of a working day.
    static let dailyHours = 8

    /// The whole hours a month can have beside those of its days. They are only added: hours are taken off at the days.
    static let extraHoursRange = 0...999

    /// The hours `day` has without a deviation: eight from Monday to Friday and none at a weekend.
    static func regularHours(on day: CivilDate) -> Int {
        day.weekday <= 5 ? dailyHours : 0
    }

    /// The deviations `day` can take, so that it has 0 to 24 hours: −8 to 16 from Monday to Friday and 0 to 24 at a
    /// weekend.
    static func deviationRange(on day: CivilDate) -> ClosedRange<Int> {
        let regular = regularHours(on: day)
        return -regular...(24 - regular)
    }
}

/// The hours of a month: the regular ones of its working days, what its deviations add to them and take from them, and
/// the further hours that belong to no day.
nonisolated struct WorkMonthSummary: Hashable, Sendable {
    /// The days from Monday to Friday, public holidays included.
    let workingDays: Int
    /// The hours of the working days without deviations.
    let regularHours: Int
    /// The hours of the positive deviations.
    let overtimeHours: Int
    /// The days with a positive deviation.
    let overtimeDays: Int
    /// The hours of the negative deviations, so zero or less.
    let missingHours: Int
    /// The days with a negative deviation.
    let missingDays: Int
    /// The further hours of the month, which belong to no day.
    let extraHours: Int

    /// Sums up `month` with `deviations`, the hours each day differs from its regular ones, and `extraHours`, the
    /// further hours of the month. Days outside the month are ignored, and so is a deviation of zero.
    init(month: YearMonth, deviations: [CivilDate: Int], extraHours: Int) {
        let regular = month.days.map(WorkHours.regularHours(on:))
        let inMonth = deviations.filter { month.contains($0.key) }.values
        let overtime = inMonth.filter { $0 > 0 }
        let missing = inMonth.filter { $0 < 0 }
        workingDays = regular.count { $0 > 0 }
        regularHours = regular.reduce(0, +)
        overtimeHours = overtime.reduce(0, +)
        overtimeDays = overtime.count
        missingHours = missing.reduce(0, +)
        missingDays = missing.count
        self.extraHours = extraHours
    }

    /// The hours to bill: the regular ones with the overtime and the further hours added and the missing ones taken
    /// off.
    var billableHours: Int {
        regularHours + overtimeHours + missingHours + extraHours
    }

    /// Whether anything was entered for the month: a day that differs from its regular hours, or further hours.
    var hasEntries: Bool {
        overtimeDays > 0 || missingDays > 0 || extraHours > 0
    }
}
