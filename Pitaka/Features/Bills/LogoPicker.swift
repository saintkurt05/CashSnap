import PhotosUI
import SwiftUI

/// The bill editor's logo section: how the badge will look, and what it can be.
struct LogoPicker: View {
    @Bindable var model: BillEditorModel
    @State private var picked: PhotosPickerItem?

    var body: some View {
        let isImporting = model.isImportingLogo
        Section {
            HStack(spacing: Space.m) {
                SubscriptionLogoBadge(badge: model.badge, side: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Logo")
                    Text(model.title(of: model.logo)).font(.subheadline).foregroundStyle(AppTheme.muted)
                }
            }
            .accessibilityElement(children: .combine)
            strip
            PhotosPicker(selection: $picked, matching: .images, preferredItemEncoding: .current) {
                HStack(spacing: Space.s) {
                    Label("Choose from Photos", systemImage: "photo")
                    if isImporting { Spacer(minLength: Space.s); ProgressView() }
                }
            }
            .disabled(isImporting)
            if model.importedLogo != nil { Button("Remove photo", systemImage: "trash") { model.removeImportedLogo() }.tint(AppTheme.loss) }
        } footer: {
            if let message = model.logoError { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(AppTheme.caution) }
        }
        .task(id: picked) {
            guard let item = picked else { return }
            await model.importLogo { try await item.loadTransferable(type: Data.self) }
            // Cleared so the same photo can be picked again.
            if !Task.isCancelled { picked = nil }
        }
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.s) {
                ForEach(model.logoChoices, id: \.self) { choice in
                    let isSelected = model.logo == choice
                    Button { model.logo = choice } label: { LogoTile(badge: model.badge(showing: choice), isSelected: isSelected) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(model.title(of: choice))
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, Space.l).padding(.vertical, Space.s)
        }
        .scrollIndicators(.hidden)
        .listRowInsets(EdgeInsets())
        .sensoryFeedback(.selection, trigger: model.logo)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Logo choices")
    }
}

/// The ring and the check mark show the choice, so color is never the only sign.
private struct LogoTile: View {
    let badge: BillBadge
    let isSelected: Bool

    var body: some View {
        SubscriptionLogoBadge(badge: badge, side: 44)
            .selectionRing(isSelected)
    }
}

extension View {
    /// A ring and a check mark, for a square logo that can be chosen.
    func selectionRing(_ isSelected: Bool) -> some View {
        padding(5)
            .overlay { if isSelected { RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(.tint, lineWidth: 2) } }
            .overlay(alignment: .bottomTrailing) {
                if isSelected {
                    Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(AnyShapeStyle(AppTheme.surface), AnyShapeStyle(.tint))
                        .font(.system(size: 18)).background(AppTheme.surface, in: .circle).offset(x: 3, y: 3)
                }
            }
            .contentShape(.rect)
    }
}
