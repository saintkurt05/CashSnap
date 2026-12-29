import SwiftUI

/// A labeled number in a form, with its unit and a hint when it can't be read.
struct NumberField: View {
    let label: String
    var unit = ""
    var prompt = "0"
    @Binding var text: String
    var isTyping: FocusState<Bool>.Binding
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            // Beside its label, a number at the largest sizes would lose its digits.
            if typeSize.isAccessibilitySize { Text(label).accessibilityHidden(true) }
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                if !typeSize.isAccessibilitySize { Text(label).accessibilityHidden(true) }
                TextField(prompt, text: $text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                    .focused(isTyping).accessibilityLabel(unit.isEmpty ? label : "\(label), \(unit)")
                if !unit.isEmpty { Text(unit).foregroundStyle(AppTheme.muted).accessibilityHidden(true) }
            }
            if !text.trimmed.isEmpty, Format.parse(text) == nil {
                Text("Use numbers only, like 1250.50").font(.footnote).foregroundStyle(AppTheme.caution)
            }
        }
    }
}
