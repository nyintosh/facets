import SwiftUI

struct ContentView: View {
    @Environment(Facets.self) private var facets
    /// The space the panes have, for Arrange Panes.
    @State private var room = CGSize.zero
    @State private var windowWidth: CGFloat = 0
    @AppStorage(ToolsDock.heightKey) private var toolsHeight = 240.0
    @AppStorage(ToolsDock.widthKey) private var toolsWidth = 480.0
    @AppStorage(ToolsDock.placementKey) private var toolsPlacement = ToolsDock.Placement.bottom
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var clearingHistory = false
    /// The pane being dragged by its handle, where the pointer is (its preview follows it), and where the pane goes
    /// if it's dropped there. Nothing else moves until the drop.
    @State private var dragged: Pane.ID?
    @State private var dragLocation = CGPoint.zero
    @State private var insertion: Insertion?
    /// The panes were just repacked (Arrange Panes, Zoom to Fit): they're hidden at their new places, about to fade in.
    @State private var repacked = false

    /// Before or after another pane in the order.
    private struct Insertion: Equatable {
        var target: Pane.ID
        var after: Bool
    }

    private static let paneSpacing: CGFloat = 24
    private static let padding = EdgeInsets(top: 16, leading: 24, bottom: 24, trailing: 24)

    var body: some View {
        @Bindable var facets = facets
        GeometryReader { geometry in
            let layout = layout(in: room(in: geometry.size))
            let frames = frames(layout)
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    ForEach($facets.panes) { $pane in
                        // The id is taken first: reading the pane through its binding while the list changes is an
                        // overlapping access, which Swift stops the app for.
                        PaneView(pane: $pane, zoom: layout.zoom, dragging: dragged == pane.id) { [id = pane.id] in
                            facets.panes.removeAll { $0.id == id }
                        } drag: { location in
                            drag(pane.id, to: location, frames: frames)
                        } dragEnded: {
                            drop()
                        }
                        .offset(x: frames[pane.id]?.minX ?? 0, y: frames[pane.id]?.minY ?? 0)
                        .transition(Motion.pane)
                        // Panes stack in reading order, the first on top, so one added at the end comes in under the
                        // others as they make room, and one that leaves goes under those taking its place.
                        .zIndex(-Double(facets.panes.firstIndex { $0.id == pane.id } ?? 0))
                    }
                    // The bar in the gap beside the pane the dragged one would go before or after.
                    if let insertion, let frame = frames[insertion.target] {
                        Capsule()
                            .fill(.tint)
                            .frame(width: 4, height: frame.height)
                            .offset(x: (insertion.after ? frame.maxX + Self.paneSpacing / 2 : frame.minX - Self.paneSpacing / 2) - 2, y: frame.minY)
                            .allowsHitTesting(false)
                            .transition(.opacity)
                            .zIndex(1)
                    }
                    // Held by its handle: the card hangs from the pointer, centred under it.
                    if let pane = facets.panes.first(where: { $0.id == dragged }) {
                        Color.clear
                            .frame(width: 0, height: 0)
                            .overlay(alignment: .top) {
                                DragPreview(pane: pane)
                                    .offset(y: -DragPreview.handleCenter)
                                    .fixedSize()
                            }
                            .offset(x: dragLocation.x, y: dragLocation.y)
                            .allowsHitTesting(false)
                            .transition(Motion.settle)
                            .zIndex(2)
                    }
                }
                .pointerStyle(dragged == nil ? nil : .grabActive)
                .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
                .coordinateSpace(.named(PaneView.dragSpace))
                .opacity(repacked ? 0 : 1)
                // Panes move to their new places when the set, the order or a screen changes; never while the window
                // is resized, which follows the pointer, nor when they're repacked (see `repack`).
                .animation(Motion.layout, value: facets.panes.map(\.id))
                .animation(Motion.layout, value: facets.panes.map(\.screen))
                .padding(Self.padding)
                .frame(minWidth: geometry.size.width, minHeight: geometry.size.height, alignment: .top)
            }
            // At Actual Size the row is wider and taller than the window; it starts at its top-left corner.
            .defaultScrollAnchor(.topLeading)
            .onChange(of: geometry.size, initial: true) { room = room(in: geometry.size) }
            .overlay {
                if facets.panes.isEmpty {
                    ContentUnavailableView {
                        Label("No Devices", systemImage: "rectangle.on.rectangle")
                    } description: {
                        Text("Choose Add Device to see this page on a device.")
                    } actions: {
                        Button("Add Default Devices", action: facets.addDefaultDevices)
                            .disabled(DeviceDefaults.devices.isEmpty)
                    }
                    .transition(.opacity)
                }
            }
            .animation(Motion.quick, value: facets.panes.isEmpty)
            // What the app just did, for a moment.
            .overlay(alignment: .top) {
                if let notice = facets.notice {
                    Text(notice)
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .glassEffect(.regular, in: .capsule)
                        .padding(.top, 10)
                        .transition(Motion.settle)
                        .task(id: notice) {
                            try? await Task.sleep(for: .seconds(2.5))
                            if !Task.isCancelled {
                                facets.notice = nil
                            }
                        }
                }
            }
            .animation(Motion.quick, value: facets.notice)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if facets.showsTools, toolsPlacement == .bottom {
                ToolsDock()
                    .transition(Motion.slide(from: .bottom))
            }
        }
        .safeAreaInset(edge: .leading, spacing: 0) {
            if facets.showsTools, toolsPlacement == .left {
                ToolsDock()
                    .transition(Motion.slide(from: .leading))
            }
        }
        .safeAreaInset(edge: .trailing, spacing: 0) {
            if facets.showsTools, toolsPlacement == .right {
                ToolsDock()
                    .transition(Motion.slide(from: .trailing))
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .navigationTitle(facets.siteName ?? "New Tab")
        .toolbar(removing: .title)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        // Like a new Safari window, a window with no site open starts in the address field, ready to type.
        .onAppear {
            if facets.url == nil {
                facets.addressRequests += 1
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button("Back", systemImage: "chevron.left", action: facets.goBack)
                    .disabled(facets.panesWithBack.isEmpty)
                Button("Forward", systemImage: "chevron.right", action: facets.goForward)
                    .disabled(facets.panesWithForward.isEmpty)
            }
            ToolbarItem(placement: .principal) {
                AddressBar(windowWidth: windowWidth)
            }
            // The + stands alone in its own circle, first in the trailing group.
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    DeviceMenuItems { facets.addPane($0) }
                } label: {
                    Label("Add Device", systemImage: "plus")
                }
                .menuIndicator(.hidden)
                .help("Add Device")
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    CaptureMenuItems(facets: facets, panes: facets.panes)
                    Divider()
                    CompareCommand()
                } label: {
                    Label("Screenshot All Devices", systemImage: "camera")
                }
                .menuIndicator(.hidden)
                .help("Screenshot All Devices")
                .disabled(facets.url == nil || facets.panes.isEmpty)
                Menu {
                    ConditionsMenuItems(facets: facets)
                } label: {
                    // Filled while any condition is on.
                    Label("Conditions", systemImage: facets.conditions.isDefault ? "circle.lefthalf.filled" : "circle.lefthalf.filled.inverse")
                        .foregroundStyle(facets.conditions.isDefault ? AnyShapeStyle(.primary) : AnyShapeStyle(.tint))
                }
                .menuIndicator(.hidden)
                .help("Conditions")
                Button("Arrange Panes", systemImage: "rectangle.3.group") { facets.arrangeRequests += 1 }
                    .help("Arrange Panes")
                    .disabled(facets.panes.count < 2)
                Toggle(isOn: $facets.syncScrolling) {
                    Label("Sync Scrolling", systemImage: "arrow.up.and.down.text.horizontal")
                }
                .help("Sync Scrolling")
                Toggle(isOn: $facets.syncInteractions) {
                    Label("Sync Clicks and Typing", systemImage: "cursorarrow.click")
                }
                .help("Sync Clicks and Typing")
                Toggle(isOn: $facets.showsTools.animation(Motion.layout)) {
                    Label("Developer Tools", systemImage: "terminal")
                }
                .help(facets.showsTools ? "Hide Developer Tools" : "Show Developer Tools")
            }
        }
        .onChange(of: facets.arrangeRequests) { repack(arrange) }
        .onChange(of: facets.zoomToFit) { repack {} }
        // The tools grow or shrink to take the room beside the panes, which keep the size they have.
        .onChange(of: facets.fitToolsRequests) {
            let used = layout(in: room).size
            withAnimation(Motion.layout) {
                switch toolsPlacement {
                case .bottom:
                    toolsHeight = max(toolsHeight + room.height - used.height, ToolsDock.heights.lowerBound)
                case .left, .right:
                    toolsWidth = max(toolsWidth + room.width - used.width, ToolsDock.widths.lowerBound)
                case .detached:
                    break
                }
            }
        }
        // Detached, the tools are a window of this tab's, open while they show.
        .onChange(of: facets.showsTools && toolsPlacement == .detached, initial: true) { _, detached in
            if detached {
                openWindow(id: ToolsDock.windowID, value: facets.id)
            } else {
                dismissWindow(id: ToolsDock.windowID, value: facets.id)
            }
        }
        .onChange(of: facets.clearHistoryRequests) { clearingHistory = true }
        .sheet(isPresented: $clearingHistory) { ClearHistorySheet() }
        // Safari's words.
        .alert(
            "“\(facets.locationRequest.flatMap { URL(string: $0)?.host() } ?? "")” would like to use your current location.",
            isPresented: Binding { facets.locationRequest != nil } set: { _ in }
        ) {
            Button("Don’t Allow", role: .cancel) { facets.answerLocation(false) }
            Button("Allow") { facets.answerLocation(true) }
        } message: {
            Text("Every device in this tab gets the answer.")
        }
    }

    private func room(in size: CGSize) -> CGSize {
        CGSize(width: size.width - Self.padding.leading - Self.padding.trailing, height: size.height - Self.padding.top - Self.padding.bottom)
    }

    /// Every pane at one shared scale, packed like a bento box, so all of them fit in the window at once and keep
    /// their true proportions.
    private func layout(in room: CGSize) -> Bento.Layout {
        Bento.layout(facets.panes.map(\.screen), in: room, header: PaneView.headerSpace, spacing: Self.paneSpacing, fit: facets.zoomToFit)
    }

    private func frames(_ layout: Bento.Layout) -> [Pane.ID: CGRect] {
        var frames: [Pane.ID: CGRect] = [:]
        for (pane, origin) in zip(facets.panes, layout.origins) {
            let size = CGSize(width: pane.screen.width * layout.zoom, height: pane.screen.height * layout.zoom + PaneView.headerSpace)
            frames[pane.id] = CGRect(origin: origin, size: size)
        }
        return frames
    }

    /// Repacking sends most panes to new places at once, where moving them would pass them over each other. So
    /// they go straight to their places, unseen, and fade in there.
    private func repack(_ change: () -> Void) {
        var jump = Transaction()
        jump.disablesAnimations = true
        withTransaction(jump) {
            change()
            repacked = true
        }
        DispatchQueue.main.async {
            withAnimation(Motion.quick) { repacked = false }
        }
    }

    /// Puts the panes in the order that packs best: the largest pages that still all fit.
    private func arrange() {
        let screens = facets.panes.map(\.screen)
        let order = Bento.bestOrder(screens, in: room, header: PaneView.headerSpace, spacing: Self.paneSpacing, fit: facets.zoomToFit)
        facets.panes = order.map { facets.panes[$0] }
    }

    /// Over another pane, or in the gap beside it, the dragged one would go before it (the pointer on its left half)
    /// or after it (the right half). A spot that leaves the order as it is, or is far from every pane, shows nothing.
    /// The preview follows the pointer exactly; only lifting the pane and the bar moving between gaps animate.
    private func drag(_ id: Pane.ID, to location: CGPoint, frames: [Pane.ID: CGRect]) {
        dragLocation = location
        if dragged != id {
            withAnimation(Motion.quick) { dragged = id }
        }
        var next: Insertion?
        if let (target, frame) = frames.min(by: { distance(from: location, to: $0.value) < distance(from: location, to: $1.value) }),
           target != id,
           distance(from: location, to: frame) <= Self.paneSpacing,
           let from = facets.panes.firstIndex(where: { $0.id == id }),
           let to = facets.panes.firstIndex(where: { $0.id == target }) {
            let after = location.x > frame.midX
            let offset = after ? to + 1 : to
            next = offset == from || offset == from + 1 ? nil : Insertion(target: target, after: after)
        }
        if next != insertion {
            withAnimation(Motion.quick) { insertion = next }
        }
    }

    /// How far a point is from a pane: zero inside it.
    private func distance(from point: CGPoint, to frame: CGRect) -> CGFloat {
        let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
        let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
        return hypot(dx, dy)
    }

    /// The pane moves once, where the bar showed; dropped anywhere else, it stays.
    private func drop() {
        withAnimation(Motion.layout) {
            if let insertion,
               let from = facets.panes.firstIndex(where: { $0.id == dragged }),
               let to = facets.panes.firstIndex(where: { $0.id == insertion.target }) {
                facets.panes.move(fromOffsets: [from], toOffset: insertion.after ? to + 1 : to)
            }
            dragged = nil
            insertion = nil
        }
    }
}

