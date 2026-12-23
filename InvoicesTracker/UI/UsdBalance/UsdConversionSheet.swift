import SwiftUI

/// The sizes of the sheet that records a conversion, in points.
private nonisolated enum UsdSheetMetrics {
    static let width: CGFloat = 520
    static let labelWidth: CGFloat = 110
    static let fieldWidth: CGFloat = 132

    /// The space between a label and what it labels.
    static let labelGap: CGFloat = 14

    /// The space above and under a row of a fact and of an invoice.
    static let factPadding: CGFloat = 8
    static let rowPadding: CGFloat = 7

    /// The most invoices the sheet shows at once; more of them scroll, so that the sheet stays no taller than the
    /// window.
    static let shownRows = 5

    /// The height of the invoices when they scroll.
    static let scrolledHeight: CGFloat = 250
}

private extension UsdRateTone {
    /// The tint behind the difference: green for a better rate, the orange of attention for a worse one, and the
    /// inset ground for the same.
    var tint: Color {
        switch self {
        case .better: Palette.greenTint
        case .worse: Palette.orangeTint
        case .same: Palette.bgInset
        }
    }
}

/// The sheet "Zapsat směnu na Kč": the day of the conversion and the dollars converted, with "Všechno (…)" that fills
/// in all that is held; then the invoices it takes from, the difference against the value when the money came, and what
/// stays. The footer has Zrušit, which Esc presses, and "Zapsat směnu", which Return presses and which is off while
/// there is nothing to record. All it shows is the model's (`UsdConversionSheetModel`).
struct UsdConversionSheet: View {
    @Bindable var model: UsdConversionSheetModel

    /// The time zone of the Mac, in which the day is chosen.
    let timeZone: TimeZone

    /// The day after which none can be chosen.
    let today: CivilDate

    /// Zrušit.
    let cancel: () -> Void

    /// The conversion was recorded.
    let saved: () -> Void

    var body: some View {
        let data = model.data
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(title: UsdConversionSheetBuilder.title, subtitle: UsdConversionSheetBuilder.subtitle)
            facts(data)
            if let error = data.error {
                Text(verbatim: error)
                    .font(Typography.body)
                    .foregroundStyle(Palette.redText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if data.canSave {
                taken(data.rows)
                differenceBox(data)
                rest(data.rest)
            }
            if let failure = model.failure {
                Text(verbatim: failure)
                    .font(Typography.body)
                    .foregroundStyle(Palette.redText)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            footer(canSave: data.canSave)
        }
        .padding(.top, 22)
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
        .frame(width: UsdSheetMetrics.width)
        .dialogNamed(UsdConversionSheetBuilder.title)
    }

    // MARK: Parts

    /// The day and the amount, each between hairlines.
    private func facts(_ data: UsdConversionSheetData) -> some View {
        VStack(spacing: 0) {
            Hairline()
            fact(UsdConversionSheetBuilder.dayLabel) {
                DatePicker(
                    UsdConversionSheetBuilder.dayLabel, selection: daySelection, in: ...instant(of: today),
                    displayedComponents: .date
                )
                .datePickerStyle(.field)
                .labelsHidden()
                .environment(\.timeZone, timeZone)
                .environment(\.calendar, calendar)
                .environment(\.locale, Locale(identifier: "cs_CZ"))
            }
            Hairline()
            fact(UsdConversionSheetBuilder.amountLabel) {
                TextField(
                    UsdConversionSheetBuilder.amountLabel, text: $model.amountText,
                    prompt: Text(verbatim: UsdConversionSheetBuilder.amountPrompt)
                )
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder)
                .font(Typography.bodySemibold)
                .monospacedDigit()
                .autocorrectionDisabled()
                .frame(width: UsdSheetMetrics.fieldWidth)
                .overlay(
                    RoundedRectangle(cornerRadius: DesignMetrics.controlRadius)
                        .strokeBorder(Palette.red, lineWidth: data.isOver ? 1.5 : 0)
                )
                Text(verbatim: UsdConversionSheetBuilder.currency)
                    .font(Typography.body)
                    .foregroundStyle(Palette.text)
                Spacer(minLength: 0)
                if let everything = data.everything {
                    Button(everything) {
                        model.useEverything()
                    }
                    .calloutLink(isLink: false)
                    .monospacedDigit()
                }
            }
            Hairline()
        }
    }

    /// A row of the facts: `label` in a column of its own, and `content` beside it.
    private func fact<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: UsdSheetMetrics.labelGap) {
            Text(verbatim: label)
                .font(Typography.body)
                .foregroundStyle(Palette.text2)
                .frame(width: UsdSheetMetrics.labelWidth, alignment: .leading)
                .accessibilityHidden(true)
            HStack(spacing: 8) {
                content()
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, UsdSheetMetrics.factPadding)
    }

