import Testing
@testable import InvoicesTracker

/// What dollars are worth in crowns, on invented payments and rates: the rate a payment is compared with, and the
/// value of an amount at a rate.
struct UsdValuationTests {
    private static func dollar(_ rate: String) -> ExchangeRate {
        ExchangeRate(currency: .usd, amount: 1, rate: decimal(rate))
    }

    private static func holding(
        paidOn: String = "2026-03-02", conversion: PaymentConversion = .cnbDaily, rate: String? = "20.500",
        isProvisional: Bool = false
    ) -> UsdHolding {
        UsdHolding(
            invoiceID: 1, number: "20260301", numberDigits: "20260301", clientName: "Alfa Systems",
            issueDate: civilDate(paidOn), paidOn: civilDate(paidOn), receivedMinor: 1_000_000, conversion: conversion,
            rate: rate.map { StoredRate(rate: dollar($0), declaredOn: civilDate(paidOn)) },
            isProvisional: isProvisional, isKept: true, parts: [])
    }

    private static let rates = UsdRates(
        rows: dollarRows(from: "2026-02-02", through: "2026-03-13", rate: "21.000"))

    @Test func aPaymentAtTheDailyRateIsComparedWithItsOwnRate() {
        #expect(
            UsdValuation.baseline(of: Self.holding(), rates: Self.rates)
                == UsdBaseline(rate: Self.dollar("20.500"), isStandIn: false, isUniform: false))
    }

    @Test func aDailyPaymentWithoutARateIsComparedWithTheRateOfItsDay() {
        #expect(
            UsdValuation.baseline(of: Self.holding(rate: nil), rates: Self.rates)
                == UsdBaseline(rate: Self.dollar("21.000"), isStandIn: false, isUniform: false))
    }

    @Test func aUniformPaymentTakesItsUniformRate() {
        #expect(
            UsdValuation.baseline(of: Self.holding(conversion: .uniform, rate: "22.93"), rates: Self.rates)
                == UsdBaseline(rate: Self.dollar("22.93"), isStandIn: false, isUniform: true))
    }

    @Test func aProvisionalPaymentWhoseDayHasNoRateYetTakesTheLatestAsAStandIn() {
        // Its own rate is the rate of the invoice, which says nothing about the day the money came.
        let holding = Self.holding(paidOn: "2026-03-16", rate: "20.000", isProvisional: true)

        #expect(
            UsdValuation.baseline(of: holding, rates: Self.rates)
                == UsdBaseline(rate: Self.dollar("21.000"), isStandIn: true, isUniform: false))
    }

    @Test func aProvisionalPaymentTakesTheRateOfItsDayOnceItIsThere() {
        let holding = Self.holding(rate: "20.000", isProvisional: true)

        #expect(
            UsdValuation.baseline(of: holding, rates: Self.rates)
                == UsdBaseline(rate: Self.dollar("21.000"), isStandIn: false, isUniform: false))
    }

    @Test func aProvisionalPaymentOfADayWithoutStoredRatesHasNoBaseline() {
        let holding = Self.holding(paidOn: "2025-03-03", rate: "20.000", isProvisional: true)

        #expect(UsdValuation.baseline(of: holding, rates: Self.rates) == nil)
    }

    @Test func theWorkedExampleIsValuedToTheHalere() {
        let conversion = UsdValuation.halere(1_200_000, at: Self.dollar("21.400"))
        let atReceipt =
            UsdValuation.halere(1_000_000, at: Self.dollar("20.500"))
            + UsdValuation.halere(200_000, at: Self.dollar("21.000"))
        let balance = UsdValuation.halere(300_000, at: Self.dollar("21.300"))
        let balanceAtReceipt = UsdValuation.halere(300_000, at: Self.dollar("21.000"))

        #expect(conversion == 25_680_000)
        #expect(atReceipt == 24_700_000)
        #expect(balance == 6_390_000)
        #expect(balanceAtReceipt == 6_300_000)
    }

    @Test func wholeCrownsRoundHalvesAwayFromZero() {
        #expect(UsdValuation.wholeKc(149) == 1)
        #expect(UsdValuation.wholeKc(150) == 2)
        #expect(UsdValuation.wholeKc(-150) == -2)
        #expect(UsdValuation.wholeKc(-149) == -1)
    }
}
