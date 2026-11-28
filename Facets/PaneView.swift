import SwiftUI

/// A device's bar over its page: one Liquid Glass capsule, like a small toolbar, with the device's icon, device and
/// browser menus at the left and its size, rotate, fold and remove at the right; the drag handle is a glass tab that
/// melts into the top of it.
/// On a narrow pane the size goes first, then the icon, then the device's buttons fold into a More menu, then Remove
/// does too, then the browser, and last the device's name shortens; the device menu and the error count always stay.
struct PaneView: View {
    @Environment(Facets.self) private var facets
    @Binding var pane: Pane
    let zoom: CGFloat
    let dragging: Bool
    let remove: () -> Void
    /// The handle's drag, in the window's pane area (`dragSpace`).
    let drag: (CGPoint) -> Void
    let dragEnded: () -> Void

    @State private var openingSimulator = false
    @State private var simulatorFailure: String?
    /// The screen just changed shape (turned, folded, another device): the page is hidden while its pane reshapes.
    @State private var reshaping = false

    static let dragSpace = "panes"

    private static let tabHeight: CGFloat = 16
    /// How far the tab sinks into the bar, so their glass joins.
    private static let tabOverlap: CGFloat = 4
    private static let buttonSize: CGFloat = 24
    private static let barHeight: CGFloat = 32
    private static let barSpacing: CGFloat = 8
    /// The bar's height and the gap under it, which Zoom to Fit leaves for.
    static let headerSpace = tabHeight - tabOverlap + barHeight + barSpacing

    var body: some View {
        let screen = pane.screen
        VStack(spacing: Self.barSpacing) {
            AnimatedWidth(width: screen.width * zoom) {
                bar(screen: screen)
            }
            page
                .overlay {
                    if let loadError = facets.loadErrors[pane.id] {
                        ContentUnavailableView {
                            Label(loadError.title, systemImage: "exclamationmark.triangle")
                        } description: {
                            Text(loadError.detail)
                        } actions: {
                            Button("Try Again") { facets.retry(pane.id) }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.background)
                        .transition(.opacity)
                    }
                }
                .animation(Motion.quick, value: facets.loadErrors[pane.id])
                .frame(width: screen.width * zoom, height: screen.height * zoom)
                .opacity(dragging ? 0.35 : 1)
                .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        }
        // While dragged, the pane's place shows where it will land.
        .overlay {
            if dragging {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.tint, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(-6)
            }
        }
        // A page lays out for its new screen at once, long before its pane has that shape, so it would show squeezed
        // into the old one; it's hidden for the move and fades back in as the pane arrives.
        .onChange(of: pane.screen) { reshaping = true }
        .task(id: pane.screen) {
            guard reshaping else { return }
            try? await Task.sleep(for: .seconds(Motion.layoutDuration * 0.7))
            guard !Task.isCancelled else { return }
            withAnimation(Motion.quick) { reshaping = false }
        }
        .onChange(of: pane.device) {
            pane.landscape = false
            pane.unfolded = false
            pane.touchInput = nil
            // The browser stays when the new device has it; otherwise it's the one Settings chose for that kind of device.
            if let platform = Device.named(pane.device)?.platform, !platform.browsers.contains(pane.browser) {
                pane.browser = platform.defaultBrowser
            }
        }
    }

    @ViewBuilder private var page: some View {
        let engine = Device.named(pane.device).map { Identity.of($0, pane.browser).engine }
        // Opening or closing a site fades between the blueprint and the page.
        Group {
            if facets.url == nil {
                blueprint
                    .transition(.opacity)
            } else {
                Group {
                    switch engine {
                    case .chromium where Chromium.isRunning:
                        ChromiumPane(pane: pane, url: facets.url, zoom: zoom, language: facets.conditions.region.place?.locale, facets: facets)
                    case .chromium:
                        ContentUnavailableView("Chromium Couldn’t Start", systemImage: "exclamationmark.triangle", description: Text("Quit Facets and open it again to use \(pane.browser)."))
                            .background(.background)
                    case .webKit, nil:
                        WebPane(pane: pane, url: facets.url, facets: facets)
                    }
                }
                .opacity(reshaping ? 0 : 1)
                .background(.fill.quaternary)
                .transition(.opacity)
            }
        }
        .animation(Motion.quick, value: facets.url == nil)
    }

