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
/// has nothing to do is disabled. VoiceOver reads the field and the buttons under the labels the caller gives them.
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
            .onSubmit(submit)
            .padding(.horizontal, 6)
            .frame(width: size.fieldWidth, height: size.height)
            .background(Palette.bgCard, in: RoundedRectangle(cornerRadius: DesignMetrics.controlRadius))
            .overlay(RoundedRectangle(cornerRadius: DesignMetrics.controlRadius).strokeBorder(Palette.sepStrong))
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
