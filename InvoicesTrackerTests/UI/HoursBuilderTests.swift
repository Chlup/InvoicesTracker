import Foundation
import Testing
@testable import InvoicesTracker

/// The texts of Hodiny. The sample is October 2026 (22 working days, 176 hours) with overtime of 8 hours and 6 hours
/// not worked, so 178 hours, a dollar template at 70,00 and the rate 21,359 Kč/USD, seen on 17 October 2026.
struct HoursBuilderTests {
    private static let today = civilDate("2026-10-17")
    private static let october = YearMonth(year: 2026, month: 10)!
    private static let deviations = [
        civilDate("2026-10-01"): 2, civilDate("2026-10-07"): -4, civilDate("2026-10-09"): 1,
        civilDate("2026-10-10"): 3, civilDate("2026-10-13"): 2, civilDate("2026-10-15"): -2,
    ]
    private static let bravo = Client(id: 1, name: "Bravo Labs Inc.", currency: .usd, vatMode: .outsideCountry)
    private static let alfa = Client(id: 2, name: "Alfa Systems s.r.o.")

    private static func template(
        _ id: Int64, name: String = "Software development", client: Int64 = 1, price: Int64 = 7_000,
        vatMode: VatMode = .outsideCountry
    ) -> InvoiceTemplate {
        InvoiceTemplate(
            id: id, name: name, clientID: client,
            items: [TemplateItem(description: "Vývoj", quantity: 1, unit: "h", unitPriceMinor: price)],
            vatMode: vatMode, dueDays: 14)
    }

    private static func pay(
        _ month: String, rate: Int64? = 7_000, currency: CurrencyCode = .usd, client: Int64 = 1, template: Int64? = 10
    ) -> WorkPay {
        WorkPay(
            month: YearMonth(iso: month)!, clientID: client, templateID: template, currency: currency, rateMinor: rate)
    }

    private static func source(
        month: YearMonth = october, deviations: [CivilDate: Int]? = nil, extraHours: Int = 0, pay: [WorkPay] = [],
        templates: [InvoiceTemplate] = [template(10)], clients: [Client] = [bravo, alfa], invoices: [Invoice] = [],
        crownRates: [CurrencyCode: ExchangeRate] = [
            .usd: ExchangeRate(currency: .usd, amount: 1, rate: decimal("21.359"))
        ]
    ) -> HoursSource {
        HoursSource(
            month: month, deviations: deviations ?? self.deviations, extraHours: extraHours, yearsWithHours: [2026],
            pay: pay, templates: templates, clients: clients, invoices: invoices,
            fxState: YearFXState(
                year: month.year, chosen: .cnbDaily, rates: [], paidCurrencies: [], today: today),
            crownRates: crownRates)
    }

    private static func build(
        _ source: HoursSource = source(), today: CivilDate = today, selected: String? = nil,
        typedDeviation: String? = nil, typedExtraHours: String? = nil, typedRate: String? = nil,
        rateIsRefused: Bool = false, saveFailed: Bool = false
    ) -> HoursData {
        HoursBuilder.build(
            HoursInput(
                today: today, source: source, selectedDay: selected.map { civilDate($0) },
                typedDeviation: typedDeviation, typedExtraHours: typedExtraHours, typedRate: typedRate,
                rateIsRefused: rateIsRefused, saveFailed: saveFailed))
    }

    /// An invoice of Bravo with a line in hours for each of `hours`, or one line in pieces without any.
    private static func invoice(
        _ number: String, id: Int64 = 5, hours: [String] = ["176"], status: InvoiceStatus = .issued,
        review: Bool = false, issued: String = "2026-10-31", dueDate: String = "2026-11-14", payment: Payment? = nil
    ) -> Invoice {
        var other = InvoiceItem.fixture("1", at: 100)
        other.unit = "ks"
        var invoice = Invoice.fixture(
            number: number, currency: .usd, issued: issued, duzp: "2026-10-31", dueDate: dueDate,
            items: hours.isEmpty ? [other] : hours.map { InvoiceItem.fixture($0, at: 7_000) }, status: status,
            review: review ? ReviewFlag(reason: "Stornováno") : nil, payment: payment)
        invoice.id = id
        invoice.clientID = 1
        return invoice
    }

    private static func action(
        _ invoices: [Invoice], deviations: [CivilDate: Int]? = nil, pay: [WorkPay] = [],
        templates: [InvoiceTemplate] = [template(10)]
    ) -> HoursData.InvoiceAction {
        build(source(deviations: deviations, pay: pay, templates: templates, invoices: invoices)).invoice
    }

    private static func button(
        _ kind: HoursData.InvoiceAction.Kind, _ title: String, enabled: Bool = true, primary: Bool = false
    ) -> HoursData.InvoiceButton {
        HoursData.InvoiceButton(kind: kind, title: title, isEnabled: enabled, isPrimary: primary)
    }

    private static let prefill = HoursPrefill(month: october, hours: 178, rateMinor: 7_000, currency: .usd)

    // MARK: The months and the result

