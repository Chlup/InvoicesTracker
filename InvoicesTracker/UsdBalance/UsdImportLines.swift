import Foundation

/// The lines of the summary of an import that name the invoices whose dollars or recorded conversions it changed
/// ("Zůstatek v USD"). The changes themselves are made as each invoice is saved (`UsdBalanceCheck`), and these lines
/// only tell of them.
nonisolated enum UsdImportLines {
    /// The line of one invoice: its number and the first of these that applies.
    ///
    /// 1. It has no payment any more.
    /// 2. Its payment can hold no dollars any more.
    /// 3. Its payment came after conversions that had taken from it. The line names their days, and says that the
    ///    dollars returned to the balance when the invoice is in it.
    /// 4. Its conversions shrank, because less was received than they took.
    /// 5. Its amount changed otherwise, which changed its dollars left or its mark.
    ///
    /// - Parameters:
    ///   - before: The trace of the invoice ahead of the import.
    ///   - after: Its trace after the import, or nil when it has no mark and no parts any more.
    ///   - invoiceAfter: The invoice as the import stored it, or nil when it is not there.
    /// - Returns: Nil when the mark, the parts and the dollars left are what they were, whatever else changed.
    static func line(before: UsdTrace, after: UsdTrace?, invoiceAfter: Invoice?) -> String? {
        if let after, after.isKept == before.isKept, after.parts == before.parts, after.leftMinor == before.leftMinor {
            return nil
        }
        let number = invoiceAfter?.number ?? before.number
        let label = number.isEmpty ? "(bez čísla)" : number
        return "\(label) — \(change(before: before, after: after, invoiceAfter: invoiceAfter))"
    }

    /// What became of an invoice whose mark, parts or dollars left are not what they were.
    private static func change(before: UsdTrace, after: UsdTrace?, invoiceAfter: Invoice?) -> String {
        guard let invoiceAfter, let payment = invoiceAfter.payment else {
            return "už nemá platbu, ze Zůstatku v USD zmizela"
        }
        guard invoiceAfter.canHoldUSD else {
            return "už není zaplacená v dolarech, ze Zůstatku v USD zmizela"
        }
        let earlier = before.parts.filter { $0.date < payment.date }
        if !earlier.isEmpty {
            let line = "platba přišla až po " + conversions(on: earlier.map(\.date))
            return after?.isKept == true ? line + ", dolary se vrátily do zůstatku" : line
        }
        if (after?.convertedMinor ?? 0) < before.convertedMinor {
            return "má nižší částku, směny na Kč se zmenšily"
        }
        return "má jinou částku, zůstatek v dolarech se přepočetl"
    }

    /// "směně z 10. 6. 2026", or "směnách z 10. 6. 2026 a 3. 7. 2026" for conversions of several days. `days` are in
    /// order, and a day is named once however many conversions it has.
    private static func conversions(on days: [CivilDate]) -> String {
        let names = Set(days).sorted().map { CzechFormat.date($0) }
        guard let last = names.last, names.count > 1 else {
            return "směně z " + names.joined()
        }
        return "směnách z " + names.dropLast().joined(separator: ", ") + " a " + last
    }
}