    /// "Vezme se z faktur": each invoice with what is taken from it and what stays.
    private func taken(_ rows: [UsdConversionSheetData.Row]) -> some View {
        let list = VStack(spacing: 0) {
            ForEach(rows) { row in
                if row.id != rows.first?.id {
                    Hairline()
                }
                VStack(spacing: 1) {
                    HStack(spacing: DesignMetrics.innerSpacing) {
                        Text(verbatim: row.number)
                        Spacer(minLength: 0)
                        Text(verbatim: row.amount)
                    }
                    .font(Typography.bodySemibold)
                    .foregroundStyle(Palette.text)
                    HStack(spacing: DesignMetrics.innerSpacing) {
                        Text(verbatim: row.paidOn)
                        Spacer(minLength: 0)
                        Text(verbatim: row.outcome)
                    }
                    .font(Typography.callout)
                    .foregroundStyle(Palette.text2)
                }
                .monospacedDigit()
                .padding(.vertical, UsdSheetMetrics.rowPadding)
            }
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: UsdConversionSheetBuilder.rowsTitle)
                .font(Typography.bodySemibold)
                .foregroundStyle(Palette.text)
                .accessibilityAddTraits(.isHeader)
            Group {
                if rows.count > UsdSheetMetrics.shownRows {
                    ScrollView {
                        list
                    }
                    .frame(height: UsdSheetMetrics.scrolledHeight)
                } else {
                    list
                }
            }
            .insetPanel(horizontal: 12, vertical: 4)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UsdConversionSheetBuilder.rowsTitle)
    }

    /// The difference on the tint of its tone, or the line that says it waits for the rates.
    @ViewBuilder
    private func differenceBox(_ data: UsdConversionSheetData) -> some View {
        if let difference = data.difference {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: difference.label)
                    .font(Typography.callout)
                    .foregroundStyle(Palette.text2)
                Text(verbatim: difference.figure)
                    .font(Typography.largeTitle)
                    .foregroundStyle(difference.tone.cellColor)
                    .monospacedDigit()
                Text(verbatim: difference.calculation)
                    .font(Typography.callout)
                    .foregroundStyle(Palette.text2)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(difference.tone.tint, in: RoundedRectangle(cornerRadius: DesignMetrics.panelRadius))
            .accessibilityElement(children: .combine)
        } else if let unavailable = data.unavailable {
            Text(verbatim: unavailable)
                .font(Typography.body)
                .foregroundStyle(Palette.text2)
                .fixedSize(horizontal: false, vertical: true)
                .insetPanel(horizontal: 16, vertical: 12)
        }
    }

    private func rest(_ rest: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignMetrics.innerSpacing) {
            Text(verbatim: UsdConversionSheetBuilder.restLabel)
                .font(Typography.body)
                .foregroundStyle(Palette.text2)
            Spacer(minLength: 0)
            Text(verbatim: rest)
                .font(Typography.bodySemibold)
                .foregroundStyle(Palette.text)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }

    private func footer(canSave: Bool) -> some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button(UsdConversionSheetBuilder.cancelButton, action: cancel)
                .buttonStyle(CapsuleButtonStyle(.secondary))
                .keyboardShortcut(.cancelAction)
            Button(UsdConversionSheetBuilder.saveButton, action: save)
                .buttonStyle(CapsuleButtonStyle(.primary))
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave || model.isSaving)
        }
        .padding(.top, 4)
    }

    private func save() {
        Task {
            if await model.save() {
                saved()
            }
        }
    }

    // MARK: The day

    /// The Gregorian calendar in the time zone of the Mac, which the date picker shows the day in.
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// Noon of `day` in the time zone of the Mac, which is an instant of that day whatever its clock changes.
    private func instant(of day: CivilDate) -> Date {
        let parts = DateComponents(year: day.year, month: day.month, day: day.day, hour: 12)
        return calendar.date(from: parts) ?? Date()
    }

    private var daySelection: Binding<Date> {
        Binding(
            get: { instant(of: model.day) },
            set: { model.day = CivilDate.today(now: $0, timeZone: timeZone) }
        )
    }
}
