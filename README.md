<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Facets icon">
</p>

<h1 align="center">Facets</h1>

<p align="center">
  One website on every device at once, in the real browser engines.<br>
  A native Mac app for checking responsive layouts side by side.
</p>

<p align="center">
  macOS 26 or later · Free and open source
</p>

---

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/window-dark.png">
    <img src="docs/images/window-light.png" width="1000" alt="Facets showing one page on an iPhone, an iPad, an Android phone and a MacBook, side by side">
  </picture>
</p>

## What it does

Type a site in the address field and it opens on every device in the window: phones, tablets, laptops and desktops, each at its real screen size and in the browser you choose for it. Follow a link in one and the others follow. Scroll one and, with Sync Scrolling on, the others scroll to the same point of the page.

Each page is drawn by the engine that draws it on the real device: WebKit for Safari and every iPhone and iPad browser, Chromium for Chrome, Edge, Opera, Brave and Samsung Internet. Each device sends what its browser sends: the user agent, `navigator.platform`, client hints and touch support.

### Features

- **Real engines.** WebKit and Chromium side by side, so a bug in one engine shows up next to the other.
- **Devices that behave like devices.** Phones and tablets get mobile layout and report a touch screen. With Touch on (the hand on a device's bar), the mouse acts as a finger: a click is a tap, dragging scrolls with momentum, and hover stops.
- **Open in Simulator.** An iPhone or iPad opens in Xcode's iOS Simulator, in real Mobile Safari, on the same page, and follows the page as you browse.
- **Rotate and fold.** Turn a phone or tablet to landscape, and open or close a foldable.
- **Developer tools for every device at once.** The tools docked at the bottom (⌥⌘I) work on one device or all of them, in both engines:
  - **Elements:** the document as an outline, the element under the pointer highlighted on the page, its rules and computed styles. Change a value and it applies on every device.
  - **Console:** each device's logs, warnings and errors, and a prompt that runs JavaScript in one device or all. A red count on a device's bar shows its errors.
  - **Network:** every request with its status, size, timing, headers and response, with a mark on requests only some devices make.
  - **Application:** local storage, session storage and cookies, to read, change and remove.
  - **Sources:** scripts and a debugger. A breakpoint is set on every device; the one that stops shows its line, call stack and variables.
  - **Performance:** how the page loaded on each device, side by side.
  - **Audits:** accessibility rules the page breaks, by axe-core, with the devices that break each.
- **The engines' own tools too.** A button in the tools opens Chrome DevTools or Web Inspector for a device, for anything Facets' own don't do.
- **Screenshots.** One device or all of them, the part in view or the full page, at the device's real pixel size, copied or saved.
- **Conditions.** Light or dark, reduced motion, and a slow or missing network, for every device at once.
- **Compare.** Two devices, or one device before and after a change: as a swipe, side by side, or with every changed pixel marked.
- **History.** Recent pages in the History menu, suggestions as you type, and a searchable History window.
- **Every device fits.** Zoom to Fit shows every page at one shared size, so all of them fit in the window; Arrange Panes packs them tightly. Drag a device by the tab on its bar to move it.
- **Keyboard first.** ⌘L to type an address, ⌘R to reload every device, ⌘[ and ⌘] for Back and Forward, ⌥⌘I for the developer tools, ⌥⌘C for the console, ⌥⌘K to compare, ⌘Y for history, ⌘9 for Zoom to Fit.
- **Settings** for the devices a new window offers, each platform's default browser, the search engine, showing the full address, and removing every device's cookies and caches.

## Build

Facets builds with Xcode 26. Chromium comes from the [Chromium Embedded Framework](https://bitbucket.org/chromiumembedded/cef): fetch the pinned build once (about 350 MB unpacked, checked against its SHA-1), then build.

```sh
tools/fetch-cef.sh
xcodebuild -project Facets.xcodeproj -scheme Facets -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/Facets.app
```

Open in Simulator needs Xcode's iOS simulators. [docs/development.md](docs/development.md) covers how the parts fit.

## Limits

- A WebKit pane on the Mac can't switch stylesheet `@media (hover: …)` and `(pointer: …)` rules or show a notch's safe areas. Open in Simulator for those.
- Firefox is offered on iPhone, where it uses WebKit. Firefox on Mac, Windows and Android isn't available yet.
- An unfolded foldable is one flat screen; the fold's viewport segments aren't emulated.
- Sync Scrolling follows the page's main scroll, not scrollable areas inside it.
- The developer tools reach WebKit pages through WebKit's own Web Inspector, kept hidden, which is not a public interface; a macOS update can break them until Facets catches up. Offline can't be set for WebKit devices.

## License

MIT. See [LICENSE](LICENSE).

Facets includes [axe-core](https://github.com/dequelabs/axe-core) by Deque Systems, unchanged, under the Mozilla Public License 2.0; its licence and third-party notices are in `Facets/ThirdParty/`. The Chromium Embedded Framework is downloaded at build time under its own BSD licence.
