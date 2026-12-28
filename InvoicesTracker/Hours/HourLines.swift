import Foundation

/// Which lines of invoices and templates are counted in hours.
nonisolated enum HourLines {
    /// The units that mean hours, in lower case.
    private static let units: Set<String> = [
        "h", "hod", "hod.", "hodina", "hodiny", "hodin", "hr", "hrs", "hour", "hours",
    ]

    /// Whether `unit` means hours, with surrounding white space and the case ignored.
    static func isHourUnit(_ unit: String) -> Bool {
        units.contains(unit.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}

nonisolated extension Invoice {
    /// The lines whose unit means hours, in the order of the invoice.
    var hourLines: [InvoiceItem] {
        items.filter { HourLines.isHourUnit($0.unit) }
    }
}

nonisolated extension InvoiceTemplate {
    /// The first line whose unit means hours, or nil when the template has none.
    var firstHourLine: TemplateItem? {
        items.first { HourLines.isHourUnit($0.unit) }
    }
}
