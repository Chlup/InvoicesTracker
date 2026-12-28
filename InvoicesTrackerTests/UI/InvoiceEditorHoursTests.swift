import Foundation
import Testing
@testable import InvoicesTracker

/// The invoice editor opened with the hours and the hourly rate of a month: a new invoice from a template or for a
/// client, a stored draft that is filled with them, and the question before an invoice being written is thrown away.
/// The data is that of `EditorFixture`, as of 17. 10. 2026.
@Suite(.settlesBackups)
@MainActor
struct InvoiceEditorHoursTests {
    /// The page is measured in the font it is set in, so the fonts are registered before any test, as the app does at
    /// its launch.
    init() {
        InvoiceFonts.register()
    }

    /// 178 hours of September 2026 at 74,00 USD.
    private let september = HoursPrefill(
        month: YearMonth(of: civilDate("2026-09-01")), hours: 178, rateMinor: 7_400, currency: .usd)

    /// 178 hours of September 2026 at 74,00 Kč.
    private let septemberInCrowns = HoursPrefill(
        month: YearMonth(of: civilDate("2026-09-01")), hours: 178, rateMinor: 7_400, currency: .czk)

    /// 178 hours of October 2026 at 740,00 Kč.
    private let october = HoursPrefill(
        month: YearMonth(of: civilDate("2026-10-01")), hours: 178, rateMinor: 74_000, currency: .czk)

    /// Stores a draft for Cetus of October 2026 with a note and the lines given.
    private func storeDraft(
        _ f: EditorFixture,
        items: [InvoiceItem] = [
            InvoiceItem(description: "Rada", quantity: decimal("1"), unit: "ks", unitPriceMinor: 50_000),
            InvoiceItem(description: "Práce", quantity: decimal("100"), unit: "hod", unitPriceMinor: 60_000),
            InvoiceItem(description: "Dozor", quantity: decimal("5"), unit: "hod", unitPriceMinor: 30_000),
        ]
    ) async throws -> Invoice {
        var draft = Invoice.fixture(number: "20261001", duzp: "2026-10-31", items: items, status: .draft)
        draft.clientID = f.cetusID
        draft.client = ClientSnapshot(client: EditorFixture.cetus)
        draft.dueDate = civilDate("2026-11-14")
        draft.note = "Poznámka"
        draft.id = try await f.database.saveInvoice(draft)
        return try await f.stored(draft.id)
    }

    /// The editor the app makes for the request that is shown.
    private func openedEditor(_ f: EditorFixture) async throws -> InvoiceEditorModel {
        await f.app.openEditor()
        return try #require(f.app.editor)
    }

    // MARK: A new invoice

    @Test func aNewInvoiceFromATemplateTakesTheHoursAndTheRateOfTheMonth() async throws {
        try await EditorFixture.with { f in
            f.app.startNewInvoice(templateID: f.dollarTemplate.id, clientID: f.bravoID, hours: september)

            let model = try await openedEditor(f)

            #expect(model.clientID == f.bravoID)
            #expect(model.items.map(\.quantityText) == ["178"])
            #expect(model.items.map(\.unitPriceText) == ["74,00"])
            #expect(model.items.map(\.unit) == ["h"])
            #expect(model.items.map(\.description) == ["Software development September 2026"])
            #expect(model.duzp == civilDate("2026-09-30"))
            #expect(model.issueDate == civilDate("2026-10-17"))
            #expect(model.number == "20260903")
            #expect(model.dueDays == 30)
            #expect(model.note == "Payment due within 30 days.")
            #expect(model.subtitle == "Ze šablony Software development · hodiny za září 2026")
            #expect(model.hasChanges == false)
        }
    }

    @Test func onlyTheFirstLineInHoursOfATemplateIsFilled() async throws {
        try await EditorFixture.with { f in
            f.app.startNewInvoice(templateID: f.crownTemplate.id, clientID: f.alfaID, hours: septemberInCrowns)

            let model = try await openedEditor(f)

            #expect(model.items.map(\.description) == ["Služby září 2026", "Hosting"])
            #expect(model.items.map(\.quantityText) == ["178", "1"])
            #expect(model.items.map(\.unit) == ["hod", "ks"])
            #expect(model.items.map(\.unitPriceText) == ["74,00", "100,00"])
            #expect(model.hasChanges == false)
        }
    }

