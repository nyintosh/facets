import AppKit
import SwiftUI

/// Settings › General › Show full website address.
enum AddressField {
    static let showsFullAddressKey = "showsFullAddress"
}

/// The toolbar's address field: it shows the site, centred, until it's clicked or ⌘L, then the full address, all
/// selected; when editing ends, the site slides back to the centre, as in Safari. Return opens it, Esc puts the
/// address back. While typing, the pages opened before are suggested under the field and the best one completes the
/// text. While pages load, a thin line along the field's bottom edge shows the slowest pane's progress, and its
/// button stops them; otherwise the button reloads every pane. Beside it, Close Page closes the site and the panes show their blueprints again.
struct AddressBar: View {
    @Environment(Facets.self) private var facets
    @AppStorage(AddressField.showsFullAddressKey) private var showsFullAddress = false
    /// The window's width: the field grows with the window, up to `widths.upperBound`.
    let windowWidth: CGFloat
    @State private var text = ""
    @State private var editing = false
    /// The loading line's length and opacity. It lags the panes' progress so it can finish as Safari's does: run to
    /// the end, then fade, after the last pane has loaded.
    @State private var shownProgress: Double?
    @State private var progressOpacity = 1.0
    /// The line is running to the end or fading after a load finished.
    @State private var finishing = false
    /// Counts loads, so a fade that finishes after a new load started leaves that load's line alone.
    @State private var loads = 0

    private static let widths: ClosedRange<CGFloat> = 280...640
    /// What the toolbar holds on each side of the field (window buttons and Back/Forward, or + and the buttons beside
    /// it), measured, with a gap; the field stays centred between them.
    private static let toolbarSide: CGFloat = 190

    fileprivate static let height: CGFloat = 30
    /// Room on each side of the text for Reload and Close Page; the same on both sides keeps the site centred.
    private static let sideRoom: CGFloat = 50
    /// While typing, the buttons are hidden and the text starts just after the magnifier.
    fileprivate static let editingSideRoom: CGFloat = 28
    /// The site sliding back to the centre when editing ends, timed from Safari's.
    private static let recentre = Animation.smooth(duration: 0.35)
    // The progress line: its thickness and its inset from the field's sides and bottom.
    private static let progressHeight: CGFloat = 3
    private static let progressInset: CGFloat = 9
    private static let progressBottom: CGFloat = 3

    var body: some View {
        ZStack {
            // At rest the field is clear and this shows the site in its place, because a text field's alignment
            // can't animate. Editing starts at once; when it ends, the site fades in where the typed text was and
            // slides back to the centre.
            HStack(spacing: 6) {
                // The site's own icon goes with its name.
                if let icon = facets.favicons.icon(for: facets.url) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: Favicons.side, height: Favicons.side)
                        .clipShape(.rect(cornerRadius: 3))
                }
                Text(facets.url == nil ? AddressTextField.placeholder : (showsFullAddress ? facets.url?.absoluteString : facets.siteName) ?? "")
                    .foregroundStyle(facets.url == nil ? .tertiary : .primary)
                    .lineLimit(1)
            }
                .frame(maxWidth: .infinity, alignment: editing ? .leading : .center)
                .padding(.horizontal, (editing ? Self.editingSideRoom : Self.sideRoom) + AddressTextField.textInset)
                .opacity(editing ? 0 : 1)
                .animation(editing ? nil : Self.recentre, value: editing)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            AddressTextField(text: $text, fullAddress: facets.url?.absoluteString ?? "", shown: editing, history: facets.history, favicons: facets.favicons, focusRequests: facets.addressRequests) { editing in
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
                        .transition(.opacity)
                }
                Spacer()
                if !editing && facets.url != nil {
                    // One button whose symbol turns between Reload and Stop.
                    Button(loading ? "Stop" : "Reload All Panes", systemImage: loading ? "xmark" : "arrow.clockwise") {
                        if loading {
                            facets.stopLoading()
                        } else {
                            facets.reload()
                        }
                    }
                        .contentTransition(.symbolEffect(.replace))
                        .help(loading ? "Stop" : "Reload All Panes")
                        .transition(.opacity)
                    Button("Close Page", systemImage: "xmark.circle.fill") { facets.url = nil }
                        .foregroundStyle(.secondary)
                        .help("Close Page")
                        .transition(.opacity)
                }
            }
            .labelStyle(.iconTarget(22))
            .buttonStyle(.borderless)
            .padding(.horizontal, 10)
            .animation(editing ? nil : Motion.quick, value: editing)
            .animation(Motion.quick, value: facets.url == nil)
            .animation(Motion.quick, value: loading)
        }
        .font(.system(size: 13))
        .frame(height: Self.height)
        // Progress: a thin line along the inside of the field's bottom edge, growing from the left.
        .overlay(alignment: .bottomLeading) {
            if let shownProgress {
                GeometryReader { geometry in
                    let track = geometry.size.width - Self.progressInset * 2
                    Capsule()
                        .fill(.tint)
                        .frame(width: max(track * shownProgress, Self.progressHeight * 2), height: Self.progressHeight)
                        .offset(x: Self.progressInset, y: geometry.size.height - Self.progressHeight - Self.progressBottom)
                }
                .opacity(progressOpacity)
                .allowsHitTesting(false)
            }
        }
        .onChange(of: facets.loadProgress.values.min()) { _, slowest in follow(slowest) }
        .frame(width: min(max(windowWidth - Self.toolbarSide * 2, Self.widths.lowerBound), Self.widths.upperBound))
        .onChange(of: facets.url) { showAddress(editing: editing) }
        .onChange(of: showsFullAddress) { showAddress(editing: editing) }
        .onAppear { showAddress(editing: editing) }
    }

    /// Takes the editing state as it is now; the state property may not have caught up inside the field's callbacks.
    private var loading: Bool {
        !facets.loadProgress.isEmpty
    }

    private func follow(_ slowest: Double?) {
        if let slowest {
            if shownProgress == nil || finishing {
                // A new load: the line starts again from where this load is, at full strength.
                loads += 1
                finishing = false
                shownProgress = slowest
                progressOpacity = 1
            } else {
                withAnimation(.easeOut(duration: 0.25)) { shownProgress = slowest }
            }
            return
        }
        guard shownProgress != nil else { return }
        let load = loads
        finishing = true
        withAnimation(.easeOut(duration: 0.2)) {
            shownProgress = 1
        } completion: {
            guard load == loads else { return }
            withAnimation(.easeOut(duration: 0.3)) {
                progressOpacity = 0
            } completion: {
                guard load == loads else { return }
                shownProgress = nil
                progressOpacity = 1
                finishing = false
            }
        }
    }

    private func showAddress(editing: Bool) {
        text = editing || showsFullAddress ? (facets.url?.absoluteString ?? "") : (facets.siteName ?? "")
    }
}

