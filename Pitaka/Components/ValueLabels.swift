import SwiftUI

/// 24h change. Arrow and sign carry the meaning; color only reinforces it.
struct ChangeLabel: View {
    let percent: Decimal?

    var body: some View {
        if let percent {
            // A change too small to show isn't a rise or a fall.
            let percent = abs(percent) < Decimal(5) / 1000 ? 0 : percent
            HStack(spacing: 2) {
                if percent != 0 { Image(systemName: percent > 0 ? "arrow.up" : "arrow.down").imageScale(.small).accessibilityHidden(true) }
                Text(Format.percentSigned(percent))
            }
            .foregroundStyle(percent > 0 ? AppTheme.gain : percent < 0 ? AppTheme.loss : AppTheme.muted)
            .monospacedDigit()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("24 hour change \(Format.percentSigned(percent))")
        } else {
            Text("No 24h data").foregroundStyle(AppTheme.muted)
        }
    }
}

struct SignedAmount: View {
    let text: String
    let value: Decimal
    var body: some View {
        Text(text).monospacedDigit().foregroundStyle(value > 0 ? AppTheme.gain : value < 0 ? AppTheme.loss : .primary)
    }
}

/// A label and value that stack instead of truncating at large text sizes.
struct ValueRow<Value: View>: View {
    let label: String
    @ViewBuilder var value: Value

    init(_ label: String, @ViewBuilder value: () -> Value) { self.label = label; self.value = value() }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                Spacer(minLength: Space.m)
                value.multilineTextAlignment(.trailing).environment(\.amountEdge, .trailing)
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(label)
                value.lineLimit(1).minimumScaleFactor(0.5)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

extension ValueRow where Value == Text {
    init(_ label: String, _ value: String) { self.init(label) { Text(value) } }
}

/// Name on the left, numbers on the right. Stacks at accessibility sizes so amounts never wrap mid-number.
struct AdaptiveRow<Leading: View, Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.xs) {
                leading
                VStack(alignment: .leading, spacing: 2) { trailing }.lineLimit(1).minimumScaleFactor(0.5)
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) { leading }
                Spacer(minLength: Space.s)
                VStack(alignment: .trailing, spacing: 2) { trailing }.environment(\.amountEdge, .trailing)
            }
        }
    }
}

struct TagLabel: View {
    let text: String
    var color: Color = AppTheme.muted
    var body: some View {
        Text(text).font(.caption).lineLimit(1).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.12), in: .rect(cornerRadius: 5))
    }
}

/// An icon right beside its text. Lists otherwise give icons a wide column. The largest text sizes need the room for the words.
struct CompactLabelStyle: LabelStyle {
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            if !typeSize.isAccessibilitySize { configuration.icon }
            configuration.title
        }
    }
}
extension LabelStyle where Self == CompactLabelStyle { static var compact: CompactLabelStyle { CompactLabelStyle() } }
