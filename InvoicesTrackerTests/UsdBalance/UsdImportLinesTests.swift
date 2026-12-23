import Foundation
import Testing
@testable import InvoicesTracker

/// What the summary of an import says of an invoice whose dollars or recorded conversions the import changed, from what
/// they were before it and what they are after it. The data is invented. In every expected string `\u{00A0}` is the
/// no-break space.
struct UsdImportLinesTests {
    // MARK: Invented data

    /// A part of the conversion `id` made on `date`.
    private func part(_ id: Int64, _ date: String, _ minor: Int64) -> UsdConversionPart {
        UsdConversionPart(conversionID: id, date: civilDate(date), amountMinor: minor)
    }

    /// The trace of invoice 20261003, 10 000,00 USD paid on 2 March 2026, with `parts`.
    private func trace(
        kept: Bool = true, received: Int64 = 1_000_000, paid: String? = "2026-03-02",
        parts: [UsdConversionPart] = []
    ) -> UsdTrace {
        UsdTrace(
            invoiceID: 1, number: "20261003", isKept: kept, receivedMinor: received,
            paidOn: paid.map { civilDate($0) }, canHold: true, parts: parts)
    }

    /// Invoice 20261003 as the import stored it.
    private func invoice(
        minor: Int64 = 1_000_000, paid: String? = "2026-03-02", conversion: PaymentConversion = .cnbDaily
    ) -> Invoice {
        UsdBalanceRepositoryTests.invoice("20261003", minor: minor, paid: paid, conversion: conversion)
    }

    // MARK: Nothing changed

    @Test func anInvoiceWhoseMarkPartsAndDollarsLeftAreTheSameHasNoLine() {
        let converted = trace(parts: [part(1, "2026-06-10", 400_000)])
        // Another day of the payment with everything else the same is nothing to say.
        let moved = trace(paid: "2026-03-03", parts: converted.parts)

        #expect(UsdImportLines.line(before: converted, after: converted, invoiceAfter: invoice()) == nil)
        #expect(UsdImportLines.line(before: converted, after: moved, invoiceAfter: invoice(paid: "2026-03-03")) == nil)
    }

    @Test func anUnmarkedInvoiceWithARemainderThatGetsAHigherAmountHasNoLine() {
        let unchecked = trace(kept: false, parts: [part(1, "2026-06-10", 400_000)])
        let higher = trace(kept: false, received: 1_100_000, parts: unchecked.parts)

        #expect(UsdImportLines.line(before: unchecked, after: higher, invoiceAfter: invoice(minor: 1_100_000)) == nil)
    }

    // MARK: No payment in dollars any more

    @Test func anInvoiceThatLostItsPaymentLeftTheBalance() {
        let line = UsdImportLines.line(
            before: trace(parts: [part(1, "2026-06-10", 400_000)]), after: nil, invoiceAfter: invoice(paid: nil))

        #expect(line == "20261003 — už nemá platbu, ze Zůstatku v USD zmizela")
    }

    @Test func aPaymentThatCanHoldNoDollarsIsNotPaidInDollarsAnyMore() {
        let line = UsdImportLines.line(before: trace(), after: nil, invoiceAfter: invoice(conversion: .bankCZK))

        #expect(line == "20261003 — už není zaplacená v dolarech, ze Zůstatku v USD zmizela")
    }

    // MARK: A payment after a conversion

    @Test func aPaymentThatCameAfterAConversionNamesItsDayAndTheDollarsThatReturned() {
        let line = UsdImportLines.line(
            before: trace(parts: [part(1, "2026-06-10", 400_000)]), after: trace(paid: "2026-06-11"),
            invoiceAfter: invoice(paid: "2026-06-11"))

        #expect(
            line
                == "20261003 — platba přišla až po směně z 10.\u{00A0}6.\u{00A0}2026, dolary se vrátily do zůstatku")
    }

    @Test func twoConversionsBeforeThePaymentAreBothNamed() {
        let parts = [part(1, "2026-06-10", 400_000), part(2, "2026-07-03", 100_000)]

        let line = UsdImportLines.line(
            before: trace(parts: parts), after: trace(paid: "2026-07-04"), invoiceAfter: invoice(paid: "2026-07-04"))

        #expect(
            line
                == "20261003 — platba přišla až po směnách z 10.\u{00A0}6.\u{00A0}2026 a 3.\u{00A0}7.\u{00A0}2026,"
                + " dolary se vrátily do zůstatku")
    }

    @Test func threeDaysAreListedAndADayWithTwoConversionsOnce() {
        let parts = [
            part(1, "2026-06-10", 100_000), part(2, "2026-06-10", 100_000), part(3, "2026-07-03", 100_000),
            part(4, "2026-08-01", 100_000),
        ]

        let line = UsdImportLines.line(
            before: trace(parts: parts), after: trace(paid: "2026-08-02"), invoiceAfter: invoice(paid: "2026-08-02"))

        #expect(
            line
                == "20261003 — platba přišla až po směnách z 10.\u{00A0}6.\u{00A0}2026, 3.\u{00A0}7.\u{00A0}2026"
                + " a 1.\u{00A0}8.\u{00A0}2026, dolary se vrátily do zůstatku")
    }

    @Test(arguments: [false, true])
    func anInvoiceThatIsNotInTheBalanceGetsNoDollarsBackThere(hasTrace: Bool) {
        // Unmarked by hand: its earlier conversion goes, and nothing puts it back in the balance.
        let parts = [part(1, "2026-06-10", 400_000), part(2, "2026-07-03", 100_000)]
        let after = hasTrace ? trace(kept: false, paid: "2026-06-11", parts: [parts[1]]) : nil

        let line = UsdImportLines.line(
            before: trace(kept: false, parts: parts), after: after, invoiceAfter: invoice(paid: "2026-06-11"))

        #expect(line == "20261003 — platba přišla až po směně z 10.\u{00A0}6.\u{00A0}2026")
    }

    // MARK: Another amount

    @Test func aLowerAmountThatShrinksTheConversionsSaysSo() {
        let line = UsdImportLines.line(
            before: trace(kept: false, parts: [part(1, "2026-06-10", 1_000_000)]),
            after: trace(kept: false, received: 900_000, parts: [part(1, "2026-06-10", 900_000)]),
            invoiceAfter: invoice(minor: 900_000))

        #expect(line == "20261003 — má nižší částku, směny na Kč se zmenšily")
    }

    @Test(arguments: [Int64(900_000), 1_100_000])
    func anotherAmountThatLeavesTheConversionsRecountsTheDollars(received: Int64) {
        let parts = [part(1, "2026-06-10", 400_000)]

        let line = UsdImportLines.line(
            before: trace(parts: parts), after: trace(received: received, parts: parts),
            invoiceAfter: invoice(minor: received))

        #expect(line == "20261003 — má jinou částku, zůstatek v dolarech se přepočetl")
    }

    @Test func aWhollyConvertedInvoiceThatHasDollarsAgainRecountsThem() {
        let parts = [part(1, "2026-06-10", 1_000_000)]

        let line = UsdImportLines.line(
            before: trace(kept: false, parts: parts), after: trace(received: 1_100_000, parts: parts),
            invoiceAfter: invoice(minor: 1_100_000))

        #expect(line == "20261003 — má jinou částku, zůstatek v dolarech se přepočetl")
    }
}