    /// Before a site is open, the screen as a blueprint: a faint dotted grid, its size large in the middle, and the
    /// device and browser under it.
    private var blueprint: some View {
        ZStack {
            Rectangle().fill(.fill.quaternary)
            Canvas { context, size in
                let step: CGFloat = 16
                let dot: CGFloat = 2
                var y = step
                while y < size.height {
                    var x = step
                    while x < size.width {
                        context.fill(Path(ellipseIn: CGRect(x: x - dot / 2, y: y - dot / 2, width: dot, height: dot)), with: .style(.quaternary))
                        x += step
                    }
                    y += step
                }
            }
            VStack(spacing: 4) {
                Text(sizeText(pane.screen, withZoom: false))
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.secondary)
                Text("\(pane.device) · \(pane.browser)")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
        }
        .overlay(Rectangle().strokeBorder(.separator))
    }

    private func bar(screen: CGSize) -> some View {
        let device = Device.named(pane.device)
        return GlassEffectContainer {
            VStack(spacing: -Self.tabOverlap) {
                handle
                // The first row that fits: the size loses its zoom, then goes, then the icon, then the device's buttons fold
                // into More, then Remove does too, then the browser, and last the device's name shortens. The device menu
                // and the error count always stay.
                ViewThatFits(in: .horizontal) {
                    row(device, icon: true, size: sizeText(screen, withZoom: true), buttons: true)
                    row(device, icon: true, size: sizeText(screen, withZoom: false), buttons: true)
                    row(device, icon: true, size: nil, buttons: true)
                    row(device, icon: false, size: nil, buttons: true)
                    row(device, icon: false, size: nil, buttons: false)
                    row(device, icon: false, size: nil, buttons: false, removeInMenu: true)
                    row(device, icon: false, size: nil, buttons: false, removeInMenu: true, browserInMenu: true)
                    row(device, icon: false, size: nil, buttons: false, removeInMenu: true, browserInMenu: true, shortName: true)
                }
                .padding(.horizontal, 8)
                .frame(height: Self.barHeight)
                .glassEffect(.regular, in: .capsule)
            }
        }
        .font(.system(size: 13))
        .alert("Can’t Open \(pane.device) in Simulator", isPresented: Binding { simulatorFailure != nil } set: { if !$0 { simulatorFailure = nil } }) {
            Button("OK") {}
        } message: {
            Text(simulatorFailure ?? "")
        }
    }

