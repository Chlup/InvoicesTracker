import Foundation

/// What the invoice editor takes from the hours of a month: the month billed, its hours and the price of one hour.
nonisolated struct HoursPrefill: Hashable, Sendable {
    var month: YearMonth

    /// The whole hours to bill.
    var hours: Int

    /// The price of one hour in minor units of the client's currency.
    var rateMinor: Int64

    /// The currency the rate was entered in.
    var currency: CurrencyCode
}
