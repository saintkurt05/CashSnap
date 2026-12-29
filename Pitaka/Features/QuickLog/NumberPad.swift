import SwiftUI

/// Large keys within reach of a thumb. Hold delete to clear.
struct NumberPad: View {
    let separator: String
    let press: (QuickLogModel.Key) -> Void
    let clear: () -> Void
    @State private var presses = 0

    private var rows: [[QuickLogModel.Key]] {
        [[1, 2, 3], [4, 5, 6], [7, 8, 9]].map { $0.map(QuickLogModel.Key.digit) } + [[.separator, .digit(0), .delete]]
    }

    var body: some View {
        Grid(horizontalSpacing: Space.s, verticalSpacing: Space.s) {
            ForEach(rows, id: \.self) { row in
                GridRow { ForEach(row, id: \.self, content: button) }
            }
        }
        .font(.title2.weight(.medium)).monospacedDigit()
        // The keys are already large, and growing them would push the form off screen.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .sensoryFeedback(.impact(weight: .light), trigger: presses)
    }

    private func button(_ key: QuickLogModel.Key) -> some View {
        Button { presses += 1; press(key) } label: {
            Group {
                switch key {
                case let .digit(digit): Text(digit, format: .number)
                case .separator: Text(separator).accessibilityLabel("Decimal point")
                case .delete: Image(systemName: "delete.left").accessibilityLabel("Delete")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(KeyStyle(isPlain: key == .delete || key == .separator))
        .simultaneousGesture(LongPressGesture().onEnded { _ in if key == .delete { presses += 1; clear() } })
    }
}

private struct KeyStyle: ButtonStyle {
    let isPlain: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                if configuration.isPressed { shape.fill(AppTheme.fill) } else if !isPlain { shape.fill(AppTheme.surface).shadow(color: AppTheme.shadow, radius: 1, y: 1) }
            }
            .overlay { if !isPlain { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AppTheme.hairline, lineWidth: 1) } }
    }
}

#if os(macOS)
extension View {
    /// The Mac's own number keys, in place of the pad.
    func typesAmount(isActive: Bool, separator: String, press: @escaping (QuickLogModel.Key) -> Void) -> some View {
        modifier(AmountTyping(isActive: isActive, separator: separator, press: press))
    }
}

private struct AmountTyping: ViewModifier {
    let isActive: Bool
    let separator: String
    let press: (QuickLogModel.Key) -> Void
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .focusable().focusEffectDisabled().focused($isFocused)
            .onAppear { isFocused = true }
            .onChange(of: isActive) { _, new in if new { isFocused = true } }
            .onKeyPress(phases: [.down, .repeat]) { key in
                guard isActive, key.modifiers.subtracting(.numericPad).isEmpty else { return .ignored }
                if key.key == .delete { press(.delete) } else if key.characters == separator || key.characters == "." { press(.separator) }
                else if let digit = Int(key.characters), key.characters.count == 1 { press(.digit(digit)) } else { return .ignored }
                return .handled
            }
    }
}
#endif

/// A single choice shown as a pill, such as a fee.
struct ChoiceChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).monospacedDigit().lineLimit(1)
                .padding(.horizontal, Space.m).frame(minWidth: 52, minHeight: 44)
                .choiceSurface(isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension View {
    /// Selected choices get a tint and an outline, so color is never the only sign.
    func choiceSurface(_ isSelected: Bool) -> some View {
        fontWeight(isSelected ? .semibold : .regular)
            .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .background(isSelected ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(AppTheme.surface), in: .rect(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(AppTheme.hairline), lineWidth: isSelected ? 1.5 : 1)
            }
            .contentShape(.rect)
    }
}