/// An AppKit text field, because SwiftUI's can't select its whole text when it's clicked.
private struct AddressTextField: NSViewRepresentable {
    static let placeholder = "Search or enter website name"
    /// How far the field's text sits in from its edge.
    static let textInset: CGFloat = 2

    @Binding var text: String
    /// What the field holds while it's being edited.
    let fullAddress: String
    /// Clear at rest, so the site under it shows; it still takes the click that starts editing.
    let shown: Bool
    let history: History
    let favicons: Favicons
    /// File › Open Location requests; each new one focuses the field.
    let focusRequests: Int
    let editingChanged: (Bool) -> Void
    let submit: () -> Void
    let cancel: () -> Void

    final class Field: NSTextField {
        var fullAddress = ""
        var focused: (() -> Void)?
        /// A focus request not taken yet: a new tab's field asks before it's in its window, or before that window is
        /// key, and AppKit would drop it.
        var wantsFocus = false
        private var keyObserver: NSObjectProtocol?

        func focusIfWanted() {
            guard wantsFocus, let window, window.isKeyWindow, window.makeFirstResponder(self) else { return }
            wantsFocus = false
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            keyObserver.map(NotificationCenter.default.removeObserver)
            keyObserver = window.map { window in
                NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.focusIfWanted() }
                }
            }
            focusIfWanted()
        }

        override func becomeFirstResponder() -> Bool {
            // The full address goes in first, so the selection below covers all of it.
            stringValue = fullAddress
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
        let suggestions = AddressSuggestions()
        /// The last key deleted text, so the text isn't completed again straight after.
        var deleting = false

        init(_ parent: AddressTextField) {
            self.parent = parent
            focusRequests = parent.focusRequests
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField, let window = field.window else { return }
            let typed = field.stringValue
            var text = typed
            // The best page completes what's typed, the added part selected so the next key replaces it; not while
            // deleting, nor while an input method is composing.
            if !deleting, let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText(), let completion = parent.history.completion(for: typed) {
                text = typed + completion.dropFirst(typed.count)
                editor.string = text
                editor.selectedRange = NSRange(location: (typed as NSString).length, length: (text as NSString).length - (typed as NSString).length)
            }
            deleting = false
            parent.text = text
            // Under the field's capsule, which is wider than the field by the room on its sides.
            let frame = field.convert(field.bounds, to: nil)
            let capsule = NSRect(x: frame.minX - AddressBar.editingSideRoom, y: frame.midY - AddressBar.height / 2, width: frame.width + AddressBar.editingSideRoom * 2, height: AddressBar.height)
            suggestions.favicons = parent.favicons
            suggestions.choose = { [weak self, weak field] visit in
                self?.parent.text = visit.url.absoluteString
                self?.parent.submit()
                field?.window?.makeFirstResponder(nil)
            }
            suggestions.show(parent.history.suggestions(for: typed), under: capsule, in: window)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            suggestions.hide()
            parent.editingChanged(false)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                parent.submit()
            case #selector(NSResponder.cancelOperation(_:)):
                // Like Safari, Esc first closes the suggestions, then puts the address back.
                if suggestions.isShown {
                    suggestions.hide()
                    return true
                }
                parent.cancel()
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
                // The arrow keys move through the suggestions; the field shows the selected page's address.
                guard suggestions.isShown, let visit = suggestions.move(by: selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1) else { return false }
                textView.string = visit.url.absoluteString
                parent.text = visit.url.absoluteString
                return true
            default:
                deleting = NSStringFromSelector(selector).hasPrefix("delete")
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
        field.placeholderString = Self.placeholder
        field.alphaValue = 0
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
        field.alphaValue = shown ? 1 : 0
        if focusRequests != context.coordinator.focusRequests {
            context.coordinator.focusRequests = focusRequests
            field.wantsFocus = true
            field.focusIfWanted()
        }
    }
}
