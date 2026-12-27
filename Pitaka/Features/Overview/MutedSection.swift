import SwiftUI

extension Section where Parent == Text, Content: View, Footer == EmptyView {
    /// A titled section whose heading meets 4.5:1 on the canvas. The system gray doesn't.
    init(muted title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content, header: { Text(title).foregroundStyle(AppTheme.muted) })
    }
}
