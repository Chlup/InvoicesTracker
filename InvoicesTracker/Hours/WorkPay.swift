import Foundation

/// The template (or the client without one) and the hourly rate that hold from `month` until the next row.
nonisolated struct WorkPay: Hashable, Sendable {
    /// The first month the row holds in.
    var month: YearMonth

    /// The client the hours are billed to.
    var clientID: Int64

    /// The template the invoice starts from, or nil for the client without one, also after the template was deleted.
    var templateID: Int64?

    /// The currency the rate was entered in.
    var currency: CurrencyCode

    /// The price of an hour in minor units of `currency`, above zero. Nil when the person emptied the field.
    var rateMinor: Int64?
}

/// A new deviation of a day.
nonisolated struct WorkDayChange: Hashable, Sendable {
    /// The day that changes.
    var day: CivilDate

    /// The hours the day differs from its regular ones (`WorkHours.deviationRange(on:)`). Zero removes the deviation.
    var hours: Int

    /// The pay the day's month has without a rate that is just being typed. It is stored with a deviation that is not
    /// zero when no row of pay is in that month or before it, so that a later change of a template does not change the
    /// month.
    var fixing: WorkPay?
}

/// New further hours of a month.
nonisolated struct WorkMonthChange: Hashable, Sendable {
    /// The month that changes.
    var month: YearMonth

    /// The further hours of the month (`WorkHours.extraHoursRange`). Zero removes them.
    var hours: Int

    /// The pay the month has without a rate that is just being typed. It is stored with hours that are not zero when
    /// no row of pay is in the month or before it, so that a later change of a template does not change the month.
    var fixing: WorkPay?
}

/// What the hours and the rate refuse to store.
nonisolated enum WorkHoursError: Error, Equatable {
    /// A deviation would give a day less than 0 or more than 24 hours, or the further hours of a month are not from 0
    /// to 999.
    case hoursOutOfRange

    /// A rate of an hour is not above zero.
    case rateNotPositive
}
