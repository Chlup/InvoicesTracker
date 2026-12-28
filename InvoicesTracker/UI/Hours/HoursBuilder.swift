import Foundation

/// Makes the texts and figures of Hodiny from the data of one month. This part makes the row of months, the result
/// with its tiles, the further hours and the pay. The invoice of the month and the days are made in the other parts.
nonisolated enum HoursBuilder {
    /// The row of months of the year of `selected`, seen on `today`.
    static func monthRow(selected: YearMonth, today: CivilDate) -> HoursMonthRow {
        let months = CzechFormat.monthShort.indices.map { index in
            HoursMonthRow.Month(
                value: index + 1, title: CzechFormat.monthShort[index],
                accessibilityLabel: capitalized(CzechFormat.monthNames[index]) + " " + String(selected.year))
        }
        return HoursMonthRow(
            months: months, selected: selected.month, offersReturn: selected != YearMonth(of: today))
    }

    /// What the screen shows of the month of `input.source`.
    static func build(_ input: HoursInput) -> HoursData {
        let source = input.source
        let summary = WorkMonthSummary(
            month: source.month, deviations: source.deviations, extraHours: source.extraHours)
        let choice = WorkPayLookup.choice(
            for: source.month, pay: source.pay, templates: source.templates, clients: source.clients)

        return HoursData(
            figure: figure(summary, month: source.month, today: input.today),
            pay: pay(choice, hours: summary.billableHours, input: input),
            invoice: invoiceAction(choice, summary: summary, input: input),
            tiles: tiles(summary),
            extraHours: extraHours(input),
            calendar: calendar(input),
            day: day(input),
            deviations: deviationList(input),
            saveFailure: input.saveFailed ? HoursText.saveFailed : nil,
            note: HoursText.note)
    }

    /// `text` with its first letter in capitals.
    static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: The result

    /// The hours to bill, with a sentence that says whether `month` is over, running or to come, and that further hours
    /// are in the sum when the month has any.
    private static func figure(_ summary: WorkMonthSummary, month: YearMonth, today: CivilDate) -> KeyFigureData {
        let current = YearMonth(of: today)
        let sentence =
            if month < current {
                HoursText.pastMonth
            } else if month == current {
                HoursText.currentMonth
            } else {
                HoursText.comingMonth
            }
        return KeyFigureData(
            eyebrow: "K fakturaci za " + CzechFormat.monthYear(month), figure: HoursText.hours(summary.billableHours),
            sentence: summary.extraHours > 0 ? sentence + " " + HoursText.includesExtraHours : sentence)
    }

    /// The working hours, the overtime and the hours not worked.
    private static func tiles(_ summary: WorkMonthSummary) -> [FigureTileData] {
        let workingDays = CzechCount.counted(
            summary.workingDays, one: "pracovní den", few: "pracovní dny", many: "pracovních dnů",
            separator: CzechFormat.noBreakSpace)
        return [
            FigureTileData(
                label: HoursText.regularHours, figure: HoursText.hours(summary.regularHours),
                note: workingDays + " × " + HoursText.hours(WorkHours.dailyHours)),
            FigureTileData(
                label: HoursText.overtime,
                figure: HoursText.signed(summary.overtimeHours) + CzechFormat.noBreakSpace + "h",
                note: summary.overtimeDays > 0 ? HoursText.days(summary.overtimeDays) : HoursText.noOvertime,
                tone: summary.overtimeDays > 0 ? .positive : .muted),
            FigureTileData(
                label: HoursText.missing, figure: HoursText.hours(summary.missingHours),
                note: summary.missingDays > 0 ? HoursText.days(summary.missingDays) : HoursText.noMissing,
                tone: summary.missingDays > 0 ? .attention : .muted),
        ]
    }

    // MARK: The further hours

    /// Reads `text` as the further hours of a month, as `deviation(from:on:)` reads a deviation, for 0 to 999 hours.
    static func extraHours(from text: String) -> TypedHours? {
        typedHours(from: text, in: WorkHours.extraHoursRange)
    }

    /// The field of the further hours, with a hint that corrects what is being typed.
    private static func extraHours(_ input: HoursInput) -> HoursData.ExtraHours {
        let hours = input.source.extraHours
        let range = WorkHours.extraHoursRange
        let problem = input.typedExtraHours.flatMap { extraHours(from: $0)?.problem }

        let hint =
            switch problem {
            case .tooMany:
                HoursText.tooManyExtraHours
            case .tooFew:
                HoursText.extraHoursBelowZero
            case .fraction:
                "Zapisují se jen celé hodiny, počítá se \(HoursText.hours(hours))."
            case nil:
                HoursText.extraHoursHint
            }

        return HoursData.ExtraHours(
            label: HoursText.extraHours, fieldText: input.typedExtraHours ?? String(hours),
            canSubtract: hours > range.lowerBound, canAdd: hours < range.upperBound, hint: hint,
            hintIsAttention: problem != nil)
    }

    // MARK: The pay

    /// The pay of `hours` at the rate of `choice`, which is nil without a client.
    private static func pay(_ choice: WorkPayChoice?, hours: Int, input: HoursInput) -> HoursData.Pay {
        let heading = "Odměna za " + CzechFormat.monthYear(input.source.month)
        let rateError = input.rateIsRefused ? HoursText.rateRefused : nil
        guard let choice else {
            return HoursData.Pay(
                heading: heading, amount: HoursText.noAmount, amountName: HoursText.payName,
                picker: HoursData.Picker(title: HoursText.noTemplate, options: []), isEnabled: false, rateText: "",
                rateUnit: "", rateNote: "", rateError: rateError)
        }

        let client = choice.selected.client
        let amount = choice.rateMinor.map { Money(minor: Int64(hours) * $0, currency: client.currency) }
        let amountNote: String? =
            if let amount {
                note(beside: amount, choice: choice, input: input)
            } else {
                HoursText.enterRate
            }
        let since = choice.since.map { " · platí od " + CzechFormat.monthGenitive[$0.month - 1] + " \($0.year)" }

        return HoursData.Pay(
            heading: heading, amount: amount.map(CzechFormat.money) ?? HoursText.noAmount, amountNote: amountNote,
            amountName: HoursText.payName, picker: picker(choice), isEnabled: true,
            rateText: input.typedRate ?? choice.rateMinor.map(CzechFormat.amount) ?? "",
            rateUnit: HoursText.rateUnit(client.currency),
            rateNote: sentence(client.name + (since ?? "")) + " " + HoursText.earlierMonthsStay, rateError: rateError)
    }

    /// `text` ended with a period, unless it ends with one already, as the name of a company such as "Inc." does.
    private static func sentence(_ text: String) -> String {
        text.hasSuffix(".") ? text : text + "."
    }

    /// What stands beside `amount`: the estimate in crowns of a foreign one, when its currency has a rate, and for
    /// crowns whether VAT comes on top, by the VAT mode of the template, or of the client without one.
    private static func note(beside amount: Money, choice: WorkPayChoice, input: HoursInput) -> String? {
        if amount.currency.isCZK {
            let vatMode = choice.selected.template?.vatMode ?? choice.selected.client.vatMode
            return vatMode.ratePercent > 0 ? HoursText.withoutVAT : nil
        }
        return input.source.crownRates[amount.currency].map { rate in
            let halere = rate.czkHalere(fromMinor: amount.minor)
            return "≈ " + CzechFormat.wholeKc(DecimalMath.halfUp(Decimal(halere) / 100))
        }
    }

    /// The menu of `choice`.
    private static func picker(_ choice: WorkPayChoice) -> HoursData.Picker {
        func title(of option: WorkPayOption) -> String {
            option.template?.name ?? option.client.name + HoursText.withoutTemplate
        }
        let options = choice.options.map { option in
            let price = option.templateRateMinor.map {
                " · " + CzechFormat.amount($0) + CzechFormat.noBreakSpace
                    + HoursText.rateUnit(option.client.currency)
            }
            return HoursData.PayOption(
                id: option.id, title: title(of: option), subtitle: option.client.name + (price ?? ""),
                isSelected: option.id == choice.selected.id)
        }
        return HoursData.Picker(title: title(of: choice.selected), options: options)
    }
}
