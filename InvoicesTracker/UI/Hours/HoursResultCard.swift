import SwiftUI

/// The sizes of the result card of Hodiny that the shared parts do not set themselves, in points.
private nonisolated enum HoursResultMetrics {
    /// The spaces around the key figure: a column 8 points apart, and the sentence 4 points lower.
    static let figureSpacing = KeyFigureSpacing(aboveFigure: 8, belowFigure: 12)

    /// The space between the parts of the pay.
    static let payGap: CGFloat = 14

    /// The space between the amount and what stands beside it.
    static let amountGap: CGFloat = 8

    /// The space between the menu of templates and the rate.
    static let controlGap: CGFloat = 20

    /// The space between a caption and its control.
    static let captionGap: CGFloat = 4

    /// The space between the field of the rate and its unit, and between the two controls and the note under them.
    static let unitGap: CGFloat = 6

    /// The height of the row of the menu of templates and of the rate, which puts their captions on one line.
    static let controlHeight: CGFloat = 30

    /// The width of the field of the rate.
    static let rateWidth: CGFloat = 108

    /// The space between the buttons of the invoice, its pill and its text.
    static let invoiceGap: CGFloat = 12

    /// The space between the buttons of the invoice, its pill and its text where they stand under one another.
    static let invoiceLineGap: CGFloat = 8

    /// The space between the plus and the words of the button of a new invoice.
    static let plusGap: CGFloat = 6

    /// The least width of the text beside the buttons of the invoice.
    static let invoiceTextWidth: CGFloat = 220

    /// The space between the label, the field and the hint of the further hours.
    static let extraHoursGap: CGFloat = 2

    /// The widest the hint of the further hours is set: 24 em of its 12-point type.
    static let extraHoursHintWidth: CGFloat = 288
}

/// What tells the fields of one month from those of another, so that a field never hands its text to another month.
private nonisolated struct HoursFieldIdentity: Hashable {
    var model: ObjectIdentifier
    var month: String
}

/// The card that opens Hodiny: the hours to bill as the key figure, and beside it, or under it where the card is
/// narrow, what they are worth, with the menu of templates, the field of the rate and the buttons of the invoice. Under
/// a hairline stand the tiles of the month and the further hours. A save that failed says so under the invoice.
///
/// The fields are the model's to keep: each key is handed to it, and it is told when the editing of a field ends. A
/// field belongs to one month and one model, and what it hands back once another month is shown is dropped.
///
/// VoiceOver reads the card, the pay and the further hours as groups.
struct HoursResultCard: View {
    let data: HoursData
    let model: HoursModel

    var body: some View {
        ResultCard(label: HoursText.resultName) {
            KeyFigureView(data.figure, spacing: HoursResultMetrics.figureSpacing)
        } trailing: {
            pay
        } below: {
            FigureRow {
                ForEach(data.tiles, id: \.self) { tile in
                    FigureTile(tile)
                }
                extraHours
            }
        }
        .onTextFieldEditingEnded {
            model.endRateEditing()
            model.endExtraHoursEditing()
        }
    }

    // MARK: The pay

