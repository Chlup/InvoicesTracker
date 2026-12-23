import Foundation
import Testing
@testable import InvoicesTracker

/// Recording a conversion of dollars to crowns in its sheet and removing one, on invented payments with today
/// 20. 5. 2026: A of 10 000,00 USD paid on 2. 3. at 20,500 and B of 5 000,00 USD paid on 1. 4. at 21,000, both kept in
/// dollars. The dollar is 21,400 on 11. 5. and 21,300 on the other days, and no rate of 20. 5. is declared yet.
@Suite(.settlesBackups)
@MainActor
struct UsdConversionSheetModelTests {
    /// The app on the example, with its database and the ids of A and B.
    struct Example {
        let app: AppModel
        let database: Database
        let a: Int64
        let b: Int64

        /// The sheet as the screen opens it, once the screen has loaded.
        @MainActor
        func sheet() async throws -> UsdConversionSheetModel {
            await app.usdBalanceModel.load()
            return try #require(app.usdBalanceModel.conversionSheet())
        }

        /// The sheet with the day of the worked example and `amount` typed.
        @MainActor
        func sheet(typing amount: String) async throws -> UsdConversionSheetModel {
            let sheet = try await sheet()
            sheet.day = civilDate("2026-05-11")
            sheet.amountText = amount
            return sheet
        }

        func counts() async throws -> [Int64] {
            try await UsdBalanceRepositoryTests.counts(in: database)
        }

        /// Records a conversion of `amount` cents on 11. 5., past the sheet, and returns its id.
        @discardableResult
        @MainActor
        func record(_ amount: Int64) async throws -> Int64 {
            let recording = try await UsdBalanceRepositoryTests.record(
                amount, on: civilDate("2026-05-11"), today: app.today, in: database)
            guard case .recorded(let id) = recording else {
                Issue.record("Not recorded: \(recording)")
                return 0
            }
            return id
        }

        @MainActor
        func uncheck(_ id: Int64) async throws {
            #expect(try await database.setKeptInUSD(false, invoiceID: id, today: app.today))
        }
    }