    private func row(_ device: Device?, icon: Bool, size: String?, buttons: Bool, removeInMenu: Bool = false, browserInMenu: Bool = false, shortName: Bool = false) -> some View {
        HStack(spacing: 6) {
            if icon {
                Image(systemName: symbol(device))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 2) {
                devicePicker
                if !browserInMenu {
                    browserPicker
                }
            }
            .fixedSize(horizontal: !shortName, vertical: false)
            Spacer(minLength: 4)
            errorCount
            if let size {
                Text(size)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if buttons {
                deviceButtons(device)
            } else {
                moreMenu(device, withRemove: removeInMenu, withBrowser: browserInMenu)
            }
            if !removeInMenu {
                iconButton("Remove Device", symbol: "xmark", action: remove)
                    .imageScale(.small)
            }
        }
    }

    /// The error count: the red symbol, then the number in the bar's own type. It opens the console on this device.
    @ViewBuilder private var errorCount: some View {
        let errors = facets.consoles[pane.id]?.count { $0.level == .error } ?? 0
        Group {
            if errors > 0 {
                Button {
                    withAnimation(Motion.layout) { facets.showTools(.console, for: pane.id) }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "xmark.octagon.fill")
                            .imageScale(.small)
                            .foregroundStyle(.red)
                        Text(errors, format: .number)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText(value: Double(errors)))
                    }
                    .fixedSize()
                }
                .buttonStyle(.borderless)
                .pointerStyle(.link)
                .help(errors == 1 ? "1 Error — Show in Console" : "\(errors) Errors — Show in Console")
                .transition(.opacity)
            }
        }
        // Errors arrive from the page, outside any animation; the count rolls and the badge fades on its own.
        .animation(Motion.quick, value: errors)
    }

    private func deviceButtons(_ device: Device?) -> some View {
        HStack(spacing: 6) {
            iconButton("Inspect", symbol: "chevron.left.forwardslash.chevron.right") {
                withAnimation(Motion.layout) { facets.showTools(.elements, for: pane.id) }
            }
            iconButton(pane.usesTouch ? "Turn Off Touch" : "Turn On Touch", symbol: "hand.tap") {
                withAnimation(Motion.quick) { pane.touchInput = !pane.usesTouch }
            }
            .foregroundStyle(pane.usesTouch ? Color.accentColor : .secondary)
            Menu {
                CaptureMenuItems(facets: facets, panes: [pane])
            } label: {
                Label("Screenshot", systemImage: "camera")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.borderless)
            .frame(width: Self.buttonSize, height: Self.buttonSize)
            .contentShape(.rect)
            .pointerStyle(.link)
            .disabled(facets.url == nil)
            .help("Screenshot")
            if let device, device.simulator != nil {
                if openingSimulator {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: Self.buttonSize, height: Self.buttonSize)
                        .help("Opening in Simulator…")
                        .transition(.opacity)
                } else {
                    iconButton("Open in Simulator", symbol: "arrow.up.forward.app") {
                        openInSimulator(device)
                    }
                    .transition(.opacity)
                }
            }
            if device?.touch == true {
                iconButton(pane.landscape ? "Portrait" : "Landscape", symbol: "rectangle.portrait.rotate") {
                    pane.landscape.toggle()
                }
            }
            if device?.unfolded != nil {
                iconButton(pane.unfolded ? "Fold" : "Unfold", symbol: "rectangle.portrait.split.2x1") {
                    pane.unfolded.toggle()
                }
                .foregroundStyle(pane.unfolded ? Color.accentColor : .secondary)
            }
        }
    }

    /// The device's buttons as one menu, for a bar too narrow for them; on the narrowest bars the browser too, first.
    private func moreMenu(_ device: Device?, withRemove: Bool, withBrowser: Bool) -> some View {
        Menu {
            if withBrowser {
                Picker("Browser", selection: $pane.browser) {
                    ForEach(Device.named(pane.device)?.platform.browsers ?? [], id: \.self) { Text($0).tag($0) }
                }
                Divider()
            }
            Button("Inspect") {
                withAnimation(Motion.layout) { facets.showTools(.elements, for: pane.id) }
            }
            Button(pane.usesTouch ? "Turn Off Touch" : "Turn On Touch") {
                withAnimation(Motion.quick) { pane.touchInput = !pane.usesTouch }
            }
            if let device, device.simulator != nil {
                Button(openingSimulator ? "Opening in Simulator…" : "Open in Simulator") {
                    openInSimulator(device)
                }
                .disabled(openingSimulator)
            }
            if device?.touch == true {
                Button(pane.landscape ? "Portrait" : "Landscape") {
                    pane.landscape.toggle()
                }
            }
            if device?.unfolded != nil {
                Button(pane.unfolded ? "Fold" : "Unfold") {
                    pane.unfolded.toggle()
                }
            }
            Menu("Screenshot") {
                CaptureMenuItems(facets: facets, panes: [pane])
            }
            .disabled(facets.url == nil)
            if withRemove {
                Divider()
                Button("Remove Device", role: .destructive, action: remove)
            }
        } label: {
            Label("More", systemImage: "ellipsis")
                .labelStyle(.iconOnly)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.borderless)
        .frame(width: Self.buttonSize, height: Self.buttonSize)
        .contentShape(.rect)
        .pointerStyle(.link)
        .help("More")
    }

    private func openInSimulator(_ device: Device) {
        withAnimation(Motion.quick) { openingSimulator = true }
        Task {
            do {
                facets.simulators.insert(try await Simulator.open(device, url: facets.url))
            } catch {
                simulatorFailure = error.localizedDescription
            }
            withAnimation(Motion.quick) { openingSimulator = false }
        }
    }

    /// A small glass tab on top of the bar, in the accent colour while it's dragged.
    private var handle: some View {
        GripDots()
            .frame(width: 44, height: Self.tabHeight)
            .glassEffect(dragging ? .regular.tint(.accentColor) : .regular, in: .rect(cornerRadius: 7))
            .contentShape(.rect)
            .pointerStyle(dragging ? .grabActive : .grabIdle)
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named(Self.dragSpace))
                    .onChanged { drag($0.location) }
                    .onEnded { _ in dragEnded() }
            )
            .help("Drag to Move")
            .accessibilityHidden(true)
    }

    private func symbol(_ device: Device?) -> String {
        guard let device else { return "rectangle" }
        switch device.platform {
        case .iOS: return "iphone"
        case .iPadOS: return "ipad"
        case .android: return "smartphone"
        case .macOS: return "laptopcomputer"
        case .windows: return device.size.width > 1600 ? "desktopcomputer" : "laptopcomputer"
        }
    }

    private var devicePicker: some View {
        Picker("Device", selection: $pane.device) {
            ForEach(Device.groups, id: \.self) { group in
                Section(group) {
                    ForEach(Device.all.filter { $0.group == group }) { Text($0.name).tag($0.name) }
                }
            }
        }
        .pickerStyle(.menu)
        .buttonStyle(.borderless)
        .labelsHidden()
        .pointerStyle(.link)
        // A new button for each choice: the menu button otherwise keeps the width of the name it had, and squeezes
        // its arrows when the new name is longer.
        .id(pane.device)
    }

    private var browserPicker: some View {
        Picker("Browser", selection: $pane.browser) {
            ForEach(Device.named(pane.device)?.platform.browsers ?? [], id: \.self) { Text($0).tag($0) }
        }
        .pickerStyle(.menu)
        .buttonStyle(.borderless)
        .labelsHidden()
        .foregroundStyle(.secondary)
        .pointerStyle(.link)
        .id(pane.browser)
    }

    private func iconButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .frame(width: Self.buttonSize, height: Self.buttonSize)
            .contentShape(.rect)
            .pointerStyle(.link)
            .help(title)
    }

    private func sizeText(_ screen: CGSize, withZoom: Bool) -> String {
        let size = "\(Int(screen.width)) × \(Int(screen.height))"
        return withZoom && zoom < 1 ? "\(size) (\(Int((zoom * 100).rounded()))%)" : size
    }
}

/// Gives its content a width that animates frame by frame, so content that picks its layout by width (the bar's
/// ladder of rows) picks again as it grows or shrinks, instead of jumping to its last layout while still the old width.
private struct AnimatedWidth<Content: View>: View, Animatable {
    var width: CGFloat
    @ViewBuilder let content: Content

    var animatableData: CGFloat {
        get { width }
        set { width = newValue }
    }

    var body: some View {
        content.frame(width: width)
    }
}

/// The drag handle's grip: six dots in two rows.
struct GripDots: View {
    var body: some View {
        Canvas { context, size in
            let dot: CGFloat = 3
            let columns: [CGFloat] = [-5.5, 0, 5.5]
            let rows: [CGFloat] = [-2.5, 2.5]
            for x in columns {
                for y in rows {
                    let rect = CGRect(x: size.width / 2 + x - dot / 2, y: size.height / 2 + y - dot / 2, width: dot, height: dot)
                    context.fill(Path(ellipseIn: rect), with: .style(.secondary))
                }
            }
        }
    }
}