    private var pay: some View {
        VStack(alignment: .leading, spacing: HoursResultMetrics.payGap) {
            payHeading
            VStack(alignment: .leading, spacing: HoursResultMetrics.unitGap) {
                HStack(alignment: .bottom, spacing: HoursResultMetrics.controlGap) {
                    templateControl
                        .frame(maxWidth: .infinity, alignment: .leading)
                    rateControl
                }
                if let error = data.pay.rateError {
                    FieldMessage(text: error)
                }
                if !data.pay.rateNote.isEmpty {
                    Text(verbatim: data.pay.rateNote)
                        .font(Typography.callout)
                        .foregroundStyle(Palette.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Hairline()
            invoice
            if let failure = data.saveFailure {
                FieldMessage(text: failure)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(data.pay.amountName)
    }

    /// The heading and the amount, on one line where they fit it.
    private var payHeading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: DesignMetrics.cardSpacing) {
                heading
                Spacer(minLength: 0)
                amount
            }
            VStack(alignment: .leading, spacing: HoursResultMetrics.captionGap) {
                heading
                amount
            }
        }
    }

    private var heading: some View {
        Text(verbatim: data.pay.heading)
            .font(Typography.bodySemibold)
            .foregroundStyle(Palette.text)
    }

    private var amount: some View {
        HStack(alignment: .firstTextBaseline, spacing: HoursResultMetrics.amountGap) {
            Text(verbatim: data.pay.amount)
                .font(Typography.title)
                .foregroundStyle(Palette.text)
            if let note = data.pay.amountNote {
                Text(verbatim: note)
                    .font(Typography.body)
                    .foregroundStyle(Palette.text2)
            }
        }
        .monospacedDigit()
        .fixedSize()
    }

    private var templateControl: some View {
        VStack(alignment: .leading, spacing: HoursResultMetrics.captionGap) {
            caption(HoursText.templateLabel)
            HoursTemplateMenu(picker: data.pay.picker) { id in
                model.choosePay(id)
            }
            .disabled(!data.pay.isEnabled)
            .frame(height: HoursResultMetrics.controlHeight)
        }
    }

    private var rateControl: some View {
        VStack(alignment: .leading, spacing: HoursResultMetrics.captionGap) {
            caption(HoursText.rateLabel)
            HStack(spacing: HoursResultMetrics.unitGap) {
                FormTextField(
                    HoursText.rateLabel,
                    text: fieldText(data.pay.rateText, current: { $0.pay.rateText }, type: model.typeRate),
                    prompt: HoursText.ratePlaceholder, trailing: true
                )
                .font(Typography.bodySemibold)
                .monospacedDigit()
                .frame(width: HoursResultMetrics.rateWidth)
                .onSubmit { model.endRateEditing() }
                .disabled(!data.pay.isEnabled)
                .id(fieldIdentity)
                Text(verbatim: data.pay.rateUnit)
                    .font(Typography.body)
                    .foregroundStyle(Palette.text2)
            }
            .frame(height: HoursResultMetrics.controlHeight)
        }
        .fixedSize()
    }

    /// The caption over a control, which carries its name for VoiceOver itself.
    private func caption(_ text: String) -> some View {
        Text(verbatim: text)
            .font(Typography.callout)
            .foregroundStyle(Palette.text2)
            .accessibilityHidden(true)
    }

    // MARK: The invoice

    /// The buttons and the pill, and the text beside them where it has 220 points, otherwise under them. The pill goes
    /// on to a row of its own where the buttons leave it no room.
    private var invoice: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: HoursResultMetrics.invoiceGap) {
                invoiceButtons
                invoiceText
                    .frame(
                        minWidth: HoursResultMetrics.invoiceTextWidth,
                        idealWidth: HoursResultMetrics.invoiceTextWidth, maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: HoursResultMetrics.invoiceLineGap) {
                FlowLayout(spacing: HoursResultMetrics.invoiceGap, lineSpacing: HoursResultMetrics.invoiceLineGap) {
                    invoiceButtons
                }
                invoiceText
            }
        }
    }

    @ViewBuilder
    private var invoiceButtons: some View {
        ForEach(data.invoice.buttons, id: \.kind) { button in
            Button {
                Task { await model.act(button.kind) }
            } label: {
                HStack(spacing: HoursResultMetrics.plusGap) {
                    if button.kind == .create {
                        Image(systemName: "plus")
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: button.title)
                }
            }
            .buttonStyle(CapsuleButtonStyle(button.isPrimary ? .primary : .secondary))
            .disabled(!button.isEnabled)
            .accessibilityLabel(button.title)
        }
        if let pill = data.invoice.pill {
            Pill(pill.text, tone: pill.tone)
        }
    }

    private var invoiceText: some View {
        Text(verbatim: data.invoice.text)
            .font(Typography.callout)
            .foregroundStyle(data.invoice.textIsAttention ? Palette.orangeText : Palette.text2)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: The further hours

    private var extraHours: some View {
        let extra = data.extraHours
        return VStack(alignment: .leading, spacing: HoursResultMetrics.extraHoursGap) {
            caption(extra.label)
            HourStepperField(
                text: fieldText(extra.fieldText, current: { $0.extraHours.fieldText }, type: model.typeExtraHours),
                fieldLabel: extra.label,
                subtractLabel: HoursText.subtractExtraHour, addLabel: HoursText.addExtraHour,
                canSubtract: extra.canSubtract, canAdd: extra.canAdd,
                subtract: { model.changeExtraHours(by: -1) }, add: { model.changeExtraHours(by: 1) },
                submit: { model.endExtraHoursEditing() }
            )
            .id(fieldIdentity)
            Text(verbatim: extra.hint)
                .font(Typography.callout)
                .foregroundStyle(extra.hintIsAttention ? Palette.orangeText : Palette.text3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: HoursResultMetrics.extraHoursHintWidth, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(extra.label)
    }

    // MARK: The fields

    private var fieldIdentity: HoursFieldIdentity {
        HoursFieldIdentity(model: ObjectIdentifier(model), month: data.calendar.heading)
    }

    /// The text of a field of the shown month, read and typed as `HoursModel.fieldText(_:current:type:)` describes.
    private func fieldText(
        _ drawn: String, current: @escaping @MainActor (HoursData) -> String,
        type: @escaping @MainActor (String) -> Void
    ) -> Binding<String> {
        let month = data.calendar.heading
        return model.fieldText(drawn, current: { $0.calendar.heading == month ? current($0) : nil }, type: type)
    }
}
