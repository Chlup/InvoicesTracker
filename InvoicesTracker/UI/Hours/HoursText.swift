import Foundation

/// The texts of Hodiny that do not depend on its data, and how it writes its hours, days and rates. A number and its
/// unit are apart by a no-break space, and a minus is U+2212.
nonisolated enum HoursText {
    private static let space = CzechFormat.noBreakSpace

    // MARK: The row of months and the result

    /// The link that goes back to the current month.
    static let returnToCurrentMonth = "Zpět na tento měsíc"

    /// The name VoiceOver reads for the row of months.
    static let months = "Měsíc"

    /// The name VoiceOver reads for the result card.
    static let resultName = "Kolik hodin fakturovat"

    /// The sentence under the figure of a month that is over.
    static let pastMonth = "Pracovní doba měsíce s přesčasy a bez hodin, které jste neodpracovali."

    /// The sentence under the figure of the current month.
    static let currentMonth =
        "Pracovní dny, které teprve přijdou, se počítají po 8\(space)h, takže se číslo do konce měsíce ještě může "
        + "změnit."

    /// The sentence under the figure of a month to come.
    static let comingMonth =
        "Měsíc teprve přijde, proto se počítá plná pracovní doba a odchylky, které už máte zapsané."

    /// The label of the tile of the working hours.
    static let regularHours = "Pracovní doba"

    /// The label of the tile of the hours worked over time.
    static let overtime = "Přesčasy"

    /// The label of the tile of the hours not worked.
    static let missing = "Neodpracováno"

    /// The note of the tile of the overtime of a month without any.
    static let noOvertime = "žádné"

    /// The note of the tile of the hours not worked of a month without any.
    static let noMissing = "nic"

    /// What the sentence under the figure adds in a month with further hours.
    static let includesExtraHours = "V součtu jsou i další hodiny, které nepatří k žádnému dni."

    // MARK: The further hours

    /// The label over the field of the further hours of a month, also the name VoiceOver reads for it and its group.
    static let extraHours = "Další hodiny"

    /// The names of the buttons beside the field of the further hours.
    static let subtractExtraHour = "Ubrat hodinu z dalších hodin"
    static let addExtraHour = "Přidat hodinu k dalším hodinám"

    /// What stands under the field of the further hours, and why what was typed does not count.
    static let extraHoursHint = "nepatří k žádnému dni"
    static let extraHoursBelowZero = "Odečíst hodiny jde jen u jednotlivých dnů."
    static let tooManyExtraHours = "Víc než \(WorkHours.extraHoursRange.upperBound)\(space)h zapsat nejde."

    // MARK: The pay

    /// The name VoiceOver reads for the part of the card with the pay.
    static let payName = "Odměna za měsíc"

    /// The label over the menu of templates, also the name VoiceOver reads for its button and for the menu.
    static let templateLabel = "Šablona faktury"

    /// The name VoiceOver reads for the button of the menu that shows `title`.
    static func templateButtonName(_ title: String) -> String {
        templateLabel + ": " + title
    }

    /// What the button of the menu shows without a client, when the menu has no entry.
    static let noTemplate = "Žádná šablona"

    /// The label of the field of the rate.
    static let rateLabel = "Hodinová sazba bez DPH"

    /// What the empty field of the rate shows.
    static let ratePlaceholder = "0,00"

    /// What the menu adds to the name of a client without a template.
    static let withoutTemplate = " (bez šablony)"

    /// What stands for the pay when it cannot be worked out.
    static let noAmount = "—"

    /// What stands beside the pay while no rate is entered.
    static let enterRate = "zadejte sazbu"

    /// What stands beside a pay in crowns that has VAT on top.
    static let withoutVAT = "bez DPH"

    /// The end of the note under the rate.
    static let earlierMonthsStay = "Když sazbu změníte, dřívější měsíce zůstanou, jak jsou."

    /// Why a typed rate is not stored.
    static let rateRefused = "Zadejte sazbu větší než 0, například 1\(space)150 nebo 1\(space)150,50."

    /// Said when a change could not be stored.
    static let saveFailed = "Hodiny se nepodařilo uložit."

    // MARK: The invoice

    /// The buttons of the invoice of a month.
    static let createInvoice = "Vytvořit fakturu"
    static let createAnotherInvoice = "Vytvořit novou fakturu"
    static let fillDraft = "Doplnit do konceptu"
    static let openInvoice = "Otevřít fakturu"
    static let openDraft = "Otevřít koncept"

    /// Why no invoice can be made of a month of no hours.
    static let noHours = "Není co fakturovat, měsíc má 0\(space)h."

    /// Why no invoice can be made without a rate.
    static let noRate = "Nejdřív zadejte hodinovou sazbu."

    // MARK: The calendar, the day and the list

    /// The name VoiceOver reads for the calendar.
    static let calendarName = "Kalendář měsíce"

    /// What stands under the heading of the calendar.
    static let calendarHint = "Klikněte na den a zapište přesčas, nebo hodiny, které jste neodpracovali."

    /// The days of the week over the calendar, Monday first.
    static let weekdays = ["Po", "Út", "St", "Čt", "Pá", "So", "Ne"]

    /// The days of the week, Monday first, as in the title of a day.
    static let weekdayNames = ["pondělí", "úterý", "středa", "čtvrtek", "pátek", "sobota", "neděle"]

    /// The days of the week in short, Monday first, as in the list of deviations.
    static let weekdayShortNames = ["po", "út", "st", "čt", "pá", "so", "ne"]

    /// The tags of a day of the calendar.
    static let today = "dnes"
    static let holiday = "svátek"

    /// The name VoiceOver reads for the detail of a day.
    static let dayName = "Detail dne"

    /// The name of the button that closes the detail of a day.
    static let closeDay = "Zavřít detail"

    /// The label over the hours of a day.
    static let worked = "Odpracováno"

    /// The names of the buttons beside the field of a day.
    static let subtractHour = "Ubrat hodinu"
    static let addHour = "Přidat hodinu"

    /// The name VoiceOver reads for the quick choices of a day.
    static let quickChoices = "Rychlá volba"

    /// What a working day holds, under its hours.
    static let workingDay = "pracovní doba 8\(space)h"

    /// What a weekend day holds, under its hours.
    static let weekendDay = "víkend, bez pracovní doby"

    /// The label of the field of a working day.
    static let workingDayField = "Přesčas (+) nebo neodpracováno (\u{2212})"

    /// The label of the field of a weekend day.
    static let weekendField = "Přesčas o víkendu"

    /// The pills of the kinds of a day.
    static let overtimePill = "Přesčas"
    static let dayOffPill = "Volno"
    static let shorterDayPill = "Kratší den"
    static let regularDayPill = "Běžný den"
    static let weekendPill = "Víkend"

    /// The quick choices of a day that are words.
    static let dayOffChoice = "Volno"
    static let halfDayChoice = "Půl dne"
    static let fullDayChoice = "Celý den 8\(space)h"
    static let noWorkChoice = "Bez práce"

    /// How to fill the field of a day, and why what was typed does not count.
    static let workingDayHint = "Když odpracujete jen 4\(space)hodiny, zapište \u{2212}4."
    static let weekendHint = "Zapište, kolik hodin jste odpracovali."
    static let tooFewOnWorkingDay = "Víc než 8\(space)h odečíst nejde."
    static let tooFewAtWeekend = "O víkendu není co odečíst."

    /// The heading of the list of deviations.
    static let deviationList = "Zapsané odchylky"

    /// What the list says in a month without deviations.
    static let noDeviations = "V tomto měsíci nic zapsaného není, každý pracovní den má 8\(space)h."

    /// The kinds of a day in the list of deviations, of which the first and the last are also in the name of a day.
    static let overtimeKind = "přesčas"
    static let weekendWorkKind = "práce o víkendu"
    static let dayOffKind = "volno"
    static let shorterDayKind = "kratší den"
    static let missingInName = "neodpracováno"

    /// The note at the bottom of the page.
    static let note =
        "Pracovní doba je počet pracovních dnů od pondělí do pátku krát 8\(space)h. Svátky se neodečítají: když v ně "
        + "nepracujete, zapište u nich celý den volna. Hodiny i sazba se ukládají hned."

    // MARK: Numbers

    /// The unit that stands after a field of hours.
    static let hourUnit = "h"

    /// "178 h" and "−6 h".
    static func hours(_ hours: Int) -> String {
        CzechFormat.grouped(Int64(hours)) + space + "h"
    }

    /// A difference of hours with its sign, without a unit: "+2", "−4" and "0".
    static func signed(_ hours: Int) -> String {
        (hours > 0 ? "+" : "") + CzechFormat.grouped(Int64(hours))
    }

    /// The hours of the lines of an invoice, which need not be whole: "172,5 h".
    static func hours(_ hours: Decimal) -> String {
        DecimalMath.canonical(hours)
            .replacingOccurrences(of: ".", with: ",")
            .replacingOccurrences(of: "-", with: "\u{2212}") + space + "h"
    }

    /// "1 den", "4 dny" and "6 dnů", the many-form of this screen.
    static func days(_ count: Int) -> String {
        CzechCount.counted(count, one: "den", few: "dny", many: "dnů", separator: space)
    }

    /// The unit of a rate: "Kč/h" for crowns, otherwise the code of the currency, as in "USD/h".
    static func rateUnit(_ currency: CurrencyCode) -> String {
        (currency.isCZK ? "Kč" : currency.code) + "/h"
    }
}
