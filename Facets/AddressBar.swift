import AppKit
import SwiftUI

/// Settings › General › Show full website address.
enum AddressField {
    static let showsFullAddressKey = "showsFullAddress"
}

/// The toolbar's address field: it shows the site, centred, until it's clicked or ⌘L, then the full
/// address, all selected. Return opens it, Esc puts the address back. While pages load, a thin line along the field's
/// bottom edge shows the slowest pane's progress, and its button stops them; otherwise the button
/// reloads every pane. Beside it, Close Page closes the site and the panes show their blueprints again.
struct AddressBar: View {
    @Environment(Facets.self) private var facets
    @AppStorage(AddressField.showsFullAddressKey) private var showsFullAddress = false
    /// The window's width: the field grows with the window, up to `widths.upperBound`.
    let windowWidth: CGFloat
    @State private var text = ""
    @State private var editing = false

    private static let widths: ClosedRange<CGFloat> = 280...640
    /// What the toolbar holds on each side of the field (window buttons and Back/Forward, or + and the buttons beside
    /// it), measured, with a gap; the field stays centred between them.
    private static let toolbarSide: CGFloat = 190

    private static let height: CGFloat = 30
    /// Room on each side of the text for Reload and Close Page; the same on both sides keeps the site centred.
    private static let sideRoom: CGFloat = 50
    /// While typing, the buttons are hidden and the text starts just after the magnifier.
    private static let editingSideRoom: CGFloat = 28
    // The progress line: its thickness and its inset from the field's sides and bottom.
    private static let progressHeight: CGFloat = 3
    private static let progressInset: CGFloat = 9
    private static let progressBottom: CGFloat = 3

    var body: some View {
        ZStack {
            AddressTextField(text: $text, fullAddress: facets.url?.absoluteString ?? "", centered: !editing, focusRequests: facets.addressRequests) { editing in
                self.editing = editing
                showAddress(editing: editing)
            } submit: {
                facets.open(text)
            } cancel: {
                showAddress(editing: editing)
            }
            .padding(.horizontal, editing ? Self.editingSideRoom : Self.sideRoom)

            HStack {
                if editing || facets.url == nil {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
                Spacer()
                if !editing && facets.url != nil {
                    if facets.loadProgress.isEmpty {
                        Button("Reload All Panes", systemImage: "arrow.clockwise", action: facets.reload)
                            .help("Reload All Panes")
                    } else {
                        Button("Stop", systemImage: "xmark", action: facets.stopLoading)
                            .help("Stop")
                    }
                    Button("Close Page", systemImage: "xmark.circle.fill") { facets.url = nil }
                        .foregroundStyle(.secondary)
                        .help("Close Page")
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .padding(.horizontal, 10)
        }
        .font(.system(size: 13))
        .frame(height: Self.height)
        // Progress: a thin line along the inside of the field's bottom edge, growing from the left.
        .overlay(alignment: .bottomLeading) {
            if let slowest = facets.loadProgress.values.min() {
                GeometryReader { geometry in
                    let track = geometry.size.width - Self.progressInset * 2
                    Capsule()
                        .fill(.tint)
                        .frame(width: max(track * slowest, Self.progressHeight * 2), height: Self.progressHeight)
                        .offset(x: Self.progressInset, y: geometry.size.height - Self.progressHeight - Self.progressBottom)
                        .animation(.easeOut(duration: 0.25), value: slowest)
                }
                .allowsHitTesting(false)
            }
        }
        .frame(width: min(max(windowWidth - Self.toolbarSide * 2, Self.widths.lowerBound), Self.widths.upperBound))
        .onChange(of: facets.url) { showAddress(editing: editing) }
        .onChange(of: showsFullAddress) { showAddress(editing: editing) }
        .onAppear { showAddress(editing: editing) }
    }

    /// Takes the editing state as it is now; the state property may not have caught up inside the field's callbacks.
    private func showAddress(editing: Bool) {
        text = editing || showsFullAddress ? (facets.url?.absoluteString ?? "") : (facets.siteName ?? "")
    }
}

/// An AppKit text field, because SwiftUI's can't select its whole text when it's clicked.
private struct AddressTextField: NSViewRepresentable {
    @Binding var text: String
    /// What the field holds while it's being edited.
    let fullAddress: String
    let centered: Bool
    /// File › Open Location requests; each new one focuses the field.
    let focusRequests: Int
    let editingChanged: (Bool) -> Void
    let submit: () -> Void
    let cancel: () -> Void

    final class Field: NSTextField {
        var fullAddress = ""
        var focused: (() -> Void)?

        override func becomeFirstResponder() -> Bool {
            // The full address goes in first, left-aligned, so the selection below covers all of it; an editing field
            // keeps the alignment it started with.
            stringValue = fullAddress
            alignment = .left
            guard super.becomeFirstResponder() else { return false }
            focused?()
            // After the click has placed the cursor, the whole address is selected, ready to type over.
            DispatchQueue.main.async { self.currentEditor()?.selectAll(nil) }
            return true
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: AddressTextField
        var focusRequests: Int

        init(_ parent: AddressTextField) {
            self.parent = parent
            focusRequests = parent.focusRequests
        }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField {
                parent.text = field.stringValue
            }
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            parent.editingChanged(false)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.submit()
            case #selector(NSResponder.cancelOperation(_:)):
                parent.cancel()
            default:
                return false
            }
            control.window?.makeFirstResponder(nil)
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.font = .systemFont(ofSize: 13)
        field.placeholderString = "Search or enter website name"
        field.delegate = context.coordinator
        field.focused = { [weak coordinator = context.coordinator] in coordinator?.parent.editingChanged(true) }
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        field.fullAddress = fullAddress
        if field.stringValue != text {
            field.stringValue = text
        }
        field.alignment = centered ? .center : .left
        if focusRequests != context.coordinator.focusRequests {
            context.coordinator.focusRequests = focusRequests
            field.window?.makeFirstResponder(field)
        }
    }
}