    @Test func withoutATemplateThereIsOneLineInTheClientsUnit() async throws {
        try await EditorFixture.with { f in
            f.app.startNewInvoice(templateID: nil, clientID: f.bravoID, hours: september)
            let english = try await openedEditor(f)

            #expect(english.clientID == f.bravoID)
            #expect(english.items.map(\.unit) == ["h"])
            #expect(english.items.map(\.quantityText) == ["178"])
            #expect(english.items.map(\.unitPriceText) == ["74,00"])
            #expect(english.items.map(\.description) == [""])
            #expect(english.vatMode == .outsideCountry)
            #expect(english.dueDays == 30)
            #expect(english.duzp == civilDate("2026-09-30"))
            #expect(english.subtitle == "Prázdná faktura · hodiny za září 2026")
            #expect(english.hasChanges == false)

            f.app.startNewInvoice(templateID: nil, clientID: f.cetusID, hours: septemberInCrowns)
            let czech = try await openedEditor(f)

            #expect(czech.clientID == f.cetusID)
            #expect(czech.items.map(\.unit) == ["hod"])
            #expect(czech.items.map(\.quantityText) == ["178"])
            #expect(czech.vatMode == .domestic21)
            #expect(czech.dueDays == 14)
            #expect(czech.hasChanges == false)
        }
    }

    @Test func aTemplateDeletedMeanwhileStartsABlankInvoiceForTheClient() async throws {
        try await EditorFixture.with { f in
            f.app.startNewInvoice(templateID: f.dollarTemplate.id, clientID: f.bravoID, hours: september)
            try await f.database.deleteTemplate(id: f.dollarTemplate.id)

            let model = try await openedEditor(f)

            #expect(model.template == nil)
            #expect(model.clientID == f.bravoID)
            #expect(model.items.map(\.quantityText) == ["178"])
            #expect(model.items.map(\.unitPriceText) == ["74,00"])
            #expect(model.subtitle == "Prázdná faktura · hodiny za září 2026")
            #expect(model.hasChanges == false)
        }
    }

    @Test func anotherTemplateFromTheChooserStartsWithoutTheHours() async throws {
        try await EditorFixture.with { f in
            f.app.startNewInvoice(templateID: f.dollarTemplate.id, clientID: f.bravoID, hours: september)
            let prefilled = try await openedEditor(f)

            prefilled.chooseAnotherTemplate()
            f.app.startNewInvoice(templateID: f.dollarTemplate.id)
            let ordinary = try await openedEditor(f)

            #expect(ordinary.items.map(\.quantityText) == ["172"])
            #expect(ordinary.duzp == civilDate("2026-10-31"))
            #expect(ordinary.subtitle == "Ze šablony Software development")
        }
    }

    @Test func aTemplateThatLostItsLineInHoursStartsABlankInvoiceForTheClient() async throws {
        try await EditorFixture.with { f in
            f.app.startNewInvoice(templateID: f.dollarTemplate.id, clientID: f.bravoID, hours: september)
            var changed = f.dollarTemplate
            changed.items = [
                TemplateItem(description: "Licence", quantity: decimal("1"), unit: "ks", unitPriceMinor: 5_000)
            ]
            try await f.database.saveTemplate(changed)

            let model = try await openedEditor(f)

            #expect(model.template == nil)
            #expect(model.clientID == f.bravoID)
            #expect(model.items.map(\.quantityText) == ["178"])
            #expect(model.items.map(\.unit) == ["h"])
            #expect(model.items.map(\.unitPriceText) == ["74,00"])
            #expect(model.subtitle == "Prázdná faktura · hodiny za září 2026")
            #expect(model.hasChanges == false)

            // Without the hours of a month the template is used as it is.
            f.app.startNewInvoice(templateID: f.dollarTemplate.id)
            let ordinary = try await openedEditor(f)

            #expect(ordinary.template?.id == f.dollarTemplate.id)
            #expect(ordinary.items.map(\.unit) == ["ks"])
        }
    }

    // MARK: A rate in another currency than the invoice