/// What follows the pointer while a pane is dragged: the pane's handle, which the pointer holds, then its device and
/// browser over a frame in its screen's proportions.
struct DragPreview: View {
    let pane: Pane

    private static let longestSide: CGFloat = 120
    private static let padding: CGFloat = 12
    private static let handleHeight: CGFloat = 14
    /// How far below the card's top edge the pointer sits: the middle of the handle.
    static let handleCenter = padding + handleHeight / 2

    var body: some View {
        let screen = pane.screen
        let scale = Self.longestSide / max(screen.width, screen.height, 1)
        VStack(spacing: 8) {
            GripDots()
                .frame(width: 40, height: Self.handleHeight)
                .background(Capsule().fill(.tint))
            Text("\(pane.device) · \(pane.browser)")
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            RoundedRectangle(cornerRadius: 6)
                .fill(.tint.opacity(0.18))
                .strokeBorder(.tint, lineWidth: 1.5)
                .frame(width: screen.width * scale, height: screen.height * scale)
        }
        .padding(Self.padding)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
        .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
    }
}

/// The device list, grouped under section headers, for the + menu and File › Add Device.
struct DeviceMenuItems: View {
    let choose: (String) -> Void

    var body: some View {
        ForEach(Device.groups, id: \.self) { group in
            Section(group) {
                ForEach(Device.all.filter { $0.group == group }) { device in
                    Button(device.name) { choose(device.name) }
                }
            }
        }
    }
}
