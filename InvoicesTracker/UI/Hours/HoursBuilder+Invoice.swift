import Foundation

/// The part of the builder that says what can be done with the invoices of the month.
nonisolated extension HoursBuilder {
    /// The buttons and the text for the invoices of the client of `choice`, which is nil without a client. A new
    /// invoice can be created whatever the month already has, and takes all the hours of the month, also those that are
    /// on another invoice. Creating and filling are disabled at no hours and without a rate, which the text then says.
    static func invoiceAction(
        _ choice: WorkPayChoice?, summary: WorkMonthSummary, input: HoursInput
    ) -> HoursData.InvoiceAction {
        guard let choice else {
            return HoursData.InvoiceAction(
                buttons: [button(.create, enabled: false)], text: EditorText.noClients, textIsAttention: false)
        }
        let month = input.source.month
        let hours = summary.billableHours
        let client = choice.selected.client

        let reason: String? =
            if hours <= 0 {
                HoursText.noHours
            } else if choice.rateMinor == nil {
                HoursText.noRate
            } else {
                nil
            }
        let prefill = choice.rateMinor.flatMap { rate in
            hours > 0 ? HoursPrefill(month: month, hours: hours, rateMinor: rate, currency: client.currency) : nil
        }
        let enabled = reason == nil

        var action = HoursData.InvoiceAction(buttons: [], prefill: prefill, text: "", textIsAttention: false)
        let found = MonthInvoice.find(in: input.source.invoices, clientID: client.id)
        switch found {
        case .none:
            action.buttons = [button(.create, enabled: enabled)]
            action.text =
                reason
                ?? "Otevře se nová faktura s počtem hodin, sazbou a DUZP " + CzechFormat.date(month.lastDay) + "."

        case .issued(let invoice, let count, let invoiced, _):
            action.buttons = [button(.open), button(.createAnother, enabled: enabled)]
            action.show(invoice)
            let status = invoice.displayStatus(asOf: input.today)
            action.pill = HoursData.StatusPill(text: status.label(asOf: input.today), tone: status.pillTone)
            let comparison = comparison(
                invoice: invoice, count: count, invoiced: invoiced, found: found, summary: summary)
            action.text = saying(comparison.text, reason)
            action.textIsAttention = comparison.isAttention

        case .draft(let invoice, let invoiced):
            action.buttons = [button(.fillDraft, enabled: enabled), button(.createAnother, enabled: enabled)]
            action.show(invoice)
            let start = "Koncept \(invoice.number) za tento měsíc má "
            action.text =
                reason
                ?? (found.agrees(withHours: hours)
                    ? start + "stejně hodin."
                    : start + HoursText.hours(invoiced) + ". Hodiny a sazba se přepíšou, zbytek zůstane.")

        case .withoutHours(let invoice):
            let isDraft = invoice.status == .draft
            action.buttons = [
                button(.open, title: isDraft ? HoursText.openDraft : HoursText.openInvoice),
                button(.createAnother, enabled: enabled),
            ]
            action.show(invoice)
            let subject = (isDraft ? "Koncept " : "Faktura ") + invoice.number
            action.text = saying(subject + " za tento měsíc nemá řádek s hodinami.", reason)

        case .toReview(let invoice):
            action.buttons = [button(.open), button(.createAnother, enabled: enabled)]
            action.show(invoice)
            action.text = saying("Faktura \(invoice.number) za tento měsíc je ke kontrole.", reason)
        }
        return action
    }

    /// `text`, followed by `reason`, why no invoice can be created, when there is one.
    private static func saying(_ text: String, _ reason: String?) -> String {
        [text, reason].compactMap { $0 }.joined(separator: " ")
    }

    /// The button of `kind`, with the title of its kind unless `title` says otherwise. A new invoice of an empty month
    /// and the filling of a draft are the primary ones.
    private static func button(
        _ kind: HoursData.InvoiceAction.Kind, title: String? = nil, enabled: Bool = true
    ) -> HoursData.InvoiceButton {
        let (standard, isPrimary) =
            switch kind {
            case .create: (HoursText.createInvoice, true)
            case .fillDraft: (HoursText.fillDraft, true)
            case .createAnother: (HoursText.createAnotherInvoice, false)
            case .open: (HoursText.openInvoice, false)
            }
        return HoursData.InvoiceButton(kind: kind, title: title ?? standard, isEnabled: enabled, isPrimary: isPrimary)
    }

    /// What the issued invoices of the month, `count` of them with `invoiced` hours and `newest` the first, say beside
    /// the hours of the month. In a month with nothing entered, neither a deviation nor further hours, they only say
    /// their hours, so that old months carry no warning.
    private static func comparison(
        invoice newest: Invoice, count: Int, invoiced: Decimal, found: MonthInvoice, summary: WorkMonthSummary
    ) -> (text: String, isAttention: Bool) {
        let billable = summary.billableHours
        let several = CzechCount.counted(
            count, one: "faktuře", few: "fakturách", many: "fakturách", separator: CzechFormat.noBreakSpace)
        let subject = count == 1 ? "Na faktuře \(newest.number)" : "Na \(several) za tento měsíc"
        let says = subject + " je " + HoursText.hours(invoiced)
        guard summary.hasEntries else {
            return (says + ".", false)
        }
        if found.agrees(withHours: billable) {
            let text =
                count == 1
                ? "Faktura \(newest.number) má stejně hodin jako tady."
                : subject + " je " + HoursText.hours(billable) + ", stejně jako tady."
            return (text, false)
        }
        let difference = invoiced - Decimal(billable)
        let direction = difference > 0 ? " víc" : " méně"
        return (says + ", to je o " + HoursText.hours(abs(difference)) + direction + " než tady.", true)
    }
}

private nonisolated extension HoursData.InvoiceAction {
    /// Makes `invoice` the one the buttons open and fill.
    mutating func show(_ invoice: Invoice) {
        invoiceID = invoice.id
        invoiceIssueYear = invoice.issueDate.year
    }
}