    @Test func aRateInAnotherCurrencyThanTheClientNowHasIsNotWritten() async throws {
        try await EditorFixture.with { f in
            var bravo = try #require(try await f.database.client(id: f.bravoID))
            bravo.currency = .czk
            try await f.database.saveClient(bravo)

            f.app.startNewInvoice(templateID: f.dollarTemplate.id, clientID: f.bravoID, hours: september)
            let fromTemplate = try await openedEditor(f)

            #expect(fromTemplate.currency == .czk)
            #expect(fromTemplate.items.map(\.quantityText) == ["178"])
            #expect(fromTemplate.items.map(\.unitPriceText) == ["70,00"])
            #expect(fromTemplate.subtitle == "Ze šablony Software development · hodiny za září 2026")
            #expect(fromTemplate.hasChanges == false)

            f.app.startNewInvoice(templateID: nil, clientID: f.bravoID, hours: september)
            let blank = try await openedEditor(f)

            #expect(blank.items.map(\.quantityText) == ["178"])
            #expect(blank.items.map(\.unitPriceText) == [""])
        }
    }

    @Test func aDraftWhoseClientNowHasAnotherCurrencyKeepsItsPrice() async throws {
        try await EditorFixture.with { f in
            let draft = try await storeDraft(f)
            var cetus = try #require(try await f.database.client(id: f.cetusID))
            cetus.currency = .eur
            try await f.database.saveClient(cetus)

            f.app.fillDraft(draft.id, hours: october)
            let model = try await openedEditor(f)

            #expect(model.currency == .eur)
            #expect(model.items.map(\.quantityText) == ["1", "178", "5"])
            #expect(model.items.map(\.unitPriceText) == ["500,00", "600,00", "300,00"])
            #expect(model.hasChanges)
            #expect(model.subtitle == "Koncept · hodiny za říjen 2026")
        }
    }

    @Test func aRateIsNotWrittenForTheClientThatStandsInForADeletedOne() async throws {
        try await EditorFixture.with { f in
            f.app.startNewInvoice(templateID: f.dollarTemplate.id, clientID: f.bravoID, hours: september)
            try await deleteClientRow(f.bravoID, in: f.database)

            let model = try await openedEditor(f)

            #expect(model.clientID == f.alfaID)
            #expect(model.currency == .czk)
            #expect(model.items.map(\.quantityText) == ["178"])
            #expect(model.items.map(\.unitPriceText) == [""])
        }
    }

    // MARK: A stored draft

    @Test func aFilledDraftKeepsItsOtherLinesAndCountsAsChanged() async throws {
        try await EditorFixture.with { f in
            let draft = try await storeDraft(f)
            f.app.screen = .overview

            f.app.fillDraft(draft.id, hours: october)
            let model = try await openedEditor(f)

            #expect(f.app.screen == .invoices)
            #expect(model.items.map(\.description) == ["Rada", "Práce", "Dozor"])
            #expect(model.items.map(\.quantityText) == ["1", "178", "5"])
            #expect(model.items.map(\.unit) == ["ks", "hod", "hod"])
            #expect(model.items.map(\.unitPriceText) == ["500,00", "740,00", "300,00"])
            #expect(model.number == "20261001")
            #expect(model.duzp == civilDate("2026-10-31"))
            #expect(model.note == "Poznámka")
            #expect(model.hasChanges)
            #expect(model.subtitle == "Koncept · hodiny za říjen 2026")
            // The page and the totals are those of the filled lines.
            #expect(model.document?.invoice.items.map(\.quantity) == [1, 178, 5].map { Decimal($0) })
            #expect(try await f.stored(draft.id) == draft)

            try await model.saveDraft()

            #expect(try await f.stored(draft.id).items[1].quantity == decimal("178"))
            #expect(try await f.stored(draft.id).items[1].unitPriceMinor == 74_000)
        }
    }

    @Test func fillingWhatTheDraftAlreadyHasIsNoChange() async throws {
        try await EditorFixture.with { f in
            let draft = try await storeDraft(
                f,
                items: [
                    InvoiceItem(description: "Práce", quantity: decimal("178"), unit: "hod", unitPriceMinor: 74_000)
                ])

            f.app.fillDraft(draft.id, hours: october)
            let model = try await openedEditor(f)

            #expect(model.hasChanges == false)
            #expect(model.subtitle == "Koncept · hodiny za říjen 2026")
        }
    }

