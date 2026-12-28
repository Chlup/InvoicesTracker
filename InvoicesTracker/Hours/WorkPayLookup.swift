import Foundation

/// An entry of the menu of whose hours they are: a template with a line in hours, or a client without a template.
nonisolated struct WorkPayOption: Hashable, Sendable, Identifiable {
    /// What tells the entries apart: the template, or the client of an entry without one.
    nonisolated enum ID: Hashable, Sendable {
        case template(Int64)
        case client(Int64)
    }

    /// The client the hours are billed to, which is the template's own when there is a template.
    var client: Client

    /// The template the invoice starts from, or nil for the client without one.
    var template: InvoiceTemplate?

    /// The template of the entry, or the client of an entry without one, by which the menu tells and chooses it.
    var id: ID {
        template.map { ID.template($0.id) } ?? ID.client(client.id)
    }

    /// The price of the first line in hours of the template, in minor units. Nil without a template and for a price of
    /// zero or less, which is no rate.
    var templateRateMinor: Int64? {
        guard let price = template?.firstHourLine?.unitPriceMinor, price > 0 else { return nil }
        return price
    }
}

/// Whose hours and at which rate a month has.
nonisolated struct WorkPayChoice: Hashable, Sendable {
    /// The entries of the menu: the templates with a line in hours, then the clients without such a template. The
    /// client of a stored choice without a template is among them also when it has such a template.
    var options: [WorkPayOption]

    /// The entry that holds in the month. It is one of `options`.
    var selected: WorkPayOption

    /// The price of an hour in minor units of the currency of the client. Nil when it is not entered, or was stored in
    /// another currency than the client has now.
    var rateMinor: Int64?

    /// The month of the stored row the choice comes from, or nil for the default of a month without one.
    var since: YearMonth?
}

/// Finds the template and the hourly rate that hold in a month.
nonisolated enum WorkPayLookup {
    /// The choice of `month`: the newest row of `pay` in it or before it. Without one it is the first template with a
    /// line in hours at the price of that line, and without such a template the first client with no rate. A row whose
    /// template was deleted or has no line in hours any more keeps its client and rate. `templates` and `clients` are
    /// listed in the order given. Returns nil when there is no client.
    static func choice(
        for month: YearMonth, pay: [WorkPay], templates: [InvoiceTemplate], clients: [Client]
    ) -> WorkPayChoice? {
        let clientsByID = Dictionary(clients.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let templateOptions = templates.compactMap { template -> WorkPayOption? in
            guard template.firstHourLine != nil, let client = clientsByID[template.clientID] else { return nil }
            return WorkPayOption(client: client, template: template)
        }
        let row = pay.filter { $0.month <= month }.max { $0.month < $1.month }
        let storedTemplate = row.flatMap { row in templateOptions.first { $0.template?.id == row.templateID } }
        let storedClient = storedTemplate == nil ? row.flatMap { clientsByID[$0.clientID] } : nil

        let clientsWithTemplate = Set(templateOptions.map { $0.client.id })
        let listed = clients.filter { !clientsWithTemplate.contains($0.id) || $0.id == storedClient?.id }
        let options = templateOptions + listed.map { WorkPayOption(client: $0, template: nil) }

        let stored = storedTemplate ?? storedClient.map { WorkPayOption(client: $0, template: nil) }
        guard let row, let stored else {
            return options.first.map {
                WorkPayChoice(options: options, selected: $0, rateMinor: $0.templateRateMinor, since: nil)
            }
        }
        let rate = row.currency == stored.client.currency ? row.rateMinor : nil
        return WorkPayChoice(options: options, selected: stored, rateMinor: rate, since: row.month)
    }
}
