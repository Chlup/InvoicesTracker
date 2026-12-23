import Foundation
import Testing
@testable import InvoicesTracker

/// What the section "Zůstává v USD" of the detail of an invoice says, what is said to be lost with a payment, and what
/// is said of the conversions that a later day of the payment takes away, on invented data: 10 000,00 USD that came on
/// 2. 3. 2026 at 20,500, with today's rate at 21,400. In every expected string `\u{00A0}` is the no-break space.
struct UsdFlagBuilderTests {
    // MARK: Helpers

    private static func holding(
        kept: Bool, parts: [UsdConversionPart] = [], conversion: PaymentConversion = .cnbDaily,
        paidOn: String = "2026-03-02", rate: String? = "20.500", provisional: Bool = false
    ) -> UsdHolding {
        UsdHolding(
            invoiceID: 1, number: "20260301", numberDigits: "20260301", clientName: "Bravo Labs, Inc.",
            issueDate: civilDate("2026-02-20"), paidOn: civilDate(paidOn), receivedMinor: 1_000_000,
            conversion: conversion, rate: rate.map { storedRate("USD", $0, declaredOn: paidOn) },
            isProvisional: provisional, isKept: kept, parts: parts)
    }

    private static func part(_ id: Int64, _ day: String, _ amount: Int64) -> UsdConversionPart {
        UsdConversionPart(conversionID: id, date: civilDate(day), amountMinor: amount)
    }

    private static let june = part(1, "2026-06-10", 400_000)
    private static let july = part(2, "2026-07-03", 135_000)

    /// A dollar rate of 21,400 on every business day of the spring of 2026.
    private static var rates: UsdRates {
        UsdRates(rows: dollarRows(from: "2026-03-01", through: "2026-05-20", rate: "21.400"))
    }

    private static func section(_ holding: UsdHolding, rates: UsdRates = rates) -> UsdFlagDetail {
        UsdFlagBuilder.build(holding, rates: rates)
    }

    // MARK: The section