    @Test func loadingAgainDoesNotPutTheHoursOverWhatWasTyped() async throws {
        try await EditorFixture.with { f in
            let draft = try await storeDraft(f)
            f.app.fillDraft(draft.id, hours: october)
            let filled = try await openedEditor(f)
            filled.items[1].quantityText = "10"

            await filled.load()

            #expect(filled.items[1].quantityText == "10")

            f.app.editorRequest = nil
            f.app.startNewInvoice(templateID: nil, clientID: f.cetusID, hours: septemberInCrowns)
            let new = try await openedEditor(f)
            new.items[0].quantityText = "10"

            await new.load()

            #expect(new.items.map(\.quantityText) == ["10"])
        }
    }

    @Test func anInvoiceIssuedMeanwhileIsNotFilled() async throws {
        try await EditorFixture.with { f in
            let issued = try await f.storeIssuedDollarInvoice()
            f.app.fillDraft(issued.id, hours: september)
            let ofIssued = try await openedEditor(f)

            #expect(ofIssued.items.map(\.quantityText) == ["100"])
            #expect(ofIssued.items.map(\.unitPriceText) == ["70,00"])
            #expect(ofIssued.hasChanges == false)
            #expect(ofIssued.subtitle == "Vystavená faktura")

            let draft = try await storeDraft(
                f, items: [InvoiceItem(description: "Rada", quantity: 1, unit: "ks", unitPriceMinor: 50_000)])
            f.app.fillDraft(draft.id, hours: october)
            let withoutHours = try await openedEditor(f)

            #expect(withoutHours.items.map(\.quantityText) == ["1"])
            #expect(withoutHours.items.map(\.unitPriceText) == ["500,00"])
            #expect(withoutHours.hasChanges == false)
            #expect(withoutHours.subtitle == "Koncept")

            f.app.editorRequest = nil
            try await f.database.deleteInvoice(id: draft.id)
            f.app.fillDraft(draft.id, hours: october)
            await f.app.openEditor()

            #expect(f.app.editor == nil)
            #expect(f.app.editorProblem == "Faktura mezitím byla smazána.")
        }
    }

    // MARK: An invoice being written

    @Test func anInvoiceBeingWrittenIsAskedAboutFirst() async throws {
        try await EditorFixture.with { f in
            let draft = try await storeDraft(f)
            f.app.startNewInvoice(templateID: nil)
            let written = try await openedEditor(f)
            written.note = "Typed note"

            f.app.screen = .overview
            f.app.startNewInvoice(templateID: f.dollarTemplate.id, clientID: f.bravoID, hours: september)

            #expect(
                f.app.pendingDiscard
                    == .newInvoice(templateID: f.dollarTemplate.id, clientID: f.bravoID, hours: september))
            f.app.cancelDiscard()
            #expect(f.app.editor === written)
            #expect(f.app.editorRequest == .new(templateID: nil))

            f.app.fillDraft(draft.id, hours: october)

            #expect(f.app.pendingDiscard == .fillDraft(draft.id, hours: october))
            f.app.cancelDiscard()
            #expect(f.app.editor === written)
            #expect(written.note == "Typed note")

            f.app.screen = .overview
            f.app.startNewInvoice(templateID: f.dollarTemplate.id, clientID: f.bravoID, hours: september)
            f.app.confirmDiscard()

            #expect(f.app.screen == .invoices)
            let new = try await openedEditor(f)
            #expect(new.items.map(\.quantityText) == ["178"])

            new.note = "Typed again"
            f.app.screen = .overview
            f.app.fillDraft(draft.id, hours: october)
            f.app.confirmDiscard()

            #expect(f.app.screen == .invoices)
            let filled = try await openedEditor(f)
            #expect(filled.editing?.id == draft.id)
            #expect(filled.items[1].quantityText == "178")
        }
    }

    @Test func fillingTheDraftThatIsAlreadyOpenOpensItAnew() async throws {
        try await EditorFixture.with { f in
            let draft = try await storeDraft(f)
            f.app.editorRequest = .edit(draft.id)
            let untouched = try await openedEditor(f)

            f.app.fillDraft(draft.id, hours: october)
            let filled = try await openedEditor(f)

            #expect(filled !== untouched)
            #expect(filled.items[1].quantityText == "178")

            // Closing it goes back to the detail of the draft.
            f.app.closeEditor()
            #expect(f.app.pendingDetailInvoiceID == draft.id)
        }
    }
}
