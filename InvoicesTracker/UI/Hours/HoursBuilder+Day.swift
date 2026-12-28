import Foundation

/// What was typed as the deviation of a day or as the further hours of a month, as far as it can be stored.
nonisolated struct TypedHours: Equatable {
    /// Why the typed number does not count as it is.
    nonisolated enum Problem: Equatable {
        /// Above the range: a day would have more than 24 hours, or a month more than 999 further hours.
        case tooMany

        /// Below the range: a day would have less than 0 hours, or a month less than 0 further hours.
        case tooFew

        /// Only the whole hours count.
        case fraction
    }

    /// The whole hours that count, within the range.
    var hours: Int

    var problem: Problem?
}

/// The part of the builder that makes the calendar, the detail of the selected day and the list of deviations.
nonisolated extension HoursBuilder {
    /// Reads `text` as the deviation of `day`, within the range of the day (`typedHours(from:in:)`).
    static func deviation(from text: String, on day: CivilDate) -> TypedHours? {
        typedHours(from: text, in: WorkHours.deviationRange(on: day))
    }

    /// Reads `text` as hours of `range`: a number with an optional sign, "+" or a minus. A number out of the range
    /// counts as its end, and a fraction as its whole part. Nil when `text` is not a number.
    static func typedHours(from text: String, in range: ClosedRange<Int>) -> TypedHours? {
        var number = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if number.hasPrefix("+") {
            number.removeFirst()
            if let first = number.first, "+-\u{2212}".contains(first) {
                return nil
            }
        }
        // Any number of decimals is a fraction to drop, not a text to refuse.
        guard let value = AmountParser.decimal(number, maxFractionDigits: number.count) else { return nil }

        if value > Decimal(range.upperBound) {
            return TypedHours(hours: range.upperBound, problem: .tooMany)
        }
        if value < Decimal(range.lowerBound) {
            return TypedHours(hours: range.lowerBound, problem: .tooFew)
        }
        let whole = DecimalMath.rounded(value, scale: 0, value < 0 ? .up : .down)
        return TypedHours(hours: Int(DecimalMath.halfUp(whole)), problem: whole == value ? nil : .fraction)
    }

    /// The calendar of the month, its weeks starting on Monday.
    static func calendar(_ input: HoursInput) -> HoursData.Calendar {
        let month = input.source.month
        return HoursData.Calendar(
            heading: capitalized(CzechFormat.monthYear(month)), hint: HoursText.calendarHint,
            weekdays: HoursText.weekdays, leadingBlanks: month.firstDay.weekday - 1,
            days: month.days.map { cell($0, input: input) })
    }

    /// The cell of `day`.
    private static func cell(_ day: CivilDate, input: HoursInput) -> HoursData.DayCell {
        let regular = WorkHours.regularHours(on: day)
        let deviation = input.source.deviations[day] ?? 0
        let holiday = CzechCalendar.holidayName(day)
        let isToday = day == input.today
        let hours = HoursText.hours(regular + deviation)

        var label = "\(HoursText.weekdayNames[day.weekday - 1]) \(day.day).\(CzechFormat.noBreakSpace)"
        label += CzechFormat.monthGenitive[day.month - 1]
        if isToday {
            label += ", " + HoursText.today
        }
        if let holiday {
            label += ", " + HoursText.holiday + " " + holiday
        }
        label += ", " + HoursText.worked.lowercased() + " " + hours
        if deviation != 0 {
            let kind = deviation > 0 ? HoursText.overtimeKind : HoursText.missingInName
            label += ", " + kind + " " + HoursText.hours(abs(deviation))
        }

        return HoursData.DayCell(
            day: day, number: String(day.day),
            tag: isToday ? HoursText.today : holiday == nil ? nil : HoursText.holiday, tagIsToday: isToday,
            hours: regular > 0 || deviation != 0 ? hours : nil,
            deviation: deviation == 0
                ? nil : HoursData.DayDeviation(text: HoursText.signed(deviation), isOvertime: deviation > 0),
            isWorkingDay: regular > 0, isSelected: day == input.selectedDay, help: holiday, accessibilityLabel: label)
    }

    /// The detail of the selected day, or nil when no day of the month is selected.
    static func day(_ input: HoursInput) -> HoursData.Day? {
        guard let day = input.selectedDay, input.source.month.contains(day) else { return nil }
        let regular = WorkHours.regularHours(on: day)
        let isWorkingDay = regular > 0
        let deviation = input.source.deviations[day] ?? 0
        let range = WorkHours.deviationRange(on: day)
        let holiday = CzechCalendar.holidayName(day).map { " · " + HoursText.holiday + ": " + $0 } ?? ""
        let problem = input.typedDeviation.flatMap { self.deviation(from: $0, on: day)?.problem }

        let hint =
            switch problem {
            case .tooMany:
                "Víc než \(HoursText.signed(range.upperBound))\(CzechFormat.noBreakSpace)h zapsat nejde, den má "
                    + "24\(CzechFormat.noBreakSpace)hodin."
            case .tooFew:
                isWorkingDay ? HoursText.tooFewOnWorkingDay : HoursText.tooFewAtWeekend
            case .fraction:
                "Zapisují se jen celé hodiny, počítá se \(HoursText.signed(deviation))\(CzechFormat.noBreakSpace)h."
            case nil:
                isWorkingDay ? HoursText.workingDayHint : HoursText.weekendHint
            }

        return HoursData.Day(
            day: day,
            title: capitalized(HoursText.weekdayNames[day.weekday - 1]) + " " + CzechFormat.date(day),
            pill: pill(deviation: deviation, regular: regular),
            hours: HoursText.hours(regular + deviation),
            context: (isWorkingDay ? HoursText.workingDay : HoursText.weekendDay) + holiday,
            fieldLabel: isWorkingDay ? HoursText.workingDayField : HoursText.weekendField,
            fieldText: input.typedDeviation ?? HoursText.signed(deviation),
            canSubtract: deviation > range.lowerBound, canAdd: deviation < range.upperBound,
            quickChoices: quickChoices(isWorkingDay: isWorkingDay, deviation: deviation), hint: hint,
            hintIsAttention: problem != nil)
    }

    /// What kind of day it is, by its `deviation` from its `regular` hours.
    private static func pill(deviation: Int, regular: Int) -> HoursData.StatusPill {
        if deviation > 0 {
            return HoursData.StatusPill(text: HoursText.overtimePill, tone: .paid)
        }
        if deviation < 0 {
            let text = regular + deviation == 0 ? HoursText.dayOffPill : HoursText.shorterDayPill
            return HoursData.StatusPill(text: text, tone: .review)
        }
        return HoursData.StatusPill(
            text: regular > 0 ? HoursText.regularDayPill : HoursText.weekendPill, tone: .neutral)
    }

    /// The quick choices of a working day or of a weekend day, with the one of `deviation` selected.
    private static func quickChoices(isWorkingDay: Bool, deviation: Int) -> [HoursData.QuickChoice] {
        func added(_ hours: Int) -> (String, Int) {
            (HoursText.signed(hours) + CzechFormat.noBreakSpace + "h", hours)
        }
        let choices =
            isWorkingDay
            ? [
                (HoursText.dayOffChoice, -WorkHours.dailyHours), (HoursText.halfDayChoice, -4),
                (HoursText.fullDayChoice, 0), added(1), added(2),
            ]
            : [(HoursText.noWorkChoice, 0), added(2), added(4), added(8)]
        return choices.map { title, hours in
            HoursData.QuickChoice(title: title, hours: hours, isSelected: hours == deviation)
        }
    }

    /// The days of the month with a deviation, in their order.
    static func deviationList(_ input: HoursInput) -> HoursData.Deviations {
        let rows = input.source.month.days.compactMap { day -> HoursData.DeviationRow? in
            guard let deviation = input.source.deviations[day], deviation != 0 else { return nil }
            let regular = WorkHours.regularHours(on: day)
            let kind =
                if deviation > 0 {
                    regular > 0 ? HoursText.overtimeKind : HoursText.weekendWorkKind
                } else {
                    regular + deviation == 0 ? HoursText.dayOffKind : HoursText.shorterDayKind
                }
            return HoursData.DeviationRow(
                day: day, dayText: HoursText.weekdayShortNames[day.weekday - 1] + " " + CzechFormat.dayMonth(day),
                kind: kind, hoursText: HoursText.signed(deviation) + CzechFormat.noBreakSpace + "h",
                isOvertime: deviation > 0, isSelected: day == input.selectedDay)
        }
        return HoursData.Deviations(
            count: rows.isEmpty ? nil : HoursText.days(rows.count),
            emptyText: rows.isEmpty ? HoursText.noDeviations : nil, rows: rows)
    }
}