    @Test func anUncheckedInvoiceOffersTheBoxWithAHintAndNoAmount() {
        let section = Self.section(Self.holding(kept: false))

        #expect(section.isChecked == false)
        #expect(section.isEnabled)
        #expect(section.left == nil)
        #expect(section.converted == nil)
        #expect(section.difference == nil)
        #expect(
            section.hint
                == "Zaškrtněte, když peníze z faktury necháváte v dolarech. Započítají se do Zůstatku v USD.")
    }

    @Test func aCheckedInvoiceShowsItsDollarsAndTheDifferenceAgainstTheDayTheyCame() {
        let section = Self.section(Self.holding(kept: true))

        #expect(section.isChecked)
        #expect(section.isEnabled)
        #expect(section.left == "10\u{00A0}000,00\u{00A0}USD")
        #expect(section.converted == nil)
        #expect(
            section.difference
                == UsdFlagDetail.Difference(
                    label: "Směna dnes proti dni přijetí", value: "+9\u{00A0}000\u{00A0}Kč", tone: .better))
        #expect(section.hint == nil)
    }

    @Test func aPartlyConvertedInvoiceNamesTheDayOfItsOneConversion() {
        let section = Self.section(Self.holding(kept: true, parts: [Self.june]))

        #expect(section.isChecked)
        #expect(section.left == "6\u{00A0}000,00\u{00A0}USD")
        #expect(
            section.converted
                == UsdFlagDetail.Converted(
                    heading: "Směněno 10.\u{00A0}6.\u{00A0}2026", total: "4\u{00A0}000,00\u{00A0}USD", rows: [],
                    leftShare: 0.6))
        #expect(section.difference?.value == "+5\u{00A0}400\u{00A0}Kč")
        #expect(section.hint == nil)
    }

    @Test func severalConversionsAreListedEachWithItsDay() {
        let section = Self.section(Self.holding(kept: true, parts: [Self.june, Self.july]))

        #expect(section.converted?.heading == "Směněno na Kč")
        #expect(section.converted?.total == "5\u{00A0}350,00\u{00A0}USD")
        #expect(
            section.converted?.rows == [
                UsdFlagDetail.Conversion(
                    id: 1, date: "10.\u{00A0}6.\u{00A0}2026", amount: "4\u{00A0}000,00\u{00A0}USD"),
                UsdFlagDetail.Conversion(
                    id: 2, date: "3.\u{00A0}7.\u{00A0}2026", amount: "1\u{00A0}350,00\u{00A0}USD"),
            ])
    }

    @Test func aPartlyConvertedInvoiceThatIsUncheckedSaysThatItsRestIsNotCounted() {
        let section = Self.section(Self.holding(kept: false, parts: [Self.june]))

        #expect(section.isChecked == false)
        #expect(section.isEnabled)
        #expect(section.left == nil)
        #expect(section.converted?.total == "4\u{00A0}000,00\u{00A0}USD")
        #expect(section.converted?.leftShare == 0)
        #expect(section.difference == nil)
        #expect(section.hint == "Zbylých 6\u{00A0}000,00\u{00A0}USD se do Zůstatku v USD nepočítá.")
    }

    @Test func aWhollyConvertedInvoiceHasTheBoxOffForGood() {
        let section = Self.section(Self.holding(kept: false, parts: [Self.part(1, "2026-06-10", 1_000_000)]))

        #expect(section.isChecked == false)
        #expect(section.isEnabled == false)
        #expect(section.left == nil)
        #expect(section.difference == nil)
        #expect(
            section.hint
                == "Celou platbu jste směnili na Kč. Zpátky ji vrátíte odebráním směny v Zůstatku v USD.")
    }

    /// The uniform rate of the year is what the income was counted by: 22,00 against 21,400 today.
    @Test func aPaymentAtTheUniformRateIsComparedWithItAndTheYearIsNamed() {
        let section = Self.section(Self.holding(kept: true, conversion: .uniform, rate: "22.00"))

        #expect(section.difference?.label == "Směna dnes proti jednotnému kurzu 2026")
        #expect(section.difference?.value == "−6\u{00A0}000\u{00A0}Kč")
        #expect(section.difference?.tone == .worse)
    }

    /// The rate of the day of the payment is not declared, so the latest one stands in, never the invoice's own, and
    /// the difference is written without "≈".
    @Test func aPaymentAtAStandInRateIsComparedWithTheLatestRate() {
        let section = Self.section(Self.holding(kept: true, paidOn: "2026-05-21", rate: "19.000", provisional: true))

        #expect(section.difference?.value == "0\u{00A0}Kč")
        #expect(section.difference?.tone == .same)
    }

    @Test func aDifferenceThatNeedsAMissingRateReadsADash() {
        let section = Self.section(Self.holding(kept: true), rates: UsdRates(rows: []))

        #expect(section.difference?.value == "–")
        #expect(section.difference?.tone == .same)
    }

    // MARK: What is lost with a payment

    @Test func theLossLineNamesTheBalanceAndTheConversionsOnlyWhereTheyApply() {
        #expect(UsdFlagBuilder.lossLine(of: nil) == nil)
        #expect(UsdFlagBuilder.lossLine(of: Self.holding(kept: false)) == nil)
        #expect(
            UsdFlagBuilder.lossLine(of: Self.holding(kept: true))
                == "Zůstatek v USD klesne o 10\u{00A0}000,00\u{00A0}USD.")
        #expect(
            UsdFlagBuilder.lossLine(of: Self.holding(kept: false, parts: [Self.june]))
                == "Směny na Kč se zmenší o 4\u{00A0}000,00\u{00A0}USD, které se vzaly z této faktury.")
        #expect(
            UsdFlagBuilder.lossLine(of: Self.holding(kept: true, parts: [Self.june]))
                == "Zůstatek v USD klesne o 6\u{00A0}000,00\u{00A0}USD. "
                + "Směny na Kč se zmenší o 4\u{00A0}000,00\u{00A0}USD, které se vzaly z této faktury.")
    }

    // MARK: A later day of the payment

    @Test func aDayAfterOneConversionSaysThatItGoesAndTheDollarsReturn() {
        let kept = Self.holding(kept: true, parts: [Self.june])

        #expect(
            UsdFlagBuilder.dayNote(of: kept, paidOn: civilDate("2026-06-11"))
                == "Směna z 10.\u{00A0}6.\u{00A0}2026 byla dřív než nový den platby. "
                + "Odebere se z této faktury a dolary se vrátí do zůstatku.")
        // A conversion on the new day itself stays.
        #expect(UsdFlagBuilder.dayNote(of: kept, paidOn: civilDate("2026-06-10")) == nil)
        #expect(UsdFlagBuilder.dayNote(of: nil, paidOn: civilDate("2026-06-11")) == nil)
    }

    @Test func severalConversionsAreNamedByTheirDays() {
        let kept = Self.holding(kept: true, parts: [Self.june, Self.july])

        #expect(
            UsdFlagBuilder.dayNote(of: kept, paidOn: civilDate("2026-07-04"))
                == "Směny z 10.\u{00A0}6.\u{00A0}2026 a 3.\u{00A0}7.\u{00A0}2026 byly dřív než nový den platby. "
                + "Odeberou se z této faktury a dolary se vrátí do zůstatku.")
        let three = Self.holding(kept: true, parts: [Self.part(3, "2026-06-01", 100), Self.june, Self.july])
        #expect(
            UsdFlagBuilder.dayNote(of: three, paidOn: civilDate("2026-07-04"))?.hasPrefix(
                "Směny z 1.\u{00A0}6.\u{00A0}2026, 10.\u{00A0}6.\u{00A0}2026 a 3.\u{00A0}7.\u{00A0}2026 byly") == true)
    }

    /// An invoice that was unchecked by hand stays unchecked after the save, so nothing returns to the balance; one
    /// converted whole is marked again.
    @Test func theDollarsAreSaidToReturnOnlyWhenTheInvoiceWillBeMarked() {
        #expect(
            UsdFlagBuilder.dayNote(
                of: Self.holding(kept: false, parts: [Self.june]), paidOn: civilDate("2026-06-11"))
                == "Směna z 10.\u{00A0}6.\u{00A0}2026 byla dřív než nový den platby. Odebere se z této faktury.")
        #expect(
            UsdFlagBuilder.dayNote(
                of: Self.holding(kept: false, parts: [Self.part(1, "2026-06-10", 1_000_000)]),
                paidOn: civilDate("2026-06-11"))?.hasSuffix("a dolary se vrátí do zůstatku.") == true)
    }
}
