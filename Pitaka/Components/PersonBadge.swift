import SwiftUI

/// A person's initials. Decorative: the name sits beside it.
struct PersonBadge: View {
    let person: DebtPerson

    var body: some View {
        Text(person.initials).font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.muted)
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: 40, height: 40).background(AppTheme.fill, in: .circle)
            .dynamicTypeSize(...DynamicTypeSize.xLarge).accessibilityHidden(true)
    }
}
