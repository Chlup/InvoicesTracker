import SwiftUI

/// The sizes of the detail of a day that the shared parts do not set themselves, in points.
private nonisolated enum HoursDayMetrics {
    /// The space between the label, the field, the quick choices and the hint.
    static let inputSpacing: CGFloat = 10

    /// The space between two quick choices.
    static let choiceGap: CGFloat = 6
}

/// What tells the field of one day from that of another, so that a field never hands its text to another day.
private nonisolated struct HoursDayIdentity: Hashable {
    var model: ObjectIdentifier
    var day: CivilDate
}

/// The detail of the selected day of Hodiny: a detail panel with the day, what kind of day it is and the ✕ that closes
/// it, the hours of the day, and under a hairline the field of its deviation with the buttons beside it, the quick
/// choices and the hint.
///
/// The field is the model's to keep: each key is handed to it, and it is told when the editing ends. A field belongs
/// to one day and one model, and what it hands back once another day is shown is dropped.
///
/// VoiceOver reads the panel as the group "Detail dne" and the choices as a group.
struct HoursDayPanel: View {
    let day: HoursData.Day
    let model: HoursModel

    var body: some View {
        DetailPanel(
            title: day.title, pill: (text: day.pill.text, tone: day.pill.tone), closeLabel: HoursText.closeDay,
            close: { model.closeDay() }
        ) {
            DetailFigure(label: HoursText.worked, figure: day.hours, context: day.context)
            DetailSection(spacing: HoursDayMetrics.inputSpacing) {
                Text(verbatim: day.fieldLabel)
                    .font(Typography.bodySemibold)
                    .foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                field
                quickChoices
                Text(verbatim: day.hint)
                    .font(Typography.callout)
                    .foregroundStyle(day.hintIsAttention ? Palette.orangeText : Palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityLabel(HoursText.dayName)
        .onTextFieldEditingEnded {
            model.endDeviationEditing()
        }
    }

    private var field: some View {
        let shown = day.day
        return HourStepperField(
            text: model.fieldText(
                day.fieldText, current: { $0.day?.day == shown ? $0.day?.fieldText : nil }, type: model.typeDeviation),
            fieldLabel: day.fieldLabel, subtractLabel: HoursText.subtractHour, addLabel: HoursText.addHour,
            canSubtract: day.canSubtract, canAdd: day.canAdd, size: .large,
            subtract: { model.changeDeviation(by: -1) }, add: { model.changeDeviation(by: 1) },
            submit: { model.endDeviationEditing() }
        )
        .id(HoursDayIdentity(model: ObjectIdentifier(model), day: day.day))
    }

    private var quickChoices: some View {
        FlowLayout(spacing: HoursDayMetrics.choiceGap) {
            ForEach(day.quickChoices, id: \.title) { choice in
                FilterChip(choice.title, isSelected: choice.isSelected) {
                    model.setDeviation(choice.hours)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(HoursText.quickChoices)
    }
}
