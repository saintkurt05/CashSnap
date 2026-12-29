#if os(iOS)
import SwiftUI

extension SearchFieldPlacement {
    /// The search field stays under the title.
    static var alwaysShown: SearchFieldPlacement { .navigationBarDrawer(displayMode: .always) }
}
#endif

#if os(macOS)
import SwiftUI

// iPhone-only names the shared screens use, given their Mac meaning, or none.

enum MacTitleDisplayMode { case automatic, inline, large }
enum MacCapitalization { case never, words, sentences, characters }
enum MacKeyboard { case decimalPad, numberPad }
enum MacContentType { case name }
enum MacSectionSpacing { case compact }

extension View {
    func navigationBarTitleDisplayMode(_ mode: MacTitleDisplayMode) -> some View { self }
    func textInputAutocapitalization(_ style: MacCapitalization) -> some View { self }
    func keyboardType(_ type: MacKeyboard) -> some View { self }
    func textContentType(_ type: MacContentType) -> some View { self }
    func listSectionSpacing(_ spacing: CGFloat) -> some View { self }
    func listSectionSpacing(_ spacing: MacSectionSpacing) -> some View { self }
}

extension ToolbarItemPlacement {
    static var topBarLeading: ToolbarItemPlacement { .automatic }
    static var topBarTrailing: ToolbarItemPlacement { .primaryAction }
}

extension SearchFieldPlacement {
    static var alwaysShown: SearchFieldPlacement { .toolbar }
}

extension PickerStyle where Self == MenuPickerStyle {
    static var navigationLink: MenuPickerStyle { .menu }
}
#endif
