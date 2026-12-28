import Foundation

/// What Hodiny is made from: the day, the data of the month, and what the person has selected and is typing.
nonisolated struct HoursInput: Sendable {
    var today: CivilDate

    /// The data of the month, with the changes made on the screen already in it.
    var source: HoursSource

    /// The day whose detail is open, if any. A day of another month opens none.
    var selectedDay: CivilDate?

    /// The text of the field of the day while it is edited, otherwise nil.
    var typedDeviation: String?

    /// The text of the field of the further hours while it is edited, otherwise nil.
    var typedExtraHours: String?

    /// The text of the field of the rate while it is edited, otherwise nil.
    var typedRate: String?

    /// Whether the typed rate is one that is not stored.
    var rateIsRefused = false

    /// Whether the last change could not be stored.
    var saveFailed = false
}

/// The row of months. It needs no loaded data, so it stays usable when a load fails.
nonisolated struct HoursMonthRow: Equatable, Sendable {
    /// A month of the row.
    nonisolated struct Month: Equatable, Sendable, Identifiable {
        /// The month of the year, 1 to 12.
        var value: Int

        /// The text of the segment, such as "říj".
        var title: String

        /// What VoiceOver reads for it, such as "Říjen 2026".
        var accessibilityLabel: String

        var id: Int { value }
    }

    /// January to December.
    var months: [Month]

    /// The month of the year that is shown, 1 to 12.
    var selected: Int

    /// Whether the link `HoursText.returnToCurrentMonth` is offered, which it is when the shown month is not the
    /// current one.
    var offersReturn: Bool
}