    @Test func theTwelveMonthsAreReadWithTheirYear() {
        let row = HoursBuilder.monthRow(selected: Self.october, today: Self.today)

        #expect(row.months.map(\.value) == Array(1...12))
        #expect(
            row.months.map(\.title)
                == ["led", "úno", "bře", "dub", "kvě", "čvn", "čvc", "srp", "zář", "říj", "lis", "pro"])
        #expect(
            row.months.map(\.accessibilityLabel)
                == [
                    "Leden 2026", "Únor 2026", "Březen 2026", "Duben 2026", "Květen 2026", "Červen 2026",
                    "Červenec 2026", "Srpen 2026", "Září 2026", "Říjen 2026", "Listopad 2026", "Prosinec 2026",
                ])
        #expect(row.selected == 10)
        #expect(HoursText.returnToCurrentMonth == "Zpět na tento měsíc")
    }

    @Test func theReturnIsOfferedInEveryMonthButTheCurrentOne() {
        for (year, month) in [(2026, 9), (2026, 11), (2025, 10)] {
            let selected = YearMonth(year: year, month: month)!
            #expect(HoursBuilder.monthRow(selected: selected, today: Self.today).offersReturn, "\(year)-\(month)")
        }
        #expect(!HoursBuilder.monthRow(selected: Self.october, today: Self.today).offersReturn)
    }

    @Test func theKeyFigureIsTheHoursToBill() {
        let figure = Self.build().figure

        #expect(figure.eyebrow == "K fakturaci za říjen 2026")
        #expect(figure.figure == "178\u{00A0}h")
        #expect(figure.share == nil)
    }

    @Test func theSentenceSaysWhetherTheMonthIsPastCurrentOrToCome() {
        #expect(
            Self.build(today: civilDate("2026-11-01")).figure.sentence
                == "Pracovní doba měsíce s přesčasy a bez hodin, které jste neodpracovali.")
        #expect(
            Self.build().figure.sentence
                == "Pracovní dny, které teprve přijdou, se počítají po 8\u{00A0}h, takže se číslo do konce měsíce "
                + "ještě může změnit.")
        #expect(
            Self.build(today: civilDate("2026-09-30")).figure.sentence
                == "Měsíc teprve přijde, proto se počítá plná pracovní doba a odchylky, které už máte zapsané.")
    }

    @Test func theTilesSumUpTheWorkingTimeTheOvertimeAndTheMissingHours() {
        #expect(
            Self.build().tiles == [
                FigureTileData(
                    label: "Pracovní doba", figure: "176\u{00A0}h",
                    note: "22\u{00A0}pracovních dnů × 8\u{00A0}h"),
                FigureTileData(label: "Přesčasy", figure: "+8\u{00A0}h", note: "4\u{00A0}dny", tone: .positive),
                FigureTileData(
                    label: "Neodpracováno", figure: "\u{2212}6\u{00A0}h", note: "2\u{00A0}dny", tone: .attention),
            ])
    }

    @Test func withoutDeviationsTheTilesOfTheOvertimeAndOfTheMissingHoursAreMuted() {
        let tiles = Self.build(Self.source(deviations: [:])).tiles

        #expect(tiles[1] == FigureTileData(label: "Přesčasy", figure: "0\u{00A0}h", note: "žádné", tone: .muted))
        #expect(tiles[2] == FigureTileData(label: "Neodpracováno", figure: "0\u{00A0}h", note: "nic", tone: .muted))
    }

    @Test func theDaysAreCountedInTheirCzechForms() {
        let one = Self.build(Self.source(deviations: [civilDate("2026-10-07"): 2])).tiles
        #expect(one[1].note == "1\u{00A0}den")

        let five = Dictionary(uniqueKeysWithValues: (5...9).map { (civilDate("2026-10-0\($0)"), -1) })
        #expect(Self.build(Self.source(deviations: five)).tiles[2].note == "5\u{00A0}dnů")
    }

    // MARK: The pay

    @Test func thePayIsTheHoursAtTheRateWithAnEstimateInCrowns() {
        let pay = Self.build().pay

        #expect(pay.heading == "Odměna za říjen 2026")
        #expect(pay.amountName == "Odměna za měsíc")
        #expect(pay.isEnabled)
        // The button of the menu and the menu itself are read by this one name.
        #expect(HoursText.templateLabel == "Šablona faktury")
        #expect(pay.amount == "12\u{00A0}460,00\u{00A0}USD")
        #expect(pay.amountNote == "≈ 266\u{00A0}133\u{00A0}Kč")
        #expect(pay.rateText == "70,00")
        #expect(pay.rateUnit == "USD/h")
        #expect(pay.rateError == nil)
    }

    @Test func withoutARateOfTheCurrencyThereAreNoCrowns() {
        let pay = Self.build(Self.source(crownRates: [:])).pay

        #expect(pay.amount == "12\u{00A0}460,00\u{00A0}USD")
        #expect(pay.amountNote == nil)
    }

    @Test func crownsWithVATAreWithoutItAndCrownsWithoutVATSayNothing() {
        func pay(_ vatMode: VatMode) -> HoursData.Pay {
            Self.build(
                Self.source(
                    templates: [Self.template(10, client: 2, price: 115_000, vatMode: vatMode)], clients: [Self.alfa])
            ).pay
        }

        #expect(pay(.domestic21).amount == "204\u{00A0}700,00\u{00A0}Kč")
        #expect(pay(.domestic21).amountNote == "bez DPH")
        #expect(pay(.domestic21).rateUnit == "Kč/h")
        #expect(pay(.domestic21).rateText == "1\u{00A0}150,00")
        #expect(pay(.none).amountNote == nil)
    }

    @Test func withoutATemplateTheVATOfTheClientDecides() {
        let pay = Self.build(
            Self.source(
                pay: [Self.pay("2026-10", currency: .czk, client: 2, template: nil)], templates: [],
                clients: [Self.alfa])
        ).pay

        #expect(pay.amountNote == "bez DPH")
    }

    @Test func withoutARateTheAmountAsksForOne() {
        let pay = Self.build(Self.source(pay: [Self.pay("2026-10", rate: nil)])).pay

        #expect(pay.amount == "—")
        #expect(pay.amountNote == "zadejte sazbu")
        #expect(pay.rateText == "")
        #expect(HoursText.ratePlaceholder == "0,00")
    }

    @Test func theTypedRateIsShownAsTyped() {
        #expect(Self.build(typedRate: "7").pay.rateText == "7")
        #expect(Self.build(typedRate: "").pay.rateText == "")
    }

    @Test func theNoteUnderTheRateSaysFromWhenItHolds() {
        #expect(
            Self.build(Self.source(pay: [Self.pay("2026-06")])).pay.rateNote
                == "Bravo Labs Inc. · platí od června 2026. Když sazbu změníte, dřívější měsíce zůstanou, jak jsou.")
        #expect(
            Self.build().pay.rateNote
                == "Bravo Labs Inc. Když sazbu změníte, dřívější měsíce zůstanou, jak jsou.")
        let other = Self.build(
            Self.source(templates: [Self.template(10, client: 2)], clients: [Client(id: 2, name: "Alfa Systems")]))
        #expect(other.pay.rateNote == "Alfa Systems. Když sazbu změníte, dřívější měsíce zůstanou, jak jsou.")
    }

    @Test func theMenuListsTheTemplatesAndTheClientsWithoutOne() {
        let picker = Self.build(
            Self.source(templates: [Self.template(10), Self.template(11, name: "Konzultace", price: 0)])
        ).pay.picker

        #expect(picker.title == "Software development")
        #expect(
            picker.options == [
                HoursData.PayOption(
                    id: .template(10), title: "Software development",
                    subtitle: "Bravo Labs Inc. · 70,00\u{00A0}USD/h", isSelected: true),
                HoursData.PayOption(
                    id: .template(11), title: "Konzultace", subtitle: "Bravo Labs Inc.", isSelected: false),
                HoursData.PayOption(
                    id: .client(2), title: "Alfa Systems s.r.o. (bez šablony)", subtitle: "Alfa Systems s.r.o.",
                    isSelected: false),
            ])
    }

    @Test func withoutClientsTheMenuAndTheRateAreDisabledAndTheButtonSaysWhy() {
        let data = Self.build(Self.source(templates: [], clients: []))

        #expect(!data.pay.isEnabled)
        #expect(data.pay.picker == HoursData.Picker(title: "Žádná šablona", options: []))
        #expect(data.pay.amount == "—")
        #expect(data.pay.amountNote == nil)
        #expect(data.pay.rateText == "")
        #expect(data.pay.rateUnit == "")
        #expect(data.pay.rateNote == "")
        #expect(data.invoice.buttons == [Self.button(.create, "Vytvořit fakturu", enabled: false, primary: true)])
        #expect(data.invoice.text == EditorText.noClients)
        #expect(data.invoice.prefill == nil)
        #expect(data.figure.figure == "178\u{00A0}h")
    }

    // MARK: The invoice of the month

    @Test func aMonthWithoutAnInvoiceOffersANewOne() {
        let action = Self.action([])

        #expect(action.buttons == [Self.button(.create, "Vytvořit fakturu", primary: true)])
        #expect(
            action.text
                == "Otevře se nová faktura s počtem hodin, sazbou a DUZP 31.\u{00A0}10.\u{00A0}2026.")
        #expect(!action.textIsAttention)
        #expect(action.pill == nil)
        #expect(action.invoiceID == nil)
        #expect(action.invoiceIssueYear == nil)
        #expect(action.prefill == Self.prefill)
    }

    /// The new invoice takes all the hours of the month, also those the issued one has.
    @Test func anIssuedInvoiceIsOpenedWithItsHoursComparedOrLeftForANewOne() {
        let action = Self.action([Self.invoice("20261001", hours: ["172.5"])])

        #expect(
            action.buttons == [
                Self.button(.open, "Otevřít fakturu"), Self.button(.createAnother, "Vytvořit novou fakturu"),
            ])
        #expect(
            action.text
                == "Na faktuře 20261001 je 172,5\u{00A0}h, to je o 5,5\u{00A0}h méně než tady.")
        #expect(action.textIsAttention)
        #expect(action.pill == HoursData.StatusPill(text: "Čeká na platbu", tone: .waiting))
        #expect(action.invoiceID == 5)
        #expect(action.invoiceIssueYear == 2026)
        #expect(action.prefill == Self.prefill)
    }

    @Test func thePillIsTheStatusOfTheInvoiceAsOfToday() {
        let paid = Self.invoice("1", payment: Payment.fixture(on: "2025-12-20", conversion: .cnbDaily))
        let late = Self.invoice("2", issued: "2026-10-01", dueDate: "2026-10-15")

        let paidLabel = "Uhrazená 20.\u{00A0}12.\u{00A0}2025"
        #expect(Self.action([paid]).pill == HoursData.StatusPill(text: paidLabel, tone: .paid))
        #expect(Self.action([late]).pill == HoursData.StatusPill(text: "Po splatnosti", tone: .overdue))
    }

    @Test func anIssuedInvoiceWithTheSameHoursSaysSo() {
        let action = Self.action([Self.invoice("1", hours: ["178"])])

        #expect(action.text == "Faktura 1 má stejně hodin jako tady.")
        #expect(!action.textIsAttention)
    }

    @Test func anUntouchedMonthOnlySaysHowManyHoursTheInvoiceHas() {
        for hours in ["172.5", "176"] {
            let action = Self.action([Self.invoice("1", hours: [hours])], deviations: [:])

            #expect(
                action.text
                    == "Na faktuře 1 je \(hours.replacingOccurrences(of: ".", with: ","))\u{00A0}h.")
            #expect(!action.textIsAttention)
        }
    }

    @Test func severalIssuedInvoicesAreAddedUpAndTheNewestIsOpened() {
        let action = Self.action([
            Self.invoice("2", id: 8, hours: ["30"]), Self.invoice("1", id: 7, hours: ["150"]),
        ])

        #expect(action.invoiceID == 8)
        #expect(
            action.text
                == "Na 2\u{00A0}fakturách za tento měsíc je 180\u{00A0}h, to je o 2\u{00A0}h víc než tady.")
        #expect(action.textIsAttention)
    }

    @Test func severalIssuedInvoicesThatAgreeSayTheHoursOfTheMonth() {
        for hours in [["20", "158"], ["30", "148"]] {
            let action = Self.action([Self.invoice("2", hours: [hours[0]]), Self.invoice("1", hours: [hours[1]])])

            #expect(action.text == "Na 2\u{00A0}fakturách za tento měsíc je 178\u{00A0}h, stejně jako tady.")
            #expect(!action.textIsAttention)
        }
        // The first lines in hours agree, whatever the further lines add.
        let extra = Self.action([Self.invoice("2", hours: ["20", "10"]), Self.invoice("1", hours: ["158"])])
        #expect(extra.text == "Na 2\u{00A0}fakturách za tento měsíc je 178\u{00A0}h, stejně jako tady.")
    }

    @Test func aDraftIsFilledOrLeftForANewInvoice() {
        let action = Self.action([Self.invoice("3", id: 9, hours: ["172"], status: .draft)])

        #expect(
            action.buttons == [
                Self.button(.fillDraft, "Doplnit do konceptu", primary: true),
                Self.button(.createAnother, "Vytvořit novou fakturu"),
            ])
        #expect(
            action.text
                == "Koncept 3 za tento měsíc má 172\u{00A0}h. Hodiny a sazba se přepíšou, zbytek zůstane.")
        #expect(!action.textIsAttention)
        #expect(action.pill == nil)
        #expect(action.invoiceID == 9)
        #expect(action.invoiceIssueYear == 2026)
        #expect(action.prefill == Self.prefill)
    }

    @Test func aDraftWithTheSameHoursSaysSo() {
        let action = Self.action([Self.invoice("3", hours: ["178"], status: .draft)])

        #expect(action.text == "Koncept 3 za tento měsíc má stejně hodin.")
    }

    @Test func aDraftBesideAnIssuedInvoiceWithoutHoursIsFilledOrLeftForANewInvoice() {
        let action = Self.action([
            Self.invoice("2", id: 8, hours: []), Self.invoice("3", id: 9, status: .draft),
        ])

        #expect(
            action.buttons == [
                Self.button(.fillDraft, "Doplnit do konceptu", primary: true),
                Self.button(.createAnother, "Vytvořit novou fakturu"),
            ])
        #expect(action.invoiceID == 9)
    }

    @Test func anInvoiceWithoutALineInHoursIsOpenedOrLeftForANewOne() {
        let action = Self.action([Self.invoice("4", hours: [])])

        #expect(
            action.buttons == [
                Self.button(.open, "Otevřít fakturu"), Self.button(.createAnother, "Vytvořit novou fakturu"),
            ])
        #expect(action.text == "Faktura 4 za tento měsíc nemá řádek s hodinami.")
        #expect(action.prefill == Self.prefill)
        #expect(!action.textIsAttention)
        #expect(action.pill == nil)
        #expect(action.invoiceID == 5)
        #expect(action.invoiceIssueYear == 2026)
    }

    @Test func aDraftWithoutALineInHoursIsOpenedOrLeftForANewInvoice() {
        let action = Self.action([Self.invoice("4", hours: [], status: .draft)])

        #expect(
            action.buttons == [
                Self.button(.open, "Otevřít koncept"), Self.button(.createAnother, "Vytvořit novou fakturu"),
            ])
        #expect(action.text == "Koncept 4 za tento měsíc nemá řádek s hodinami.")
    }

    @Test func anInvoiceToReviewIsOpenedAndDoesNotStandInTheWayOfANewOne() {
        let action = Self.action([Self.invoice("6", review: true)])

        #expect(
            action.buttons == [
                Self.button(.open, "Otevřít fakturu"), Self.button(.createAnother, "Vytvořit novou fakturu"),
            ])
        #expect(action.text == "Faktura 6 za tento měsíc je ke kontrole.")
        #expect(action.pill == nil)
        #expect(action.invoiceID == 5)
    }

    @Test func nothingIsBilledForAMonthOfNoHours() {
        let none = Dictionary(
            uniqueKeysWithValues: Self.october.days.filter { $0.weekday <= 5 }.map { ($0, -8) })

        let new = Self.action([], deviations: none)
        #expect(new.buttons == [Self.button(.create, "Vytvořit fakturu", enabled: false, primary: true)])
        #expect(new.text == "Není co fakturovat, měsíc má 0\u{00A0}h.")
        #expect(new.prefill == nil)

        // The hours are said before the rate.
        let neither = Self.action([], deviations: none, pay: [Self.pay("2026-10", rate: nil)])
        #expect(neither.text == "Není co fakturovat, měsíc má 0\u{00A0}h.")

        let issued = Self.action([Self.invoice("1", hours: ["8"])], deviations: none)
        #expect(
            issued.buttons == [
                Self.button(.open, "Otevřít fakturu"),
                Self.button(.createAnother, "Vytvořit novou fakturu", enabled: false),
            ])
        #expect(
            issued.text
                == "Na faktuře 1 je 8\u{00A0}h, to je o 8\u{00A0}h víc než tady. "
                    + "Není co fakturovat, měsíc má 0\u{00A0}h.")
    }

    @Test func nothingIsBilledWithoutARate() {
        let pay = [Self.pay("2026-10", rate: nil)]

        let new = Self.action([], pay: pay)
        #expect(new.buttons == [Self.button(.create, "Vytvořit fakturu", enabled: false, primary: true)])
        #expect(new.text == "Nejdřív zadejte hodinovou sazbu.")
        #expect(new.prefill == nil)

        let draft = Self.action([Self.invoice("3", hours: ["172"], status: .draft)], pay: pay)
        #expect(
            draft.buttons == [
                Self.button(.fillDraft, "Doplnit do konceptu", enabled: false, primary: true),
                Self.button(.createAnother, "Vytvořit novou fakturu", enabled: false),
            ])
        #expect(draft.text == "Nejdřív zadejte hodinovou sazbu.")
        #expect(draft.prefill == nil)

        let review = Self.action([Self.invoice("6", review: true)], pay: pay)
        #expect(
            review.buttons == [
                Self.button(.open, "Otevřít fakturu"),
                Self.button(.createAnother, "Vytvořit novou fakturu", enabled: false),
            ])
        #expect(review.text == "Faktura 6 za tento měsíc je ke kontrole. Nejdřív zadejte hodinovou sazbu.")
        #expect(review.prefill == nil)

        let issued = Self.action([Self.invoice("1", hours: ["172.5"])], pay: pay)
        #expect(
            issued.buttons == [
                Self.button(.open, "Otevřít fakturu"),
                Self.button(.createAnother, "Vytvořit novou fakturu", enabled: false),
            ])
        #expect(
            issued.text
                == "Na faktuře 1 je 172,5\u{00A0}h, to je o 5,5\u{00A0}h méně než tady. "
                    + "Nejdřív zadejte hodinovou sazbu.")
        #expect(issued.prefill == nil)

        let withoutHours = Self.action([Self.invoice("4", hours: [])], pay: pay)
        #expect(
            withoutHours.buttons == [
                Self.button(.open, "Otevřít fakturu"),
                Self.button(.createAnother, "Vytvořit novou fakturu", enabled: false),
            ])
        #expect(
            withoutHours.text == "Faktura 4 za tento měsíc nemá řádek s hodinami. Nejdřív zadejte hodinovou sazbu.")
    }

    // MARK: The calendar

    @Test func theMonthStartsUnderItsDayOfTheWeek() {
        func calendar(_ month: Int) -> HoursData.Calendar {
            Self.build(Self.source(month: YearMonth(year: 2026, month: month)!, deviations: [:])).calendar
        }

        #expect(calendar(10).leadingBlanks == 3)
        #expect(calendar(11).leadingBlanks == 6)
        #expect(calendar(8).leadingBlanks == 5)
        #expect(calendar(8).days.map(\.number) == (1...31).map(String.init))
        #expect(calendar(8).days.last?.day == civilDate("2026-08-31"))
    }

    @Test func theCalendarHasAHeadingAHintAndTheDaysOfTheWeek() {
        let calendar = Self.build().calendar

        #expect(calendar.heading == "Říjen 2026")
        #expect(calendar.hint == "Klikněte na den a zapište přesčas, nebo hodiny, které jste neodpracovali.")
        #expect(calendar.weekdays == ["Po", "Út", "St", "Čt", "Pá", "So", "Ne"])
        #expect(calendar.days.count == 31)
    }

    @Test func todayAndHolidaysAreTagged() {
        let days = Self.build().calendar.days
        #expect(days[16].tag == "dnes")
        #expect(days[16].tagIsToday)
        #expect(days[27].tag == "svátek")
        #expect(!days[27].tagIsToday)
        #expect(days[27].help == "Vznik Československa")
        #expect(days[0].tag == nil)
        #expect(days[0].help == nil)

        // Today wins over the holiday.
        let holiday = Self.build(today: civilDate("2026-10-28")).calendar.days[27]
        #expect(holiday.tag == "dnes")
        #expect(holiday.help == "Vznik Československa")
    }

    @Test func aDayShowsItsHoursAndItsDeviation() {
        let days = Self.build(selected: "2026-10-07").calendar.days

        #expect(days[0].hours == "10\u{00A0}h")
        #expect(days[0].deviation == HoursData.DayDeviation(text: "+2", isOvertime: true))
        #expect(days[6].hours == "4\u{00A0}h")
        #expect(days[6].deviation == HoursData.DayDeviation(text: "\u{2212}4", isOvertime: false))
        #expect(days[6].isSelected)
        #expect(!days[5].isSelected)
        #expect(days[5].deviation == nil)
        #expect(days[5].isWorkingDay)
        // A weekend shows hours only with a deviation.
        #expect(days[9].hours == "3\u{00A0}h")
        #expect(!days[9].isWorkingDay)
        #expect(days[10].hours == nil)
    }

    @Test func aDayIsReadWithItsDateAndItsHours() {
        let days = Self.build().calendar.days

        #expect(
            days[6].accessibilityLabel
                == "středa 7.\u{00A0}října, odpracováno 4\u{00A0}h, neodpracováno 4\u{00A0}h")
        #expect(days[0].accessibilityLabel.hasSuffix(", odpracováno 10\u{00A0}h, přesčas 2\u{00A0}h"))
        #expect(days[16].accessibilityLabel == "sobota 17.\u{00A0}října, dnes, odpracováno 0\u{00A0}h")
        #expect(
            days[27].accessibilityLabel
                == "středa 28.\u{00A0}října, svátek Vznik Československa, odpracováno 8\u{00A0}h")
    }

    // MARK: The day

    @Test func thereIsNoDetailWithoutASelectedDayOfTheMonth() {
        #expect(Self.build().day == nil)
        #expect(Self.build(selected: "2026-11-02").day == nil)
    }

    @Test func theDetailOfADayHasItsTitleHoursAndContext() throws {
        let day = try #require(Self.build(selected: "2026-10-07").day)

        #expect(day.day == civilDate("2026-10-07"))
        #expect(day.title == "Středa 7.\u{00A0}10.\u{00A0}2026")
        #expect(day.hours == "4\u{00A0}h")
        #expect(day.context == "pracovní doba 8\u{00A0}h")
        #expect(day.fieldLabel == "Přesčas (+) nebo neodpracováno (\u{2212})")
        #expect(day.fieldText == "\u{2212}4")
    }

    @Test func theContextNamesTheHoliday() throws {
        #expect(
            Self.build(selected: "2026-10-28").day?.context
                == "pracovní doba 8\u{00A0}h · svátek: Vznik Československa")
        let weekend = Self.build(
            Self.source(month: YearMonth(year: 2026, month: 12)!, deviations: [:]), selected: "2026-12-26")
        #expect(weekend.day?.context == "víkend, bez pracovní doby · svátek: 2. svátek vánoční")
        #expect(Self.build(selected: "2026-10-10").day?.context == "víkend, bez pracovní doby")
        #expect(Self.build(selected: "2026-10-10").day?.fieldLabel == "Přesčas o víkendu")
    }

    @Test func thePillSaysWhatKindOfDayItIs() {
        func pill(_ day: String, _ deviation: Int) -> HoursData.StatusPill? {
            Self.build(Self.source(deviations: [civilDate(day): deviation]), selected: day).day?.pill
        }

        #expect(pill("2026-10-07", 2) == HoursData.StatusPill(text: "Přesčas", tone: .paid))
        #expect(pill("2026-10-10", 2) == HoursData.StatusPill(text: "Přesčas", tone: .paid))
        #expect(pill("2026-10-07", -8) == HoursData.StatusPill(text: "Volno", tone: .review))
        #expect(pill("2026-10-07", -4) == HoursData.StatusPill(text: "Kratší den", tone: .review))
        #expect(pill("2026-10-07", 0) == HoursData.StatusPill(text: "Běžný den", tone: .neutral))
        #expect(pill("2026-10-10", 0) == HoursData.StatusPill(text: "Víkend", tone: .neutral))
    }

    @Test func aWorkingDayHasItsQuickChoices() throws {
        let day = try #require(Self.build(selected: "2026-10-07").day)

        #expect(
            day.quickChoices.map(\.title) == ["Volno", "Půl dne", "Celý den 8\u{00A0}h", "+1\u{00A0}h", "+2\u{00A0}h"])
        #expect(day.quickChoices.map(\.hours) == [-8, -4, 0, 1, 2])
        #expect(day.quickChoices.map(\.isSelected) == [false, true, false, false, false])
    }

    @Test func aWeekendHasItsQuickChoices() throws {
        let day = try #require(Self.build(selected: "2026-10-11").day)

        #expect(day.quickChoices.map(\.title) == ["Bez práce", "+2\u{00A0}h", "+4\u{00A0}h", "+8\u{00A0}h"])
        #expect(day.quickChoices.map(\.hours) == [0, 2, 4, 8])
        #expect(day.quickChoices.map(\.isSelected) == [true, false, false, false])
    }

    @Test func theHintSaysHowToTypeAndCorrectsWhatWasTyped() {
        func hint(_ selected: String, _ typed: String?) -> (String?, Bool?) {
            let day = Self.build(selected: selected, typedDeviation: typed).day
            return (day?.hint, day?.hintIsAttention)
        }

        #expect(
            hint("2026-10-07", nil)
                == ("Když odpracujete jen 4\u{00A0}hodiny, zapište \u{2212}4.", false))
        #expect(hint("2026-10-10", nil) == ("Zapište, kolik hodin jste odpracovali.", false))
        #expect(
            hint("2026-10-07", "99")
                == ("Víc než +16\u{00A0}h zapsat nejde, den má 24\u{00A0}hodin.", true))
        #expect(hint("2026-10-07", "-9") == ("Víc než 8\u{00A0}h odečíst nejde.", true))
        #expect(hint("2026-10-10", "-1") == ("O víkendu není co odečíst.", true))
        #expect(
            hint("2026-10-01", "2,5")
                == ("Zapisují se jen celé hodiny, počítá se +2\u{00A0}h.", true))
        #expect(hint("2026-10-07", "abc").1 == false)
    }

    @Test func theFieldShowsWhatIsTyped() {
        #expect(Self.build(selected: "2026-10-07", typedDeviation: "\u{2212}").day?.fieldText == "\u{2212}")
        #expect(Self.build(selected: "2026-10-01").day?.fieldText == "+2")
        #expect(Self.build(selected: "2026-10-06").day?.fieldText == "0")
    }

    @Test func theEndsOfTheRangeDisableTheSteppers() {
        func ends(_ day: String, _ deviation: Int) -> [Bool]? {
            let detail = Self.build(Self.source(deviations: [civilDate(day): deviation]), selected: day).day
            return detail.map { [$0.canSubtract, $0.canAdd] }
        }

        #expect(ends("2026-10-07", -8) == [false, true])
        #expect(ends("2026-10-07", 16) == [true, false])
        #expect(ends("2026-10-07", 0) == [true, true])
        #expect(ends("2026-10-10", 0) == [false, true])
        #expect(ends("2026-10-10", 24) == [true, false])
    }

    @Test func theTextOfADeviationIsReadAsWholeHoursWithinTheDay() {
        let wednesday = civilDate("2026-10-07")
        let saturday = civilDate("2026-10-10")
        func read(_ text: String, on day: CivilDate) -> TypedHours? {
            HoursBuilder.deviation(from: text, on: day)
        }

        #expect(read("+2", on: wednesday) == TypedHours(hours: 2))
        #expect(read("-4", on: wednesday) == TypedHours(hours: -4))
        #expect(read("\u{2212}4", on: wednesday) == TypedHours(hours: -4))
        #expect(read(" 3 ", on: wednesday) == TypedHours(hours: 3))
        #expect(read("1,5", on: wednesday) == TypedHours(hours: 1, problem: .fraction))
        #expect(read("1.5", on: wednesday) == TypedHours(hours: 1, problem: .fraction))
        #expect(read("\u{2212}3,5", on: wednesday) == TypedHours(hours: -3, problem: .fraction))
        #expect(read("99", on: wednesday) == TypedHours(hours: 16, problem: .tooMany))
        #expect(read("-9", on: wednesday) == TypedHours(hours: -8, problem: .tooFew))
        #expect(read("-1", on: saturday) == TypedHours(hours: 0, problem: .tooFew))
        #expect(read("25", on: saturday) == TypedHours(hours: 24, problem: .tooMany))
        for text in ["", "abc", "\u{2212}", "+", "+-2", "-+2", "2h"] {
            #expect(read(text, on: wednesday) == nil, "\(text)")
        }
    }

    // MARK: The further hours

    @Test func theFurtherHoursHaveTheirFieldStepsAndHint() {
        func extra(_ hours: Int) -> HoursData.ExtraHours {
            Self.build(Self.source(extraHours: hours)).extraHours
        }
        func expected(_ text: String, canSubtract: Bool, canAdd: Bool) -> HoursData.ExtraHours {
            HoursData.ExtraHours(
                label: "Další hodiny", fieldText: text, canSubtract: canSubtract, canAdd: canAdd,
                hint: "nepatří k žádnému dni", hintIsAttention: false)
        }

        #expect(extra(0) == expected("0", canSubtract: false, canAdd: true))
        #expect(extra(6) == expected("6", canSubtract: true, canAdd: true))
        #expect(extra(999) == expected("999", canSubtract: true, canAdd: false))
        #expect(HoursText.subtractExtraHour == "Ubrat hodinu z dalších hodin")
        #expect(HoursText.addExtraHour == "Přidat hodinu k dalším hodinám")
    }

    @Test(
        arguments: [
            ("12", "nepatří k žádnému dni", false),
            ("12,", "nepatří k žádnému dni", false),
            ("12,5", "Zapisují se jen celé hodiny, počítá se 12\u{00A0}h.", true),
            ("+3", "nepatří k žádnému dni", false),
            ("-4", "Odečíst hodiny jde jen u jednotlivých dnů.", true),
            ("\u{2212}4", "Odečíst hodiny jde jen u jednotlivých dnů.", true),
            ("1000", "Víc než 999\u{00A0}h zapsat nejde.", true),
            ("abc", "nepatří k žádnému dni", false),
            ("", "nepatří k žádnému dni", false),
        ])
    func theTypedFurtherHoursAreShownAsTypedAndCorrected(typed: String, hint: String, isAttention: Bool) {
        // The hours that count are already those of the month.
        let extra = Self.build(Self.source(extraHours: 12), typedExtraHours: typed).extraHours

        #expect(extra.fieldText == typed)
        #expect(extra.hint == hint)
        #expect(extra.hintIsAttention == isAttention)
    }

    @Test func theTypedFurtherHoursAreReadAsWholeHoursFromNoneTo999() {
        func read(_ text: String) -> TypedHours? {
            HoursBuilder.extraHours(from: text)
        }

        #expect(read("12") == TypedHours(hours: 12))
        #expect(read("12,5") == TypedHours(hours: 12, problem: .fraction))
        #expect(read("+3") == TypedHours(hours: 3))
        #expect(read("-4") == TypedHours(hours: 0, problem: .tooFew))
        #expect(read("\u{2212}4") == TypedHours(hours: 0, problem: .tooFew))
        #expect(read("999") == TypedHours(hours: 999))
        #expect(read("1000") == TypedHours(hours: 999, problem: .tooMany))
        for text in ["12,", "abc", ""] {
            #expect(read(text) == nil, "\(text)")
        }
    }

    @Test func theFurtherHoursCountInTheFigureThePayAndThePrefill() {
        let data = Self.build(Self.source(extraHours: 6))

        #expect(data.figure.figure == "184\u{00A0}h")
        #expect(data.pay.amount == "12\u{00A0}880,00\u{00A0}USD")
        #expect(data.invoice.prefill == HoursPrefill(month: Self.october, hours: 184, rateMinor: 7_000, currency: .usd))
        #expect(data.tiles == Self.build().tiles)
    }

    @Test(arguments: ["2026-11-01", "2026-10-17", "2026-09-30"])
    func theSentenceAddsThatTheFurtherHoursAreInTheSum(today: String) throws {
        let without = try #require(Self.build(today: civilDate(today)).figure.sentence)
        let summed = Self.build(Self.source(extraHours: 1), today: civilDate(today)).figure.sentence

        #expect(!without.contains("další hodiny"))
        #expect(summed == without + " V součtu jsou i další hodiny, které nepatří k žádnému dni.")
    }

    @Test func furtherHoursAloneTurnTheComparisonOfAPastMonthOrange() {
        let invoices = [Self.invoice("1", hours: ["176"])]
        let today = civilDate("2026-11-15")
        let untouched = Self.build(Self.source(deviations: [:], invoices: invoices), today: today).invoice
        let extra = Self.build(Self.source(deviations: [:], extraHours: 2, invoices: invoices), today: today).invoice

        #expect(untouched.text == "Na faktuře 1 je 176\u{00A0}h.")
        #expect(!untouched.textIsAttention)
        #expect(extra.text == "Na faktuře 1 je 176\u{00A0}h, to je o 2\u{00A0}h méně než tady.")
        #expect(extra.textIsAttention)
    }

    @Test func theFurtherHoursAreNotInTheListOfDeviations() {
        #expect(Self.build(Self.source(extraHours: 6)).deviations == Self.build().deviations)
        #expect(
            Self.build(Self.source(deviations: [:], extraHours: 6)).deviations
                == Self.build(Self.source(deviations: [:])).deviations)
    }

    // MARK: The list and the rest of the page

    @Test func theListHasARowForEveryDayWithADeviation() {
        let list = Self.build(selected: "2026-10-07").deviations

        #expect(list.count == "6\u{00A0}dnů")
        #expect(list.emptyText == nil)
        #expect(list.rows.map(\.day) == Self.deviations.keys.sorted())
        #expect(
            list.rows[1]
                == HoursData.DeviationRow(
                    day: civilDate("2026-10-07"), dayText: "st 7.\u{00A0}10.", kind: "kratší den",
                    hoursText: "\u{2212}4\u{00A0}h", isOvertime: false, isSelected: true))
        #expect(list.rows[0].kind == "přesčas")
        #expect(list.rows[0].hoursText == "+2\u{00A0}h")
        #expect(list.rows[3].kind == "práce o víkendu")
    }

    @Test func aDayNotWorkedAtAllIsADayOff() {
        let list = Self.build(Self.source(deviations: [civilDate("2026-10-07"): -8])).deviations

        #expect(list.rows.map(\.kind) == ["volno"])
        #expect(list.count == "1\u{00A0}den")
    }

    @Test func aMonthWithoutDeviationsSaysSo() {
        let list = Self.build(Self.source(deviations: [:])).deviations

        #expect(list.rows.isEmpty)
        #expect(list.count == nil)
        #expect(list.emptyText == "V tomto měsíci nic zapsaného není, každý pracovní den má 8\u{00A0}h.")
    }

    @Test func theFailuresAndTheNoteOfThePageAreSaid() {
        #expect(
            Self.build(rateIsRefused: true).pay.rateError
                == "Zadejte sazbu větší než 0, například 1\u{00A0}150 nebo 1\u{00A0}150,50.")
        #expect(Self.build().saveFailure == nil)
        #expect(Self.build(saveFailed: true).saveFailure == "Hodiny se nepodařilo uložit.")
        #expect(
            Self.build().note
                == "Pracovní doba je počet pracovních dnů od pondělí do pátku krát 8\u{00A0}h. Svátky se neodečítají: "
                + "když v ně nepracujete, zapište u nich celý den volna. Hodiny i sazba se ukládají hned.")
    }
}
