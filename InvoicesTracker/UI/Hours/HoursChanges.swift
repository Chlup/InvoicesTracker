import Foundation

/// The changes of the hours and of the pay that are not stored yet, the newest one of each day and month.
nonisolated struct HoursChanges: Sendable {
    /// The new rows of pay, by their month.
    var pay: [YearMonth: WorkPay] = [:]

    /// The new deviations, by day.
    var days: [CivilDate: WorkDayChange] = [:]

    /// The new further hours, by month.
    var months: [YearMonth: WorkMonthChange] = [:]

    var isEmpty: Bool {
        pay.isEmpty && days.isEmpty && months.isEmpty
    }

    /// The changes as `Database.saveWork(pay:days:months:)` takes them, the oldest month or day first.
    var payRows: [WorkPay] {
        pay.values.sorted { $0.month < $1.month }
    }

    var dayChanges: [WorkDayChange] {
        days.values.sorted { $0.day < $1.day }
    }

    var monthChanges: [WorkMonthChange] {
        months.values.sorted { $0.month < $1.month }
    }

    /// What `source` is once the changes are stored, by the rules of `Database.saveWork(pay:days:months:)`: the rows of
    /// pay come first, then the days and then the further hours, zero hours remove what there is, and the pay of a
    /// change is fixed only when none holds in its month. The hours of other months than that of `source` change only
    /// its years and its pay. A source that has the changes already stays as it is.
    func applied(to source: HoursSource) -> HoursSource {
        var result = source
        for row in payRows {
            result.pay.removeAll { $0.month == row.month }
            result.pay.append(row)
        }
        for change in dayChanges {
            if source.month.contains(change.day) {
                result.deviations[change.day] = change.hours == 0 ? nil : change.hours
            }
            result.takeEntry(hours: change.hours, year: change.day.year, fixing: change.fixing)
        }
        for change in monthChanges {
            if change.month == source.month {
                result.extraHours = change.hours
            }
            result.takeEntry(hours: change.hours, year: change.month.year, fixing: change.fixing)
        }
        result.pay.sort { $0.month < $1.month }
        return result
    }
}

private nonisolated extension HoursSource {
    /// Lists `year` among the years with hours and fixes the pay `fixing` when none holds in its month, unless the
    /// entry has no `hours`. A year whose last hours are gone stays listed until the next load.
    mutating func takeEntry(hours: Int, year: Int, fixing: WorkPay?) {
        guard hours != 0 else { return }
        if !yearsWithHours.contains(year) {
            yearsWithHours = (yearsWithHours + [year]).sorted()
        }
        if let fixing, !pay.contains(where: { $0.month <= fixing.month }) {
            pay.append(fixing)
        }
    }
}
