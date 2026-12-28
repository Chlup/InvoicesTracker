import Foundation
import Testing
@testable import InvoicesTracker

struct WorkPayLookupTests {
    private static let alfa = Client(id: 1, name: "Alfa", currency: .czk)
    private static let beta = Client(id: 2, name: "Beta", currency: .eur)
    private static let gama = Client(id: 3, name: "Gama")
    private static let clients = [alfa, beta, gama]

    /// A template of one line in `unit` for `price` minor units, for the client `clientID`.
    private static func template(
        _ id: Int64, client clientID: Int64, unit: String = "hod", price: Int64 = 115_000
    ) -> InvoiceTemplate {
        InvoiceTemplate(
            id: id, name: "Šablona \(id)", clientID: clientID,
            items: [TemplateItem(description: "Vývoj", quantity: 1, unit: unit, unitPriceMinor: price)],
            vatMode: .domestic21, dueDays: 14
        )
    }

    private static func pay(
        _ month: String, client clientID: Int64 = 2, template templateID: Int64? = 10,
        currency: CurrencyCode = .eur, rate: Int64? = 7_400
    ) -> WorkPay {
        WorkPay(
            month: YearMonth(iso: month)!, clientID: clientID, templateID: templateID, currency: currency,
            rateMinor: rate
        )
    }

    private static func choice(
        _ month: String, pay: [WorkPay] = [], templates: [InvoiceTemplate], clients: [Client] = clients
    ) -> WorkPayChoice? {
        WorkPayLookup.choice(for: YearMonth(iso: month)!, pay: pay, templates: templates, clients: clients)
    }

    @Test func aUnitOfHoursIsKnownInItsForms() {
        for unit in ["h", "hod", "hod.", "hodina", "hodiny", "hodin", "hr", "hrs", "hour", "hours", " H ", "HOD."] {
            #expect(HourLines.isHourUnit(unit), "\(unit)")
        }
        for unit in ["", "den", "ks", "měs.", "hosting"] {
            #expect(!HourLines.isHourUnit(unit), "\(unit)")
        }
    }

    @Test func theFirstLineOfATemplateInHoursIsTheOneThatCounts() {
        var template = Self.template(10, client: 2, unit: "měs.", price: 500)
        #expect(template.firstHourLine == nil)
        template.items += [
            TemplateItem(description: "Vývoj", quantity: 1, unit: "h", unitPriceMinor: 7_400),
            TemplateItem(description: "Pohotovost", quantity: 1, unit: "hod", unitPriceMinor: 100),
        ]
        #expect(template.firstHourLine?.unitPriceMinor == 7_400)
    }

    @Test func theMenuHasTheHourlyTemplatesThenTheClientsWithoutOne() throws {
        let templates = [
            Self.template(10, client: 2), Self.template(11, client: 1, unit: "měs."), Self.template(12, client: 2),
        ]
        let choice = try #require(Self.choice("2026-10", templates: templates))

        #expect(choice.options.map(\.id) == [.template(10), .template(12), .client(1), .client(3)])
        #expect(choice.options.map(\.client) == [Self.beta, Self.beta, Self.alfa, Self.gama])
        #expect(choice.options.map(\.template?.id) == [10, 12, nil, nil])
        #expect(choice.options.map(\.templateRateMinor) == [115_000, 115_000, nil, nil])
    }

    @Test func withoutAStoredChoiceTheFirstHourlyTemplateHoldsWithItsPrice() throws {
        let templates = [Self.template(9, client: 1, unit: "ks"), Self.template(10, client: 2)]
        let choice = try #require(Self.choice("2026-10", templates: templates))

        #expect(choice.selected.id == .template(10))
        #expect(choice.selected.client == Self.beta)
        #expect(choice.rateMinor == 115_000)
        #expect(choice.since == nil)
    }

    @Test func aTemplatePriceOfZeroIsNoRate() throws {
        for price: Int64 in [0, -100] {
            let choice = try #require(Self.choice("2026-10", templates: [Self.template(10, client: 2, price: price)]))

            #expect(choice.selected.id == .template(10))
            #expect(choice.selected.templateRateMinor == nil)
            #expect(choice.rateMinor == nil)
        }
    }

