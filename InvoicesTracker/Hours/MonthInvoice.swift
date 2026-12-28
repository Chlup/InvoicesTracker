import Foundation

/// What the invoices of a month say about its hours: which one of them, if any, belongs to them. An invoice marked to
/// be reviewed counts only when there is no other one.
nonisolated enum MonthInvoice: Hashable, Sendable {
    /// The month has no invoice.
    case none

    /// Issued invoices with a line in hours: the newest of them, how many there are, the hours of all their lines in
    /// hours and the hours of the first such line of each.
    case issued(newest: Invoice, count: Int, hours: Decimal, firstLineHours: Decimal)

    /// The newest draft with a line in hours, the hours of its lines in hours, and whether the month has an issued
    /// invoice without any.
    case draft(Invoice, hours: Decimal, monthHasIssued: Bool)

    /// The newest issued invoice, or else draft, when none has a line in hours.
    case withoutHours(Invoice)

    /// The newest invoice marked to be reviewed, when the month has no other one.
    case toReview(Invoice)

    /// What `invoices`, those with a DUZP in the month, newest first, say for the client `clientID`.
    static func find(in invoices: [Invoice], clientID: Int64) -> MonthInvoice {
        let ofClient = invoices.filter { $0.clientID == clientID }
        let counted = ofClient.filter { $0.review == nil }
        let issued = counted.filter { $0.status == .issued }
        let drafts = counted.filter { $0.status == .draft }

        let issuedInHours = issued.filter { !$0.hourLines.isEmpty }
        if let newest = issuedInHours.first {
            return .issued(
                newest: newest, count: issuedInHours.count, hours: hours(of: issuedInHours.flatMap(\.hourLines)),
                firstLineHours: hours(of: issuedInHours.compactMap(\.hourLines.first))
            )
        }
        if let draft = drafts.first(where: { !$0.hourLines.isEmpty }) {
            return .draft(draft, hours: hours(of: draft.hourLines), monthHasIssued: !issued.isEmpty)
        }
        if let invoice = issued.first ?? drafts.first {
            return .withoutHours(invoice)
        }
        if let invoice = ofClient.first {
            return .toReview(invoice)
        }
        return .none
    }

    /// Whether the invoiced hours are `billable`: by the sum of the lines in hours, or by the first such lines alone,
    /// because a further one may bill something else than the month's hours. False without an invoice in hours.
    func agrees(withHours billable: Int) -> Bool {
        let billable = Decimal(billable)
        switch self {
        case .issued(_, _, let hours, let firstLineHours):
            return hours == billable || firstLineHours == billable
        case .draft(let invoice, let hours, _):
            return hours == billable || invoice.hourLines.first?.quantity == billable
        case .none, .withoutHours, .toReview:
            return false
        }
    }

    /// The sum of the quantities of `lines`.
    private static func hours(of lines: [InvoiceItem]) -> Decimal {
        lines.reduce(0) { $0 + $1.quantity }
    }
}
