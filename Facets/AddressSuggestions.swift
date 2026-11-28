import AppKit
import SwiftUI

/// The pages suggested for what's typed in the address field, in a panel under it, like Safari's. The field keeps
/// the keyboard; the arrow keys move through the list from there.
@Observable
final class AddressSuggestions {
    var visits: [Visit] = []
    var selected: Int?
    /// The sites' icons, for the rows.
    @ObservationIgnored var favicons: Favicons?
    @ObservationIgnored var choose: (Visit) -> Void = { _ in }

    @ObservationIgnored private var panel: NSPanel?

    private static let gap: CGFloat = 6
    private static let fade: TimeInterval = 0.12

    var isShown: Bool {
        panel != nil
    }

    /// Shows the pages under a rectangle of a window (the address field's capsule), as wide as it; none hides the panel.
    func show(_ visits: [Visit], under anchor: NSRect, in window: NSWindow) {
        self.visits = visits
        selected = nil
        guard !visits.isEmpty else {
            hide()
            return
        }
        let panel = self.panel ?? makePanel(in: window)
        let width = anchor.width
        let height = (panel.contentView as? NSHostingView<AddressSuggestionList>)?.fittingSize.height ?? 0
        let origin = window.convertPoint(toScreen: NSPoint(x: anchor.minX, y: anchor.minY - Self.gap - height))
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: true)
    }

    func hide() {
        guard let panel else { return }
        self.panel = nil
        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = Self.fade
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated {
                panel.parent?.removeChildWindow(panel)
                panel.orderOut(nil)
            }
        }
    }

    /// Moves the selection down or up, stopping at the ends; returns the page now selected.
    func move(by step: Int) -> Visit? {
        guard !visits.isEmpty else { return nil }
        let next = selected.map { $0 + step } ?? (step > 0 ? 0 : visits.count - 1)
        selected = min(max(next, 0), visits.count - 1)
        return selected.map { visits[$0] }
    }

    private func makePanel(in window: NSWindow) -> NSPanel {
        // It never takes the keyboard, so typing stays in the address field.
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.contentView = NSHostingView(rootView: AddressSuggestionList(suggestions: self))
        panel.alphaValue = 0
        window.addChildWindow(panel, ordered: .above)
        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = Self.fade
            panel.animator().alphaValue = 1
        }
        self.panel = panel
        return panel
    }
}

struct AddressSuggestionList: View {
    let suggestions: AddressSuggestions
    @State private var hovered: Visit.ID?

    private static let rowHeight: CGFloat = 30
    private static let padding: CGFloat = 6

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(suggestions.visits.enumerated()), id: \.element.id) { index, visit in
                let selected = suggestions.selected == index
                HStack(spacing: 8) {
                    if let favicons = suggestions.favicons {
                        SiteIcon(favicons: favicons, url: visit.url)
                    }
                    Text(visit.name)
                        .foregroundStyle(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .layoutPriority(1)
                    if visit.title != nil {
                        Text(History.typedForm(visit.url))
                            .foregroundStyle(selected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary))
                    }
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 10)
                .frame(height: Self.rowHeight)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 8).fill(.tint)
                    } else if hovered == visit.id {
                        RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.08))
                    }
                }
                .contentShape(.rect)
                .onHover { hovered = $0 ? visit.id : (hovered == visit.id ? nil : hovered) }
                .onTapGesture { suggestions.choose(visit) }
                .accessibilityAddTraits(.isButton)
            }
        }
        .font(.system(size: 13))
        .padding(Self.padding)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
    }
}
