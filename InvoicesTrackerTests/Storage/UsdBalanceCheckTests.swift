import Foundation
import Testing
@testable import InvoicesTracker

/// What saving and deleting an invoice does to the dollars kept from it and to the recorded conversions, so that both
/// stay in step with its payment. The data is invented: the worked example of `UsdBalanceRepositoryTests`, A
/// (10 000,00 USD paid on 2 March 2026) and B (5 000,00 USD paid on 1 April), both kept in dollars, after
/// 12 000,00 USD were converted on 11 May, which took all of A and 2 000,00 USD of B.
@Suite(.settlesBackups)
@MainActor
struct UsdBalanceCheckTests {
    private typealias Example = UsdBalanceRepositoryTests

    // MARK: Helpers

    /// A database with the worked example after its conversion, and the ids of A and B.
    private func makeConverted() async throws -> (database: Database, directory: URL, a: Int64, b: Int64) {
        let (database, directory) = try makeDatabase()
        let (a, b) = try await Example.storeExample(in: database)
        try await Example.record(1_200_000, in: database)
        return (database, directory, a, b)
    }

    /// Loads the invoice with `id`, lets `change` change it and saves it, as every edit of an invoice does.
    private func save(_ id: Int64, in database: Database, changing change: (inout Invoice) -> Void) async throws {
        var invoice = try #require(try await database.invoice(id: id))
        change(&invoice)
        try await database.saveInvoice(invoice)
    }

    /// Changes the total of an invoice without VAT to `minor` cents.
    private func total(_ minor: Int64) -> (inout Invoice) -> Void {
        { $0.items = [.fixture("1", at: minor)] }
    }

    private func ledger(_ database: Database, today: CivilDate = Example.today) async throws -> UsdLedger {
        try await database.usdLedger(through: today)
    }

    private func holding(
        _ id: Int64, in database: Database, today: CivilDate = Example.today
    ) async throws -> UsdHolding {
        try #require(try await database.usdHolding(ofInvoice: id, today: today))
    }

    private nonisolated func trace(of id: Int64, in database: Database) async throws -> UsdTrace? {
        try await database.read { try UsdBalanceCheck.before(invoiceID: id, in: $0) }
    }

    // MARK: The trace

    @Test func theTraceTellsWhatTheDollarsOfAnInvoiceStandOn() async throws {
        let (database, directory, a, b) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }
        let conversion = try #require(try await ledger(database).conversions.first)

        let whole = try #require(try await trace(of: a, in: database))
        let partly = try #require(try await trace(of: b, in: database))

