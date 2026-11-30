import SwiftUI

/// An icon-only label whose whole box takes a click, not only the icon's own pixels. On a borderless or plain
/// button's label it makes the button itself that big, which a frame around the button doesn't. The title stays
/// for VoiceOver, as with `.iconOnly`.
struct IconTargetLabelStyle: LabelStyle {
    let size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            configuration.icon
                .frame(width: size, height: size)
                .contentShape(.rect)
        }
        .labelStyle(.iconOnly)
    }
}

extension LabelStyle where Self == IconTargetLabelStyle {
    /// `size` is the square that takes the click, in points.
    static func iconTarget(_ size: CGFloat) -> Self {
        IconTargetLabelStyle(size: size)
    }
}