/// Everything Hodiny shows of one month, as the builder words it.
nonisolated struct HoursData: Equatable, Sendable {
    /// A word in a pill, with the tone that colours it.
    nonisolated struct StatusPill: Equatable, Sendable {
        var text: String
        var tone: PillTone
    }

    // MARK: The further hours

    /// The field of the further hours of the month, which belong to no day.
    nonisolated struct ExtraHours: Equatable, Sendable {
        /// "Další hodiny".
        var label: String

        /// The text of the field, the hours without a sign and a unit or what is being typed.
        var fieldText: String

        var canSubtract: Bool
        var canAdd: Bool

        /// That the hours belong to no day, or why what was typed does not count as it is.
        var hint: String

        /// Whether the hint corrects what was typed.
        var hintIsAttention: Bool
    }

    // MARK: The pay

    /// An entry of the menu of templates.
    nonisolated struct PayOption: Equatable, Sendable, Identifiable {
        var id: WorkPayOption.ID

        /// The name of the template, or of the client with " (bez šablony)".
        var title: String

        /// The client, with the price of the template when it has one: "Bravo Labs Inc. · 70,00 USD/h".
        var subtitle: String

        var isSelected: Bool
    }

    /// The menu of whose hours they are.
    nonisolated struct Picker: Equatable, Sendable {
        /// The title of the selected entry, on the button under `HoursText.templateLabel`, or "Žádná šablona" without
        /// a client.
        var title: String

        var options: [PayOption]
    }

    /// The part of the card with the pay and the rate.
    nonisolated struct Pay: Equatable, Sendable {
        /// "Odměna za říjen 2026".
        var heading: String

        /// The hours at the rate, or "—" when there is no rate.
        var amount: String

        /// What stands beside the amount: the estimate in crowns of a foreign amount, "bez DPH" for crowns with VAT on
        /// top, "zadejte sazbu" without a rate, or nil for nothing.
        var amountNote: String?

        /// The name VoiceOver reads for this part, "Odměna za měsíc".
        var amountName: String

        /// The menu of templates, with no entries without a client.
        var picker: Picker

        /// Whether the menu of templates and the field of the rate can be used, which they can unless there is no
        /// client.
        var isEnabled: Bool

        /// The text of the field of the rate, empty when none is entered.
        var rateText: String

        /// "USD/h" or "Kč/h", empty without a client.
        var rateUnit: String

        /// The client and since when the rate holds, empty without a client.
        var rateNote: String

        /// Why the typed rate is not stored, or nil.
        var rateError: String?
    }

    // MARK: The invoice

    /// A button of the invoice.
    nonisolated struct InvoiceButton: Equatable, Sendable {
        var kind: InvoiceAction.Kind
        var title: String
        var isEnabled: Bool

        /// Whether it is the button in the accent.
        var isPrimary: Bool
    }

    /// What the invoices of the month allow to do, and what they say about its hours.
    nonisolated struct InvoiceAction: Equatable, Sendable {
        /// What a button does.
        nonisolated enum Kind: Hashable, Sendable {
            /// Opens a new invoice with the hours.
            case create

            /// Puts the hours into the draft `invoiceID`.
            case fillDraft

            /// Opens a new invoice beside the one the month has.
            case createAnother

            /// Shows the invoice `invoiceID`.
            case open
        }

        var buttons: [InvoiceButton]

        /// The invoice that `open` shows and `fillDraft` fills, or nil when the month has none.
        var invoiceID: Int64?

        /// The year of issue of that invoice.
        var invoiceIssueYear: Int?

        /// What a new or filled invoice takes. Nil exactly when creating and filling are disabled: at no hours and
        /// without a rate.
        var prefill: HoursPrefill?

        /// The status of an issued invoice, or nil.
        var pill: StatusPill?

        var text: String

        /// Whether the text is set in the orange of attention.
        var textIsAttention: Bool
    }

    // MARK: The calendar

    /// The deviation of a day as its cell shows it.
    nonisolated struct DayDeviation: Equatable, Sendable {
        /// "+2" or "−4".
        var text: String

        var isOvertime: Bool
    }

    /// A day of the calendar.
    nonisolated struct DayCell: Equatable, Sendable, Identifiable {
        var day: CivilDate

        /// The day of the month.
        var number: String

        /// "dnes", "svátek" or nil.
        var tag: String?

        /// Whether the tag is "dnes".
        var tagIsToday: Bool

        /// The hours of the day, or nil for a weekend without a deviation.
        var hours: String?

        var deviation: DayDeviation?

        /// Whether the day is Monday to Friday.
        var isWorkingDay: Bool

        var isSelected: Bool

        /// The name of the holiday, or nil.
        var help: String?

        /// What VoiceOver reads for the day.
        var accessibilityLabel: String

        var id: CivilDate { day }
    }

    /// The calendar of the month.
    nonisolated struct Calendar: Equatable, Sendable {
        /// "Říjen 2026".
        var heading: String
        var hint: String

        /// Monday to Sunday, in short.
        var weekdays: [String]

        /// The empty cells before the first day, 0 to 6.
        var leadingBlanks: Int

        var days: [DayCell]
    }

    // MARK: The day

    /// A choice that sets the deviation of a day at once.
    nonisolated struct QuickChoice: Equatable, Sendable {
        var title: String

        /// The deviation it sets.
        var hours: Int

        var isSelected: Bool
    }

    /// The detail of the selected day.
    nonisolated struct Day: Equatable, Sendable {
        var day: CivilDate

        /// "Středa 7. 10. 2026".
        var title: String
        var pill: StatusPill

        /// The hours of the day.
        var hours: String

        /// Whether the day is a working one and which holiday it is.
        var context: String

        var fieldLabel: String

        /// The text of the field, the deviation or what is being typed.
        var fieldText: String

        var canSubtract: Bool
        var canAdd: Bool
        var quickChoices: [QuickChoice]

        /// How to fill the field, or why what was typed does not count as it is.
        var hint: String

        /// Whether the hint corrects what was typed.
        var hintIsAttention: Bool
    }

    // MARK: The list of deviations

    /// A day with a deviation in the list.
    nonisolated struct DeviationRow: Equatable, Sendable, Identifiable {
        var day: CivilDate

        /// "st 7. 10.".
        var dayText: String

        /// "přesčas", "práce o víkendu", "volno" or "kratší den".
        var kind: String

        /// "+2 h" or "−4 h".
        var hoursText: String

        var isOvertime: Bool
        var isSelected: Bool

        var id: CivilDate { day }
    }

    /// The days of the month with a deviation.
    nonisolated struct Deviations: Equatable, Sendable {
        /// How many days there are, or nil for none.
        var count: String?

        /// What stands in place of the rows when there is none, otherwise nil.
        var emptyText: String?

        var rows: [DeviationRow]
    }

    var figure: KeyFigureData
    var pay: Pay
    var invoice: InvoiceAction

    /// The working hours, the overtime and the hours not worked.
    var tiles: [FigureTileData]

    /// The further hours of the month, beside the tiles.
    var extraHours: ExtraHours

    var calendar: Calendar

    /// The detail of the selected day, or nil when none is open.
    var day: Day?

    var deviations: Deviations

    /// Said on the card when a change could not be stored, otherwise nil.
    var saveFailure: String?

    /// The note at the bottom of the page.
    var note: String
}