    /// Runs `body` with the example in a folder that is removed afterwards. Without `rates` no ČNB rate is stored.
    static func withExample(rates: Bool = true, _ body: (Example) async throws -> Void) async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let app = makeAppModel(in: directory, clock: ManualClock(localNoon(2026, 5, 20)))
        try await startFresh(app)
        let database = try #require(app.database)
        if rates {
            try await database.insertCNBRates(
                dollarRows(
                    from: "2025-01-02", through: "2026-05-19", rate: "21.300", overrides: ["2026-05-11": "21.400"]))
        }
        let a = try await database.saveInvoice(UsdBalanceRepositoryTests.invoice("20260301"))
        var second = UsdBalanceRepositoryTests.invoice("20260401", minor: 500_000, paid: "2026-04-01")
        second.payment?.rate = storedRate("USD", "21.000", declaredOn: "2026-04-01")
        let b = try await database.saveInvoice(second)
        for id in [a, b] {
            #expect(try await database.setKeptInUSD(true, invoiceID: id, today: app.today))
        }
        try await body(Example(app: app, database: database, a: a, b: b))
    }

    // MARK: The sheet

    @Test func theSheetStartsAtTodayWithNothingTyped() async throws {
        try await Self.withExample { example in
            let sheet = try await example.sheet()

            #expect(sheet.day == civilDate("2026-05-20"))
            #expect(sheet.amountText.isEmpty)
            #expect(sheet.error == nil)
            #expect(sheet.rows.isEmpty)
            #expect(!sheet.canSave)
            #expect(sheet.data.difference == nil)
            #expect(sheet.data.unavailable == nil)
        }
    }

    @Test func theWorkedExampleShowsWhatIsTakenAndHowItStandsAgainstTheDaysOfReceipt() async throws {
        try await Self.withExample { example in
            let sheet = try await example.sheet(typing: "12 000")

            #expect(sheet.rows.map(\.number) == ["20260301", "20260401"])
            #expect(sheet.rows.map(\.amount) == ["10\u{00A0}000,00\u{00A0}USD", "2\u{00A0}000,00\u{00A0}USD"])
            #expect(
                sheet.rows.map(\.paidOn) == [
                    "zaplaceno 2.\u{00A0}3.\u{00A0}2026", "zaplaceno 1.\u{00A0}4.\u{00A0}2026",
                ])
            #expect(
                sheet.rows.map(\.outcome) == [
                    "nezůstane z ní nic, odškrtne se", "zůstane z ní 3\u{00A0}000,00\u{00A0}USD",
                ])
            #expect(
                sheet.data.difference
                    == UsdConversionSheetData.Difference(
                        label: "Směna 11.\u{00A0}5.\u{00A0}2026 proti dni přijetí", figure: "+9\u{00A0}800\u{00A0}Kč",
                        calculation: "256\u{00A0}800\u{00A0}Kč kurzem ČNB 21,400, při přijetí 247\u{00A0}000\u{00A0}Kč",
                        tone: .better))
            #expect(sheet.data.rest == "3\u{00A0}000,00\u{00A0}USD")
            #expect(sheet.error == nil)
            #expect(sheet.canSave)
        }
    }

    @Test(arguments: [
        ("1234,5", 123_450), ("1 234.50", 123_450), ("9\u{00A0}000,00", 900_000),
    ])
    func anAmountIsReadAsPeopleTypeIt(typed: String, minor: Int64) async throws {
        try await Self.withExample { example in
            let sheet = try await example.sheet(typing: typed)

            #expect(sheet.canSave)
            #expect(sheet.error == nil)
            #expect(sheet.draw.parts.map(\.amountMinor) == [minor])

            #expect(await sheet.save())

            let ledger = try await example.database.usdLedger(through: example.app.today)
            #expect(ledger.conversions.map(\.amountMinor) == [minor])
        }
    }

    @Test(arguments: [
        ("12,345", "Zadejte částku ve tvaru 9 000 nebo 9 000,50."),
        ("tisíc", "Zadejte částku ve tvaru 9 000 nebo 9 000,50."),
        ("12 USD", "Zadejte částku ve tvaru 9 000 nebo 9 000,50."),
        ("0", "Zadejte částku větší než nula."),
        ("-5", "Zadejte částku větší než nula."),
    ])
    func aTextThatIsNoAmountToConvertKeepsTheButtonOff(typed: String, error: String) async throws {
        try await Self.withExample { example in
            let sheet = try await example.sheet(typing: typed)

            #expect(!sheet.canSave)
            #expect(sheet.error == error)
            #expect(!sheet.data.isOver)
            #expect(sheet.rows.isEmpty)
            #expect(sheet.data.difference == nil)
            #expect(await sheet.save() == false)
            let counts1 = try await example.counts()
            #expect(counts1 == [2, 0, 0])
        }
    }

    @Test func everythingFillsInExactlyWhatIsHeld() async throws {
        try await Self.withExample { example in
            let sheet = try await example.sheet()
            #expect(sheet.data.everything == "Všechno (15\u{00A0}000,00\u{00A0}USD)")

            sheet.useEverything()

            #expect(sheet.amountText == "15\u{00A0}000,00")
            #expect(sheet.canSave)
            #expect(sheet.draw.parts.map(\.amountMinor) == [1_000_000, 500_000])
            #expect(sheet.data.rest == "0,00\u{00A0}USD")
        }
    }

    @Test func moreThanIsHeldAndADayWithoutDollarsSayWhy() async throws {
        try await Self.withExample { example in
            let sheet = try await example.sheet()

            sheet.amountText = "15000,01"

            #expect(sheet.error == "Ke dni 20.\u{00A0}5.\u{00A0}2026 máte v USD jen 15\u{00A0}000,00\u{00A0}USD.")
            #expect(sheet.data.isOver)
            #expect(!sheet.canSave)
            #expect(sheet.rows.isEmpty)

            sheet.day = civilDate("2026-02-02")

            #expect(sheet.error == "Ke dni 2.\u{00A0}2.\u{00A0}2026 v USD nic nemáte.")
            #expect(sheet.data.isOver)
            #expect(sheet.data.everything == nil)
            #expect(!sheet.canSave)

            sheet.amountText = ""

            #expect(sheet.error == nil)
            #expect(!sheet.data.isOver)
        }
    }

    @Test func theDayIsNeverAfterToday() async throws {
        try await Self.withExample { example in
            let sheet = try await example.sheet()

            sheet.day = civilDate("2026-05-21")

            #expect(sheet.day == civilDate("2026-05-20"))
        }
    }

    @Test func todayWithoutARateTakesTheNewestOneAndSaysSo() async throws {
        try await Self.withExample { example in
            let sheet = try await example.sheet()

            sheet.amountText = "1000"

            #expect(
                sheet.data.difference
                    == UsdConversionSheetData.Difference(
                        label: "Směna dnes proti dni přijetí", figure: "+800\u{00A0}Kč",
                        calculation: "≈\u{00A0}21\u{00A0}300\u{00A0}Kč kurzem ČNB ≈\u{00A0}21,300 z "
                            + "19.\u{00A0}5.\u{00A0}2026, při přijetí 20\u{00A0}500\u{00A0}Kč",
                        tone: .better))
        }
    }

    @Test func theWordsFollowHowThePaymentsTakenAreConverted() async throws {
        try await Self.withExample { example in
            var invoice = try #require(try await example.database.invoice(id: example.b))
            invoice.payment?.conversion = .uniform
            invoice.payment?.rate = storedRate("USD", "22.000", declaredOn: "2026-04-01")
            try await example.database.saveInvoice(invoice)

            let sheet = try await example.sheet(typing: "12 000")

            #expect(sheet.data.difference?.label == "Směna 11.\u{00A0}5.\u{00A0}2026 proti kurzu příjmu")
            #expect(sheet.data.difference?.calculation.hasSuffix(", jako příjem 249\u{00A0}000\u{00A0}Kč") == true)
            #expect(sheet.data.difference?.tone == .better)

            try await example.uncheck(example.a)
            let uniform = try await example.sheet(typing: "1000")

            #expect(uniform.data.difference?.label == "Směna 11.\u{00A0}5.\u{00A0}2026 proti jednotnému kurzu")
            #expect(
                uniform.data.difference?.calculation.hasSuffix(", jednotným kurzem 22\u{00A0}000\u{00A0}Kč") == true)
            #expect(uniform.data.difference?.figure == "\u{2212}600\u{00A0}Kč")
            #expect(uniform.data.difference?.tone == .worse)
        }
    }

    @Test func withoutRatesTheComparisonWaitsAndTheConversionCanStillBeRecorded() async throws {
        try await Self.withExample(rates: false) { example in
            let sheet = try await example.sheet(typing: "1000")

            #expect(sheet.data.difference == nil)
            #expect(sheet.data.unavailable == "Porovnání se ukáže, až se stáhnou kurzy ČNB.")
            #expect(sheet.rows.count == 1)
            #expect(sheet.canSave)
            #expect(await sheet.save())
        }
    }

    @Test func theSheetTakesFromAllYearsWhicheverYearTheScreenShows() async throws {
        try await Self.withExample { example in
            let older = try await example.database.saveInvoice(
                UsdBalanceRepositoryTests.invoice("20250901", paid: "2025-09-01"))
            #expect(try await example.database.setKeptInUSD(true, invoiceID: older, today: example.app.today))
            await example.app.usdBalanceModel.load()
            example.app.usdBalanceModel.selectedYear = 2026

            let sheet = try #require(example.app.usdBalanceModel.conversionSheet())
            sheet.amountText = "11 000"

            #expect(sheet.data.everything == "Všechno (25\u{00A0}000,00\u{00A0}USD)")
            #expect(sheet.rows.map(\.number) == ["20250901", "20260301"])
        }
    }

    /// The value at receipt is "≈" when it stands on the preliminary uniform rate of a year, and not when it stands on
    /// the daily rates of the days, whatever the uniform rate of the year is.
    @Test func theValueAtReceiptIsApproximateOnlyOnAPreliminaryUniformRate() async throws {
        try await Self.withExample { example in
            let uniform = UniformRate(
                year: 2026, currency: .usd, amount: 1, rate: decimal("22.000"), instruction: "", origin: .computed,
                computedMonths: 4)
            let preliminary = YearFXState(
                year: 2026, chosen: .uniform, rates: [uniform], paidCurrencies: [.usd], today: example.app.today)

            // What the sheet shows for 12 000,00 USD while 2026 has the preliminary rate.
            @MainActor func calculation() async throws -> String {
                let sheet = try await example.sheet()
                let data = UsdConversionSheetBuilder.build(
                    ledger: sheet.ledger, rates: sheet.rates, fxStates: [preliminary], day: civilDate("2026-05-11"),
                    today: example.app.today, text: "12 000")
                return try #require(data.difference).calculation
            }

            let daily = try await calculation()
            #expect(daily.hasSuffix(", při přijetí 247\u{00A0}000\u{00A0}Kč"))

            var invoice = try #require(try await example.database.invoice(id: example.b))
            invoice.payment?.conversion = .uniform
            invoice.payment?.rate = storedRate("USD", "22.000", declaredOn: "2026-04-01")
            try await example.database.saveInvoice(invoice)

            let mixed = try await calculation()
            #expect(mixed.hasSuffix(", jako příjem ≈\u{00A0}249\u{00A0}000\u{00A0}Kč"))
        }
    }

    // MARK: Saving

    @Test func savingStoresWhatWasShownTellsOfTheWriteOnceAndSaysWhatHappened() async throws {
        try await Self.withExample { example in
            example.app.screen = .usdBalance
            let sheet = try await example.sheet(typing: "12 000")
            let version = example.app.reloadKey.dataVersion

            #expect(await sheet.save())

            #expect(example.app.reloadKey.dataVersion == version + 1)
            let counts2 = try await example.counts()
            #expect(counts2 == [1, 1, 2])
            #expect(
                example.app.banner?.text == "Směna 12\u{00A0}000,00\u{00A0}USD je zapsaná. Celá je teď na Kč platba "
                    + "z faktury 20260301. Z faktury 20260401 zůstává 3\u{00A0}000,00\u{00A0}USD.")
            #expect(example.app.banner?.screen == .usdBalance)
        }
    }

    @Test func theBannerNamesEveryInvoiceThatIsInCrownsWhole() async throws {
        try await Self.withExample { example in
            let sheet = try await example.sheet()
            sheet.useEverything()

            #expect(await sheet.save())

            #expect(
                example.app.banner?.text == "Směna 15\u{00A0}000,00\u{00A0}USD je zapsaná. Celé jsou teď na Kč platby "
                    + "z faktur 20260301, 20260401.")
        }
    }

    @Test func aBalanceThatChangedMeanwhileIsShownAgainAndOnlyTheNextPressRecords() async throws {
        try await Self.withExample { example in
            let sheet = try await example.sheet(typing: "5000")
            #expect(sheet.rows.map(\.number) == ["20260301"])
            try await example.uncheck(example.a)
            let version = example.app.reloadKey.dataVersion

            #expect(await sheet.save() == false)

            #expect(sheet.failure == "Zůstatek se mezitím změnil. Zkontrolujte, z čeho se směna vezme.")
            #expect(sheet.day == civilDate("2026-05-11"))
            #expect(sheet.amountText == "5000")
            #expect(sheet.rows.map(\.number) == ["20260401"])
            let counts3 = try await example.counts()
            #expect(counts3 == [1, 0, 0])
            #expect(example.app.reloadKey.dataVersion == version)
            #expect(example.app.banner == nil)

            #expect(await sheet.save())

            #expect(sheet.failure == nil)
            let counts4 = try await example.counts()
            #expect(counts4 == [0, 1, 1])
        }
    }

    @Test func aSecondPressWhileTheWriteRunsRecordsNothingMore() async throws {
        try await Self.withExample { example in
            let sheet = try await example.sheet(typing: "1000")

            async let first = sheet.save()
            async let second = sheet.save()
            let saved = await [first, second]

            #expect(saved.filter(\.self).count == 1)
            let counts5 = try await example.counts()
            #expect(counts5 == [2, 1, 1])
            #expect(await sheet.save() == false)
            let counts6 = try await example.counts()
            #expect(counts6 == [2, 1, 1])
        }
    }

    @Test func aWriteThatFailsSaysSoAndKeepsTheSheet() async throws {
        try await Self.withExample { example in
            let sheet = try await example.sheet(typing: "1000")
            try await example.database.execute(
                "CREATE TRIGGER refuse BEFORE INSERT ON usd_conversion BEGIN SELECT RAISE(ABORT, 'refused'); END")

            #expect(await sheet.save() == false)

            #expect(sheet.failure == "Směnu se nepodařilo zapsat.")
            #expect(sheet.canSave)
            let counts7 = try await example.counts()
            #expect(counts7 == [2, 0, 0])
        }
    }

    /// A change of the day or of the amount that the person can make in the sheet.
    enum Edit: CaseIterable {
        case day, amount, everything
    }

    /// What a press said belongs to the day and the amount pressed with: it stays while they do, also when the screen
    /// behind the sheet loads again, and goes with a change of either, since other invoices are shown under it then.
    @Test(arguments: Edit.allCases)
    func whatAPressSaidGoesWithAChangeOfTheDayOrTheAmount(edit: Edit) async throws {
        try await Self.withExample { example in
            let sheet = try await example.sheet(typing: "5000")
            try await example.uncheck(example.a)
            #expect(await sheet.save() == false)

            await example.app.usdBalanceModel.load()
            sheet.day = sheet.day
            sheet.amountText = "5000"

            #expect(sheet.failure == UsdConversionSheetBuilder.changed)

            switch edit {
            case .day: sheet.day = civilDate("2026-05-12")
            case .amount: sheet.amountText = "500"
            case .everything: sheet.useEverything()
            }

            #expect(sheet.failure == nil)
        }
    }

    @Test func aSheetOfDataThatWereReplacedSavesNothing() async throws {
        try await Self.withExample { example in
            _ = try await example.app.backUpNow()
            let backup = try #require(try example.app.backups.localBackups().first)
            let sheet = try await example.sheet(typing: "1000")

            _ = try await example.app.restoreWhileOpen(from: backup.url, recoveryCode: nil)

            #expect(await sheet.save() == false)
            let database = try #require(example.app.database)
            #expect(try await UsdBalanceRepositoryTests.counts(in: database) == [2, 0, 0])
        }
    }

    // MARK: Removing

    @Test func removingSaysWhichInvoicesAreMarkedAgain() async throws {
        try await Self.withExample { example in
            let id = try await example.record(1_200_000)
            await example.app.usdBalanceModel.load()

            let summary = try #require(example.app.usdBalanceModel.removalSummary(of: id))

            #expect(summary.title == "Odebrat směnu z 11.\u{00A0}5.\u{00A0}2026?")
            #expect(summary.subtitle == "12\u{00A0}000,00\u{00A0}USD · kurz ČNB 21,400")
            #expect(summary.text == "Faktura 20260301 bude mít zase zaškrtnuté Zůstává v USD.")
            #expect(
                summary.lines.map(\.label) == ["Vrátí se k faktuře 20260301", "Vrátí se k faktuře 20260401"])
            #expect(summary.lines.map(\.amount) == ["10\u{00A0}000,00\u{00A0}USD", "2\u{00A0}000,00\u{00A0}USD"])
        }
    }

    @Test func removingNamesSeveralInvoicesThatAreMarkedAgain() async throws {
        try await Self.withExample { example in
            let id = try await example.record(1_500_000)
            await example.app.usdBalanceModel.load()

            #expect(
                example.app.usdBalanceModel.removalSummary(of: id)?.text
                    == "Faktury 20260301, 20260401 budou mít zase zaškrtnuté Zůstává v USD.")
        }
    }

    @Test func removingFromAPartlyConvertedInvoiceReturnsTheDollars() async throws {
        try await Self.withExample { example in
            example.app.screen = .usdBalance
            let id = try await example.record(100_000)
            await example.app.usdBalanceModel.load()
            let model = example.app.usdBalanceModel
            #expect(model.removalSummary(of: id)?.text == "Dolary se vrátí do zůstatku.")
            let version = example.app.reloadKey.dataVersion

            #expect(await model.remove(id))

            #expect(example.app.reloadKey.dataVersion == version + 1)
            let counts8 = try await example.counts()
            #expect(counts8 == [2, 0, 0])
            #expect(
                example.app.banner?.text == "Směna 1\u{00A0}000,00\u{00A0}USD z 11.\u{00A0}5.\u{00A0}2026 je odebraná."
                    + " Dolary jsou zpátky v zůstatku.")
        }
    }

    @Test func anInvoiceUncheckedByHandStaysSoAndTheDialogSaysItsDollarsDoNotComeBack() async throws {
        try await Self.withExample { example in
            example.app.screen = .usdBalance
            let id = try await example.record(100_000)
            try await example.uncheck(example.a)
            await example.app.usdBalanceModel.load()
            let model = example.app.usdBalanceModel

            #expect(
                model.removalSummary(of: id)?.text == "Faktura 20260301 nemá zaškrtnuté Zůstává v USD, takže se z ní "
                    + "do zůstatku nic nevrátí.")

            #expect(await model.remove(id))

            let counts9 = try await example.counts()
            #expect(counts9 == [1, 0, 0])
            #expect(try await example.database.usdHolding(ofInvoice: example.a, today: example.app.today)?.isKept
                == false)
            #expect(
                example.app.banner?.text
                    == "Směna 1\u{00A0}000,00\u{00A0}USD z 11.\u{00A0}5.\u{00A0}2026 je odebraná.")
        }
    }

    @Test func oneConversionCanTakeFromAMarkedAndAnUncheckedInvoice() async throws {
        try await Self.withExample { example in
            let id = try await example.record(1_200_000)
            try await example.uncheck(example.b)
            await example.app.usdBalanceModel.load()
            let model = example.app.usdBalanceModel

            #expect(
                model.removalSummary(of: id)?.text == "Faktura 20260301 bude mít zase zaškrtnuté Zůstává v USD. "
                    + "Faktura 20260401 nemá zaškrtnuté Zůstává v USD, takže se z ní do zůstatku nic nevrátí.")
            #expect(model.removalSummary(of: id)?.banner.hasSuffix(" Dolary jsou zpátky v zůstatku.") == true)
        }
    }

    /// The second conversion takes the rest of A and a part of B. A lower total is then saved for A, which gives it
    /// dollars again, so that both can be unchecked by hand.
    @Test func severalUncheckedInvoicesAreNamedTogether() async throws {
        try await Self.withExample { example in
            try await example.record(900_000)
            let id = try await example.record(200_000)
            let model = example.app.usdBalanceModel
            await model.load()
            #expect(model.removalSummary(of: id)?.lines.count == 2)
            var smaller = try #require(try await example.database.invoice(id: example.a))
            smaller.items = [.fixture("1", at: 1_100_000)]
            try await example.database.saveInvoice(smaller)
            try await example.uncheck(example.a)
            try await example.uncheck(example.b)
            await model.load()

            #expect(
                model.removalSummary(of: id)?.text == "Faktury 20260301, 20260401 nemají zaškrtnuté Zůstává v USD, "
                    + "takže se z nich do zůstatku nic nevrátí.")
        }
    }

    @Test func removingAConversionThatIsNotThereAnyMoreFails() async throws {
        try await Self.withExample { example in
            let id = try await example.record(100_000)
            await example.app.usdBalanceModel.load()
            #expect(try await example.database.removeUsdConversion(id: id))
            let version = example.app.reloadKey.dataVersion

            #expect(await example.app.usdBalanceModel.remove(id) == false)

            #expect(example.app.reloadKey.dataVersion == version)
            #expect(example.app.banner == nil)
        }
    }

    @Test func theDialogGoesWithTheDataAndTheModelOfOtherDataRemovesNothing() async throws {
        try await Self.withExample { example in
            let id = try await example.record(100_000)
            _ = try await example.app.backUpNow()
            let backup = try #require(try example.app.backups.localBackups().first)
            let model = example.app.usdBalanceModel
            await model.load()
            let summary = try #require(model.removalSummary(of: id))
            example.app.usdConversionRemoval = UsdConversionRemovalRequest(summary: summary, remove: { true })

            _ = try await example.app.restoreWhileOpen(from: backup.url, recoveryCode: nil)

            #expect(example.app.usdConversionRemoval == nil)
            #expect(await model.remove(id) == false)
            let database = try #require(example.app.database)
            #expect(try await UsdBalanceRepositoryTests.counts(in: database) == [2, 1, 1])

            example.app.usdConversionRemoval = UsdConversionRemovalRequest(summary: summary, remove: { true })
            example.app.lockAfterFailedChange(
                .newCode(number: 2, created: civilDate("2026-05-20"), replacedLabel: nil, replacedNumber: 1))

            #expect(example.app.usdConversionRemoval == nil)
        }
    }
}
