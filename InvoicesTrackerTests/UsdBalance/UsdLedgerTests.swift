import Testing
@testable import InvoicesTracker

/// What a conversion of dollars takes from the payments that hold them, on invented data: the oldest payments first,
/// and only the dollars that had arrived by the day of the conversion.
struct UsdLedgerTests {
    private static func holding(
        _ id: Int64, number: String, paidOn: String, received: Int64, kept: Bool = true, converted: Int64 = 0
    ) -> UsdHolding {
        UsdHolding(
            invoiceID: id, number: number, numberDigits: number.filter(\.isNumber), clientName: "Alfa Systems",
            issueDate: civilDate(paidOn), paidOn: civilDate(paidOn), receivedMinor: received, conversion: .cnbDaily,
            rate: nil, isProvisional: false, isKept: kept,
            parts: converted > 0
                ? [UsdConversionPart(conversionID: 1, date: civilDate(paidOn), amountMinor: converted)] : []
        )
    }

    /// A: 10 000,00 USD paid on 2 March, B: 5 000,00 USD paid on 1 April, both kept in dollars.
    private static let example = UsdLedger(holdings: [
        holding(1, number: "20260301", paidOn: "2026-03-02", received: 1_000_000),
        holding(2, number: "20260401", paidOn: "2026-04-01", received: 500_000),
    ])

    private static func part(
        _ id: Int64, _ number: String, _ paidOn: String, takes: Int64, leaves: Int64
    ) -> UsdDraw.Part {
        UsdDraw.Part(
            invoiceID: id, number: number, paidOn: civilDate(paidOn), amountMinor: takes, leftMinor: leaves)
    }

    @Test func aConversionTakesFromTheOldestPaymentFirst() {
        let draw = Self.example.draw(1_200_000, on: civilDate("2026-05-11"))

        #expect(draw.availableMinor == 1_500_000)
        #expect(
            draw.parts == [
                Self.part(1, "20260301", "2026-03-02", takes: 1_000_000, leaves: 0),
                Self.part(2, "20260401", "2026-04-01", takes: 200_000, leaves: 300_000),
            ])
    }

    @Test func paymentsOfTheSameDayGoByTheDigitsOfTheirNumbers() {
        let ledger = UsdLedger(holdings: [
            Self.holding(1, number: "2026-03-02", paidOn: "2026-03-10", received: 100),
            Self.holding(2, number: "20260301", paidOn: "2026-03-10", received: 100),
        ])

        let draw = ledger.draw(150, on: civilDate("2026-03-10"))

        #expect(draw.parts.map(\.invoiceID) == [2, 1])
        #expect(draw.parts.map(\.amountMinor) == [100, 50])
    }

    @Test func aConversionTakesOnlyFromPaymentsReceivedByItsDay() {
        let between = Self.example.draw(1_200_000, on: civilDate("2026-03-15"))
        #expect(between.availableMinor == 1_000_000)
        #expect(between.parts.map(\.invoiceID) == [1])

        #expect(Self.example.draw(100, on: civilDate("2026-03-02")).availableMinor == 1_000_000)

        let before = Self.example.draw(100, on: civilDate("2026-03-01"))
        #expect(before.availableMinor == 0)
        #expect(before.parts.isEmpty)
    }

    @Test func anUncheckedInvoiceHasNothingLeft() {
        let unchecked = Self.holding(1, number: "20260301", paidOn: "2026-03-02", received: 1_000_000, kept: false)
        let ledger = UsdLedger(holdings: [unchecked])

        #expect(unchecked.leftMinor == 0)
        #expect(unchecked.remainderMinor == 1_000_000)
        #expect(ledger.leftMinor == 0)
        #expect(ledger.draw(100, on: civilDate("2026-05-11")).parts.isEmpty)
    }

    @Test func aPartlyConvertedInvoiceKeepsItsRemainder() {
        let partly = Self.holding(
            2, number: "20260401", paidOn: "2026-04-01", received: 500_000, converted: 200_000)
        let whole = Self.holding(
            1, number: "20260301", paidOn: "2026-03-02", received: 1_000_000, kept: false, converted: 1_000_000)
        let ledger = UsdLedger(holdings: [partly, whole])

        #expect(partly.convertedMinor == 200_000)
        #expect(partly.remainderMinor == 300_000)
        #expect(partly.leftMinor == 300_000)
        #expect(!partly.isWhollyConverted)
        #expect(whole.isWhollyConverted)
        #expect(whole.leftMinor == 0)
        #expect(ledger.leftMinor == 300_000)
    }

    @Test func drawingMoreThanThereIsTakesEverything() {
        let draw = Self.example.draw(9_000_000, on: civilDate("2026-05-11"))

        #expect(draw.parts.map(\.amountMinor) == [1_000_000, 500_000])
        #expect(draw.parts.reduce(0) { $0 + $1.amountMinor } == draw.availableMinor)
    }

    @Test func theConversionsOfTheLedgerAreNewestFirstWithTheirPartsInTheOrderOfThePayments() throws {
        var first = Self.holding(1, number: "20250301", paidOn: "2025-03-02", received: 1_000)
        var second = Self.holding(2, number: "20260401", paidOn: "2026-04-01", received: 1_000)
        let early = UsdConversionPart(conversionID: 7, date: civilDate("2026-05-01"), amountMinor: 100)
        let late = UsdConversionPart(conversionID: 5, date: civilDate("2026-05-11"), amountMinor: 200)
        first.parts = [early, late]
        second.parts = [UsdConversionPart(conversionID: 5, date: civilDate("2026-05-11"), amountMinor: 50)]
        let sameDay = UsdConversionPart(conversionID: 6, date: civilDate("2026-05-11"), amountMinor: 10)
        second.parts.append(sameDay)

        let ledger = UsdLedger(holdings: [second, first])

        #expect(ledger.conversions.map(\.id) == [6, 5, 7])
        let shared = try #require(ledger.conversions.first { $0.id == 5 })
        #expect(
            shared.parts == [
                UsdConversion.Part(invoiceID: 1, amountMinor: 200),
                UsdConversion.Part(invoiceID: 2, amountMinor: 50),
            ])
        #expect(shared.amountMinor == 250)
        #expect(ledger.years == [2026, 2025])
    }
}
