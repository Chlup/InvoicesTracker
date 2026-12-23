import Foundation

/// The rate the dollars of a payment are compared with: what a dollar was worth when the money came.
nonisolated struct UsdBaseline: Sendable, Hashable {
    var rate: ExchangeRate

    /// Whether the rate only stands in for the rate of the payment day, which is not declared yet.
    var isStandIn: Bool

    /// Whether the rate is the uniform rate of the year the payment is converted at.
    var isUniform: Bool
}

/// What dollars are worth in crowns.
nonisolated enum UsdValuation {
    /// The rate the income of `holding` is counted by: the uniform rate of a payment converted at it, otherwise the
    /// rate stored with the payment, or the rate of the payment day when none is stored. A provisional payment always
    /// takes the rate of its payment day, since its stored rate is that of the invoice, which says nothing about the
    /// day the money came. Nil when that rate is not known.
    static func baseline(of holding: UsdHolding, rates: UsdRates) -> UsdBaseline? {
        if !holding.isProvisional {
            if let stored = holding.rate {
                return UsdBaseline(rate: stored.rate, isStandIn: false, isUniform: holding.conversion == .uniform)
            }
            guard holding.conversion == .cnbDaily else { return nil }
        }
        return rates.rate(on: holding.paidOn).map {
            UsdBaseline(rate: $0.rate, isStandIn: $0.isStandIn, isUniform: false)
        }
    }

    /// The value in haléře of `minor` cents at `rate`, rounded half up.
    static func halere(_ minor: Int64, at rate: ExchangeRate) -> Int64 {
        rate.czkHalere(fromMinor: minor)
    }

    /// `halere` in whole crowns, halves away from zero.
    static func wholeKc(_ halere: Int64) -> Int64 {
        DecimalMath.halfUp(Decimal(halere) / 100)
    }
}
