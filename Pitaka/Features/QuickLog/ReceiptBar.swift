import CoreTransferable
import PhotosUI
import SwiftUI

/// Fills the logging sheet from a receipt screenshot: paste it, or pick it from Photos.
struct ReceiptBar: View {
    let model: QuickLogModel
    let openMessages: ([String]) -> Void
    @State private var importer: ReceiptImporter
    @State private var picked: PhotosPickerItem?
    @State private var pasted: PastedReceipt?
    @State private var choosesFile = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: QuickLogModel, importer: ReceiptImporter = ReceiptImporter(), openMessages: @escaping ([String]) -> Void) {
        self.model = model
        self.openMessages = openMessages
        _importer = State(initialValue: importer)
    }

    var body: some View {
        // Remove stays beside the result; only the two import buttons need a row of their own.
        let layout = typeSize.isAccessibilitySize && !isFilled ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s)) : AnyLayout(HStackLayout(spacing: Space.s))
        layout {
            status.frame(maxWidth: .infinity, alignment: .leading)
            if case .read = importer.state {
                Button("Remove receipt", systemImage: "xmark") { importer.clear(); model.removeReceipt() }
                    .labelStyle(.iconOnly).foregroundStyle(AppTheme.muted).frame(width: 44, height: 44).contentShape(.rect)
            } else {
                HStack(spacing: Space.s) { sources }.disabled(importer.state == .reading)
            }
        }
        .padding(.leading, Space.l).padding(.trailing, Space.s).padding(.vertical, Space.xs)
        .frame(minHeight: 52)
        // Any larger and it pushes the amount off the screen.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .themedCard()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: importer.state)
        .sensoryFeedback(trigger: importer.state) { _, new in
            switch new {
            case .read: .success
            case .failed: .warning
            case .idle, .reading: nil
            }
        }
        .onChange(of: importer.state) { _, new in
            switch new {
            case let .read(receipt): AccessibilityNotification.Announcement("\(title(receipt)). \(detail(receipt))").post()
            case let .failed(message): AccessibilityNotification.Announcement(message).post()
            case .idle, .reading: break
            }
        }
        #if os(macOS)
        .dropDestination(for: PastedReceipt.self) { items, _ in
            pasted = items.first
            return !items.isEmpty
        }
        #endif
        // Tasks tied to the view, so closing the sheet stops the reading.
        .task(id: pasted) {
            guard let receipt = pasted else { return }
            await read { receipt.data }
            // Only afterwards, because changing it stops this task. Lets go of the picture.
            if !Task.isCancelled { pasted = nil }
        }
        .task(id: picked) {
            guard let item = picked else { return }
            await read { try await item.loadTransferable(type: PastedReceipt.self)?.data }
            // Cleared so the same photo can be picked again.
            if !Task.isCancelled { picked = nil }
        }
    }

    private func read(_ load: () async throws -> Data?) async {
        guard let receipt = await importer.run(load) else { return }
        if receipt.messages.isEmpty { model.apply(receipt) } else { openMessages(receipt.messages) }
    }

    // MARK: Parts

    @ViewBuilder private var sources: some View {
        #if os(macOS)
        Button("Import file", systemImage: "doc.badge.plus") { choosesFile = true }.labelStyle(.titleAndIcon).buttonBorderShape(.capsule)
            .help("Read a receipt from a picture or PDF")
            .fileImporter(isPresented: $choosesFile, allowedContentTypes: [.image, .pdf]) { result in
                // An empty picture reads as one that can't be opened, and says so.
                pasted = (try? result.get()).map(PastedReceipt.init(contentsOf:)) ?? PastedReceipt(data: Data())
            }
        #endif
        // The system's own button reads the clipboard without asking each time, and dims when it holds no image.
        PasteButton(payloadType: PastedReceipt.self) { items in Task { @MainActor in pasted = items.first } }
            .labelStyle(.titleAndIcon).buttonBorderShape(.capsule).tint(AppTheme.action)
            .accessibilityHint("Fills in this entry from a copied receipt screenshot")
        PhotosPicker(selection: $picked, matching: .images, preferredItemEncoding: .current) {
            Image(systemName: "photo.on.rectangle").foregroundStyle(AppTheme.ink).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Choose a receipt from Photos")
    }

    @ViewBuilder private var status: some View {
        switch importer.state {
        case .idle:
            Text(Platform.isMac ? "Fill from a receipt, or drop one here" : "Fill from a receipt").font(.subheadline).foregroundStyle(AppTheme.muted)
        case .reading:
            HStack(spacing: Space.s) {
                ProgressView()
                Text("Reading receipt").font(.subheadline).foregroundStyle(AppTheme.muted)
            }
        case let .read(receipt):
            let needsCheck = needsCheck(receipt)
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(receipt)).font(.subheadline.weight(.semibold))
                    Text(detail(receipt)).font(.footnote).foregroundStyle(needsCheck ? AppTheme.caution : AppTheme.muted)
                }
            } icon: {
                Image(systemName: needsCheck ? "exclamationmark.triangle" : "checkmark.circle.fill")
                    .foregroundStyle(needsCheck ? AppTheme.caution : AppTheme.gain)
            }
            .accessibilityElement(children: .combine)
        case let .failed(message):
            Text(message).font(.footnote).foregroundStyle(AppTheme.caution)
        }
    }

    // MARK: Words

    private var isFilled: Bool { if case .read = importer.state { true } else { false } }
    private func needsCheck(_ receipt: ParsedReceipt) -> Bool { receipt.confidence != .high || model.loggedBefore != nil || model.receiptAccountIsMissing || needsWallet(receipt) }

    /// A cash-in whose message doesn't say which wallet it went to.
    private func needsWallet(_ receipt: ParsedReceipt) -> Bool { receipt.cashIn != nil && model.mode == .transfer && model.destination == nil }

    private func title(_ receipt: ParsedReceipt) -> String { receipt.provider == .unknown ? "Filled from receipt" : "Filled from \(receipt.provider.name)" }

    private func detail(_ receipt: ParsedReceipt) -> String {
        if let row = model.loggedBefore { return "Already logged for \(row.date.formatted(.dateTime.month(.abbreviated).day()))." }
        if model.receiptAccountIsMissing { return "No \(receipt.provider.name) account here. Choose one." }
        if needsWallet(receipt) { return "Choose the wallet it went to." }
        if receipt.confidence != .high {
            let missing = [receipt.referenceNumber == nil ? "reference" : nil, receipt.transactionDate == nil ? "date" : nil].compactMap { $0 }
            return missing.isEmpty ? "Check the amount and accounts." : "Check it over. No \(missing.formatted(.list(type: .or))) found."
        }
        return model.mode == .transfer && receipt.cashIn == nil ? "Sent to someone else? Choose Expense." : "Check it, then save."
    }
}

/// An image on its way to being read. Kept in memory only.
struct PastedReceipt: Transferable, Equatable, Sendable {
    let id = UUID()
    let data: Data

    init(data: Data) { self.data = data }
    /// Reads a file the person picked or dropped. One that can't be opened reads as an unreadable picture.
    init(contentsOf url: URL) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        data = (try? Data(contentsOf: url)) ?? Data()
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { PastedReceipt(data: $0) }
        DataRepresentation(importedContentType: .pdf) { PastedReceipt(data: $0) }
        #if os(macOS)
        // A file dragged from Finder.
        ProxyRepresentation { (url: URL) in PastedReceipt(contentsOf: url) }
        #endif
    }
    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}
