import SwiftUI

/// The two sizes of the field of hours with its buttons: the one in the result card and the larger one in the detail
/// of a day.
nonisolated enum HourStepperSize: Sendable {
    /// 28 points high.
    case regular

    /// 32 points high.
    case large

    /// The height of the buttons and of the field, and the width of each button, in points.
    var height: CGFloat {
        switch self {
        case .regular: DesignMetrics.smallControlHeight
        case .large: DesignMetrics.regularControlHeight
        }
    }

    /// The width of the field, in points.
    var fieldWidth: CGFloat {
        switch self {
        case .regular: 56
        case .large: 72
        }
    }

    /// The size of the box of the minus and plus signs, in points.
    var symbolSide: CGFloat {
        switch self {
        case .regular: 12
        case .large: 14
        }
    }

    /// The space between the parts, in points.
    var spacing: CGFloat {
        switch self {
        case .regular: 6
        case .large: 8
        }
    }
}

/// A field of whole hours between a button that takes one away and a button that adds one: −, the field with its text
/// centred in title 3, the unit "h" and +. The text is the caller's and is read and written key by key. A button that
/// has nothing to do is disabled. A click anywhere in the box of the field, also beside and above its line of text,
/// gives it the focus. VoiceOver reads the field and the buttons under the labels the caller gives them.
struct HourStepperField: View {
    let text: Binding<String>
    let fieldLabel: String
    let subtractLabel: String
    let addLabel: String
    let canSubtract: Bool
    let canAdd: Bool
    var size = HourStepperSize.regular
    let subtract: () -> Void
    let add: () -> Void

    /// What Return in the field does.
    let submit: () -> Void

    /// Whether the field has the focus, which a click in its box gives it.
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: size.spacing) {
            button("minus", label: subtractLabel, isEnabled: canSubtract, action: subtract)
            field
            Text(verbatim: HoursText.hourUnit)
                .font(Typography.body)
                .foregroundStyle(Palette.text2)
                .accessibilityHidden(true)
            button("plus", label: addLabel, isEnabled: canAdd, action: add)
        }
    }

    private var field: some View {
        TextField("", text: text)
            .labelsHidden()
            .textFieldStyle(.plain)
            .multilineTextAlignment(.center)
            .font(Typography.title3)
            .monospacedDigit()
            .accessibilityLabel(fieldLabel)
            .focused($isFocused)
            .onSubmit(submit)
            .padding(.horizontal, 6)
            .frame(width: size.fieldWidth, height: size.height)
            .background { box }
    }

    /// The box of the field, which gives the field the focus when it is clicked beside its line of text. It is a button
    /// for the pointer alone, which the keyboard and VoiceOver pass by on their way to the field.
    private var box: some View {
        Button {
            isFocused = true
        } label: {
            RoundedRectangle(cornerRadius: DesignMetrics.controlRadius)
                .fill(Palette.bgCard)
                .strokeBorder(Palette.sepStrong)
                .contentShape(RoundedRectangle(cornerRadius: DesignMetrics.controlRadius))
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityHidden(true)
    }

    /// A round button with the sign `symbol`, in the faintest colour of text while it is disabled.
    private func button(
        _ symbol: String, label: String, isEnabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
                .fontWeight(.semibold)
                .frame(width: size.symbolSide, height: size.symbolSide)
                .foregroundStyle(isEnabled ? Palette.text : Palette.text4)
                .frame(width: size.height, height: size.height)
                .background(Palette.fill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }
}

extension HoursModel {
    /// The text of a field of Hodiny, which shows the month or the day it was drawn for. `current` reads the text of
    /// the field from the data of the screen, and gives nil once the screen no longer shows that month or day.
    ///
    /// The field is asked for its text also before it is drawn again after a key, as when Return comes right after the
    /// key, so the text is read from the data of now; `drawn`, the text it was drawn with, stands in only once another
    /// month or day is shown. What is typed is handed to `type` only while the field's month or day is shown: SwiftUI
    /// hands the text of a field back as its editing ends, which may be after another one has come.
    func fieldText(
        _ drawn: String, current: @escaping @MainActor (HoursData) -> String?,
        type: @escaping @MainActor (String) -> Void
    ) -> Binding<String> {
        Binding(
            get: { self.data.flatMap(current) ?? drawn },
            set: { typed in
                if self.data.flatMap(current) != nil {
                    type(typed)
                }
            })
    }
}