        #expect(
            whole
                == UsdTrace(
                    invoiceID: a, number: "20260301", isKept: false, receivedMinor: 1_000_000,
                    paidOn: civilDate("2026-03-02"), canHold: true,
                    parts: [
                        UsdConversionPart(
                            conversionID: conversion.id, date: Example.conversionDay, amountMinor: 1_000_000)
                    ]))
        #expect(whole.leftMinor == 0)
        #expect(partly.isKept)
        #expect(partly.leftMinor == 300_000)
    }

    @Test func anInvoiceWithoutAMarkOrPartsHasNoTrace() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let id = try await database.saveInvoice(Example.invoice("20260301"))

        #expect(try await trace(of: id, in: database) == nil)
        #expect(try await trace(of: 999, in: database) == nil)
    }

    // MARK: Saves that change nothing

    @Test func savingAnInvoiceAgainKeepsItsFlagAndConversions() async throws {
        let (database, directory, a, b) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }
        let before = try await ledger(database)

        try await save(a, in: database) { _ in }
        try await save(b, in: database) { _ in }

        #expect(try await ledger(database) == before)
        #expect(try await Example.counts(in: database) == [1, 1, 2])
    }

    @Test func switchingAYearToTheUniformRateAndBackKeepsTheFlagAndTheConversions() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let app = makeAppModel(in: directory)
        try await startFresh(app)
        let database = try #require(app.database)
        try await database.insertCNBRates(try cnbYearlyRows([2025]).filter { $0.currency == .usd })
        let a = try await database.saveInvoice(Example.invoice("20250301", paid: "2025-03-03"))
        let b = try await database.saveInvoice(Example.invoice("20250401", minor: 500_000, paid: "2025-04-01"))
        for id in [a, b] {
            #expect(try await database.setKeptInUSD(true, invoiceID: id, today: app.today))
        }
        try await Example.record(1_200_000, on: civilDate("2025-05-12"), today: app.today, in: database)
        let before = try await ledger(database, today: app.today)

        for method in [IncomeFXMethod.uniform, .cnbDaily] {
            _ = await app.setFXMethod(method, year: 2025)

            let after = try await ledger(database, today: app.today)
            let conversion: PaymentConversion = method == .uniform ? .uniform : .cnbDaily
            #expect(after.holdings.map(\.conversion) == [conversion, conversion])
            #expect(after.holdings.map(\.isKept) == before.holdings.map(\.isKept))
            #expect(after.conversions == before.conversions)
        }
    }

    // MARK: A payment that can hold no dollars

    @Test func removingThePaymentTakesTheInvoiceOutOfTheBalanceAndTheConversions() async throws {
        let (database, directory, a, b) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }

        try await save(a, in: database) { $0.payment = nil }

        let ledger = try await ledger(database)
        #expect(ledger.holdings.map(\.invoiceID) == [b])
        #expect(ledger.conversions.map(\.amountMinor) == [200_000])
        #expect(try await Example.counts(in: database) == [1, 1, 1])
    }

    @Test func payingItAgainStartsUnchecked() async throws {
        let (database, directory, a, _) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }
        let payment = try #require(try await database.invoice(id: a)?.payment)
        try await save(a, in: database) { $0.payment = nil }

        try await save(a, in: database) { $0.payment = payment }

        let holding = try await holding(a, in: database)
        #expect(!holding.isKept)
        #expect(holding.parts.isEmpty)
    }

    @Test func anAmountInCrownsFromTheBankTakesTheInvoiceOut() async throws {
        let (database, directory, a, b) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }

        try await save(a, in: database) {
            $0.payment?.conversion = .bankCZK
            $0.payment?.bankCZKTotalHalere = 20_500_000
        }

        let ledger = try await ledger(database)
        #expect(ledger.holdings.map(\.invoiceID) == [b])
        #expect(ledger.conversions.map(\.amountMinor) == [200_000])
        #expect(try await Example.counts(in: database) == [1, 1, 1])
    }

    @Test func aMarkedInvoiceWithNothingConvertedLeavesTheBalanceWithItsPayment() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let (a, b) = try await Example.storeExample(in: database)

        try await save(a, in: database) { $0.payment = nil }

        #expect(try await ledger(database).holdings.map(\.invoiceID) == [b])
        #expect(try await Example.counts(in: database) == [1, 0, 0])
    }

    @Test func aMarkedInvoiceWithNothingConvertedLeavesTheBalanceForCrownsFromTheBank() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let (a, b) = try await Example.storeExample(in: database)

        try await save(a, in: database) {
            $0.payment?.conversion = .bankCZK
            $0.payment?.bankCZKTotalHalere = 20_500_000
        }

        #expect(try await ledger(database).holdings.map(\.invoiceID) == [b])
        #expect(try await Example.counts(in: database) == [1, 0, 0])
    }

    // MARK: The day of the payment

    @Test func aPaymentMovedAfterAConversionGivesItsDollarsBack() async throws {
        let (database, directory, a, _) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }

        try await save(a, in: database) { $0.payment?.date = civilDate("2026-05-12") }

        let holding = try await holding(a, in: database)
        #expect(holding.isKept)
        #expect(holding.leftMinor == 1_000_000)
        #expect(holding.parts.isEmpty)
        #expect(try await ledger(database).conversions.map(\.amountMinor) == [200_000])
    }

    @Test func aPaymentMovedToTheDayOfAConversionChangesNothing() async throws {
        let (database, directory, a, _) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }
        let parts = try await holding(a, in: database).parts

        try await save(a, in: database) { $0.payment?.date = Example.conversionDay }

        #expect(try await holding(a, in: database).parts == parts)
        #expect(try await holding(a, in: database).isKept == false)
        #expect(try await ledger(database).conversions.map(\.amountMinor) == [1_200_000])
        #expect(try await Example.counts(in: database) == [1, 1, 2])
    }

    @Test func anInvoiceCanLoseAPartAndBeCheckedAgainInOneSave() async throws {
        let (database, directory) = try makeDatabase()
        defer { removeTemporaryDirectory(directory) }
        let id = try await database.saveInvoice(Example.invoice("20260301"))
        #expect(try await database.setKeptInUSD(true, invoiceID: id, today: Example.today))
        try await Example.record(400_000, on: civilDate("2026-04-01"), in: database)
        try await Example.record(600_000, in: database)

        try await save(id, in: database) { $0.payment?.date = civilDate("2026-04-02") }

        let holding = try await holding(id, in: database)
        #expect(holding.isKept)
        #expect(holding.leftMinor == 400_000)
        #expect(holding.parts.map(\.amountMinor) == [600_000])
        #expect(try await Example.counts(in: database) == [1, 1, 1])
    }

    // MARK: The amount

    /// B has 2 000,00 USD converted on 11 May and 1 000,00 USD on 1 June, and its total is lowered.
    @Test(arguments: [(Int64(250_000), [Int64(200_000), Int64(50_000)]), (Int64(150_000), [Int64(150_000)])])
    func aLowerAmountShrinksTheNewestConversionFirst(total minor: Int64, parts: [Int64]) async throws {
        let (database, directory, _, b) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }
        let today = civilDate("2026-06-10")
        try await Example.record(100_000, on: civilDate("2026-06-01"), today: today, in: database)

        try await save(b, in: database, changing: total(minor))

        let holding = try await holding(b, in: database, today: today)
        #expect(holding.parts.map(\.amountMinor) == parts)
        #expect(!holding.isKept)
        #expect(holding.isWhollyConverted)
        #expect(try await Example.counts(in: database) == [0, Int64(parts.count), Int64(parts.count) + 1])
    }

    @Test func aHigherAmountOfAWhollyConvertedInvoiceChecksItAgain() async throws {
        let (database, directory, a, _) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }

        try await save(a, in: database, changing: total(1_100_000))

        let holding = try await holding(a, in: database)
        #expect(holding.isKept)
        #expect(holding.leftMinor == 100_000)
        #expect(holding.convertedMinor == 1_000_000)
    }

    @Test(arguments: [Int64(200_000), 600_000])
    func anInvoiceUncheckedByHandStaysUncheckedWhateverItsAmountBecomes(minor: Int64) async throws {
        let (database, directory, _, b) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }
        try await database.setKeptInUSD(false, invoiceID: b, today: Example.today)

        try await save(b, in: database, changing: total(minor))

        #expect(try await holding(b, in: database).isKept == false)
    }

    // MARK: Conversions left without parts

    @Test func aConversionLeftWithoutPartsGoesAfterThePaymentsAreRemoved() async throws {
        let (database, directory, a, b) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }

        try await save(a, in: database) { $0.payment = nil }
        try await save(b, in: database) { $0.payment = nil }

        #expect(try await Example.counts(in: database) == [0, 0, 0])
    }

    @Test func aConversionLeftWithoutPartsGoesAfterTheInvoicesAreDeleted() async throws {
        let (database, directory, a, b) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }

        try await database.deleteInvoice(id: a)
        #expect(try await ledger(database).conversions.map(\.amountMinor) == [200_000])
        try await database.deleteInvoice(id: b)

        #expect(try await Example.counts(in: database) == [0, 0, 0])
    }

    // MARK: One transaction

    @Test func aFailedSaveChangesNothingOfTheBalance() async throws {
        let (database, directory, _, b) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }
        let before = try await ledger(database)

        await #expect(throws: InvoiceError.self) {
            try await save(b, in: database) {
                $0.number = "20260301"
                $0.payment = nil
            }
        }

        #expect(try await ledger(database) == before)
    }

    /// A trigger makes the last step of the check fail, after it has already taken the mark and the parts.
    @Test func aCheckThatFailsUndoesTheSaveOfTheInvoice() async throws {
        let (database, directory, a, b) = try await makeConverted()
        defer { removeTemporaryDirectory(directory) }
        try await save(a, in: database) { $0.payment = nil }
        try await database.execute(
            "CREATE TRIGGER fail BEFORE DELETE ON usd_conversion BEGIN SELECT RAISE(ABORT, 'no'); END")
        let before = try await ledger(database)
        let payment = try await database.invoice(id: b)?.payment

        await #expect(throws: (any Error).self) {
            try await save(b, in: database) { $0.payment = nil }
        }

        #expect(try await ledger(database) == before)
        #expect(try await database.invoice(id: b)?.payment == payment)
    }
}
