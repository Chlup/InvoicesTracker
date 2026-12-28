import Foundation
import Testing
@testable import InvoicesTracker

struct MonthInvoiceTests {
    /// An invoice of the client `clientID` with a line in hours for each of `hours`, or one line in pieces without any.
    private static func invoice(
        _ number: String, hours: [String] = ["176"], client clientID: Int64 = 1, status: InvoiceStatus = .issued,
        review: Bool = false
    ) -> Invoice {
        var other = InvoiceItem.fixture("1", at: 100)
        other.unit = "ks"
        let items = hours.isEmpty ? [other] : hours.map { InvoiceItem.fixture($0, at: 60_000) } + [other]
        var invoice = Invoice.fixture(
            number: number, items: items, status: status,
            review: review ? ReviewFlag(reason: "Stornováno ve Fakturoidu") : nil)
        invoice.clientID = clientID
        return invoice
    }

    private static func find(_ invoices: [Invoice]) -> MonthInvoice {
        MonthInvoice.find(in: invoices, clientID: 1)
    }

    @Test func theLinesInHoursOfAnInvoiceAreItsLinesWithAUnitOfHours() {
        let split = Self.invoice("1", hours: ["172.5", "3.5"])
        #expect(split.hourLines.map(\.quantity) == [decimal("172.5"), decimal("3.5")])
        #expect(Self.invoice("2", hours: []).hourLines.isEmpty)
    }

    @Test func aMonthWithoutInvoicesHasNone() {
        #expect(Self.find([]) == MonthInvoice.none)
    }

    @Test func anIssuedInvoiceWithHoursWinsOverADraftWithHours() {
        let draft = Self.invoice("2", status: .draft)
        let issued = Self.invoice("1", hours: ["170"])

        #expect(Self.find([draft, issued]) == .issued(newest: issued, count: 1, hours: 170, firstLineHours: 170))
    }

    @Test func twoIssuedInvoicesAreCountedAndTheirHoursAddUp() {
        let newest = Self.invoice("2", hours: ["20", "2"])
        let older = Self.invoice("1", hours: ["150", "4"])
        let withoutHours = Self.invoice("3", hours: [])

        #expect(
            Self.find([withoutHours, newest, older])
                == .issued(newest: newest, count: 2, hours: 176, firstLineHours: 170))
    }

    @Test func aDraftWithHoursIsFilledWhenNoIssuedInvoiceHasHours() {
        let draft = Self.invoice("1", hours: ["150", "4"], status: .draft)

        #expect(Self.find([draft]) == .draft(draft, hours: 154, monthHasIssued: false))
    }

    @Test func aDraftWithHoursBesideAnIssuedInvoiceWithoutThemSaysTheMonthHasOne() {
        let issued = Self.invoice("2", hours: [])
        let draft = Self.invoice("1", status: .draft)

        #expect(Self.find([issued, draft]) == .draft(draft, hours: 176, monthHasIssued: true))
    }

    @Test func theNewestOfSeveralDraftsIsUsed() {
        let newest = Self.invoice("2", hours: ["20"], status: .draft)
        let older = Self.invoice("1", hours: ["150"], status: .draft)

        #expect(Self.find([newest, older]) == .draft(newest, hours: 20, monthHasIssued: false))
    }

    @Test func anIssuedInvoiceWithoutHoursIsOpenedBeforeADraftWithoutThem() {
        let draft = Self.invoice("2", hours: [], status: .draft)
        let issued = Self.invoice("1", hours: [])

        #expect(Self.find([draft, issued]) == .withoutHours(issued))
        #expect(Self.find([draft]) == .withoutHours(draft))
    }

    @Test func anInvoiceToReviewAloneIsNamed() {
        let newest = Self.invoice("2", review: true)
        let older = Self.invoice("1", hours: [], review: true)

        #expect(Self.find([newest, older]) == .toReview(newest))
        let draft = Self.invoice("3", status: .draft, review: true)
        #expect(Self.find([draft]) == .toReview(draft))
    }

    @Test func anInvoiceToReviewIsIgnoredBesideOthers() {
        let flagged = Self.invoice("3", review: true)
        let flaggedDraft = Self.invoice("4", status: .draft, review: true)
        let withoutHours = Self.invoice("1", hours: [])
        let draft = Self.invoice("2", status: .draft)

        #expect(Self.find([flagged, flaggedDraft, withoutHours]) == .withoutHours(withoutHours))
        #expect(Self.find([flagged, flaggedDraft, draft]) == .draft(draft, hours: 176, monthHasIssued: false))
    }

    @Test func anInvoiceOfAnotherClientIsIgnored() {
        var clientless = Self.invoice("3")
        clientless.clientID = nil

        #expect(Self.find([Self.invoice("2", client: 2), clientless]) == MonthInvoice.none)
    }

    @Test func anInvoiceAgreesByItsSumOrByItsFirstLine() {
        for status in [InvoiceStatus.issued, .draft] {
            let split = Self.find([Self.invoice("1", hours: ["172.5", "3.5"], status: status)])
            #expect(split.agrees(withHours: 176))
            #expect(!split.agrees(withHours: 172))

            let extra = Self.find([Self.invoice("2", hours: ["176", "10"], status: status)])
            #expect(extra.agrees(withHours: 176))
            #expect(extra.agrees(withHours: 186))
            #expect(!extra.agrees(withHours: 180))
        }
    }

    @Test func severalIssuedInvoicesAgreeByTheirSumOrByTheirFirstLines() {
        let found = Self.find([Self.invoice("2", hours: ["20", "2"]), Self.invoice("1", hours: ["150", "4"])])

        #expect(found.agrees(withHours: 176))
        #expect(found.agrees(withHours: 170))
        #expect(!found.agrees(withHours: 154))
    }

    @Test func aMonthWithoutAnInvoiceInHoursAgreesWithNothing() {
        #expect(!MonthInvoice.none.agrees(withHours: 0))
        #expect(!MonthInvoice.withoutHours(Self.invoice("1", hours: [])).agrees(withHours: 0))
        #expect(!MonthInvoice.toReview(Self.invoice("2", review: true)).agrees(withHours: 176))
    }
}