    @Test func withoutTemplatesTheFirstClientHoldsWithoutARate() throws {
        let choice = try #require(Self.choice("2026-10", templates: []))

        #expect(choice.options.map(\.id) == [.client(1), .client(2), .client(3)])
        #expect(choice.selected.id == .client(1))
        #expect(choice.rateMinor == nil)
        #expect(choice.since == nil)
    }

    @Test func withoutClientsThereIsNoChoice() {
        #expect(Self.choice("2026-10", templates: [], clients: []) == nil)
        #expect(Self.choice("2026-10", pay: [Self.pay("2026-01")], templates: [], clients: []) == nil)
    }

    @Test func theNewestRowInTheMonthOrBeforeHolds() throws {
        let templates = [Self.template(10, client: 2, price: 9_000)]
        let pay = [Self.pay("2026-06", rate: 7_400), Self.pay("2026-01", rate: 115_000)]
        let expected: [(month: String, rate: Int64, since: String?)] = [
            ("2025-12", 9_000, nil), ("2026-01", 115_000, "2026-01"), ("2026-05", 115_000, "2026-01"),
            ("2026-06", 7_400, "2026-06"), ("2026-10", 7_400, "2026-06"),
        ]

        for row in expected {
            let choice = try #require(Self.choice(row.month, pay: pay, templates: templates))
            #expect(choice.rateMinor == row.rate, "\(row.month)")
            #expect(choice.since == row.since.flatMap { YearMonth(iso: $0) }, "\(row.month)")
        }
    }

    @Test func anEmptiedRateStaysEmptyAndDoesNotTakeThePriceOfTheTemplate() throws {
        let choice = try #require(Self.choice(
            "2026-10", pay: [Self.pay("2026-06", rate: nil)], templates: [Self.template(10, client: 2)]))

        #expect(choice.selected.id == .template(10))
        #expect(choice.rateMinor == nil)
        #expect(choice.since == YearMonth(iso: "2026-06"))
    }

    @Test func aDeletedTemplateLeavesItsClientAndTheRate() throws {
        let templates = [Self.template(12, client: 2)]
        // The database clears the template of a row when the template is deleted, and a row can also still name it.
        for templateID: Int64? in [nil, 10] {
            let choice = try #require(Self.choice(
                "2026-10", pay: [Self.pay("2026-06", template: templateID)], templates: templates))

            #expect(choice.selected.id == .client(2))
            #expect(choice.selected.template == nil)
            #expect(choice.options.map(\.id) == [.template(12), .client(1), .client(2), .client(3)])
            #expect(choice.options.contains(choice.selected))
            #expect(choice.rateMinor == 7_400)
            #expect(choice.since == YearMonth(iso: "2026-06"))
        }
    }

    @Test func aTemplateThatLostItsHourLineLeavesItsClientAndTheRate() throws {
        let templates = [Self.template(10, client: 2, unit: "měs."), Self.template(12, client: 2)]
        let choice = try #require(Self.choice("2026-10", pay: [Self.pay("2026-06")], templates: templates))

        #expect(choice.selected.id == .client(2))
        #expect(choice.options.map(\.id) == [.template(12), .client(1), .client(2), .client(3)])
        #expect(choice.rateMinor == 7_400)
    }

    @Test func theClientOfATemplateIsTheTemplatesOwn() throws {
        let choice = try #require(Self.choice(
            "2026-10", pay: [Self.pay("2026-06", client: 1)], templates: [Self.template(10, client: 2)]))

        #expect(choice.selected.id == .template(10))
        #expect(choice.selected.client == Self.beta)
        #expect(choice.rateMinor == 7_400)
    }

    @Test func aRateInAnotherCurrencyCountsAsNotEntered() throws {
        let usd = CurrencyCode("USD")!
        let choice = try #require(Self.choice(
            "2026-10", pay: [Self.pay("2026-06", currency: usd)], templates: [Self.template(10, client: 2)]))

        #expect(choice.selected.id == .template(10))
        #expect(choice.rateMinor == nil)
        #expect(choice.since == YearMonth(iso: "2026-06"))
    }
}
