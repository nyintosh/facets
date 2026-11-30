import AppKit
import SwiftUI

/// The app's motion. Springs with no bounce, so a change in flight can be interrupted and turned around: quick for
/// small changes in place, a little longer when panes move. With Reduce Motion on, panes jump to their places and
/// things fade instead of moving or scaling.
enum Motion {
    /// Panes moving to new places (added, removed, dropped, rotated, folded), and the developer tools sliding in,
    /// since it moves them too.
    static var layout: Animation? {
        reduced ? nil : .smooth(duration: layoutDuration)
    }

    /// How long panes take to reach their new places; a Chromium page redraws at its new zoom once they have.
    static let layoutDuration: TimeInterval = 0.42

    /// Small changes in place: a state, a badge, a bar showing where a pane will go.
    static let quick = Animation.smooth(duration: 0.22)

    /// How a card enters and leaves: settling in from a little smaller.
    static var settle: AnyTransition {
        reduced ? .opacity : .scale(scale: 0.96).combined(with: .opacity)
    }

    /// How a pane enters and leaves while the others move. A new pane fades in once the others have made room for
    /// it; a removed one is gone before they move into its place, so no two ever show in one spot. A fade, not a
    /// settle: AppKit draws a pane bar's menu arrows while the pane is scaled and keeps that broken drawing.
    static var pane: AnyTransition {
        .asymmetric(
            insertion: .opacity.animation(reduced ? nil : .smooth(duration: 0.3).delay(layoutDuration * 0.75)),
            removal: .opacity.animation(reduced ? nil : .smooth(duration: 0.16))
        )
    }

    /// How the developer tools enter and leave: in from the edge they're docked to.
    static func slide(from edge: Edge) -> AnyTransition {
        reduced ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    // Read from the system, so menu commands, which have no SwiftUI environment, follow it too.
    private static var reduced: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}
