<p align="center">
  <img src="docs/images/icon.png" width="128" alt="Facets icon">
</p>

<h1 align="center">Facets</h1>

<p align="center">
  One website on every device at once, in the real browser engines.<br>
  A native Mac app for checking responsive layouts side by side.
</p>

<p align="center">
  <a href="https://github.com/nyintosh/facets/releases/latest"><b>Download the latest release</b></a>
  · macOS 26 or later · Free and open source
</p>

---

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/window-dark.png">
    <img src="docs/images/window-light.png" width="1000" alt="Facets showing one page on an iPhone and an iPad in Safari and an Android phone and a MacBook in Chrome, side by side, with the developer tools open on the page's heading">
  </picture>
</p>

## Install

1. Download `Facets-x.y.dmg` from [Releases](https://github.com/nyintosh/facets/releases/latest).
2. Open it and drag **Facets** into **Applications**.
3. Launch it and type a site in the address field.

Facets is signed with a Developer ID and notarized by Apple, so it opens without Gatekeeper warnings. It checks GitHub for updates and installs them from **Check for Updates…** in the Facets menu.

## What it does

Type a site in the address field and it opens on every device in the window: phones, tablets, laptops and desktops, each at its real screen size and in the browser you choose for it. Follow a link in one and the others follow, single-page apps included. Scroll one and, with Sync Scrolling on, the others scroll to the same point of the page; with Sync Clicks and Typing on, a click or what you type in one happens in the others too.

Each page is drawn by the engine that draws it on the real device: WebKit for Safari and every iPhone and iPad browser, Chromium for Chrome and Samsung Internet, and Gecko for Firefox on Mac, Windows and Android, in the Firefox installed on the Mac. Each device sends what its browser sends: the user agent, `navigator.platform`, client hints and touch support.

### Features

- **Real engines.** WebKit, Chromium and Gecko side by side, so a bug in one engine shows up next to the others.
- **Devices that behave like devices.** Phones and tablets get mobile layout and report a touch screen. With Touch on (the hand on a device's bar), the mouse acts as a finger: a click is a tap, dragging scrolls with momentum, and hover stops.
- **Open in Simulator.** An iPhone or iPad opens in Xcode's iOS Simulator, in real Mobile Safari, on the same page, and follows the page as you browse.
- **Rotate and fold.** Turn a phone or tablet to landscape, and open or close a foldable.
- **Developer tools for every device at once.** The tools (⌥⌘I), docked at the bottom, left or right or in a window of their own, work on one device or all of them, in both engines:
  - **Elements:** the document as an outline, the element under the pointer highlighted on the page, its rules, inherited styles, computed styles and box model. Change a value, add a property or turn one off and it applies on every device; copy the changes as CSS. Force `:hover` and other states, copy an element or its selector, scroll to it, hide it or delete it.
  - **Console:** each device's logs, warnings and errors by level, repeats counted, each with a link to its line in Sources. Logged objects open as trees. A prompt runs JavaScript in one device or all, with its history on the arrow keys. Preserve Log keeps it across pages. A red count on a device's bar shows its errors.
  - **Network:** every request with its status, size and timing, sortable, with a mark on requests only some devices make. A request's headers, payload, preview, response, timing and cookies; copy it as cURL. Disable Cache for every device.
  - **Application:** local storage, session storage, cookies and IndexedDB, to read, add, change and remove, and Clear Site Data.
  - **Sources:** scripts by site and folder, pretty-printed, searchable, with a debugger. A breakpoint, plain or conditional, is set on every device; the one that stops shows its line, call stack and variables, and its values on hover.
  - **Performance:** how the page loaded on each device, side by side. Record to see where each device's time went, its frames, its slowest functions and a flame chart of its calls.
  - **Audits:** accessibility rules the page breaks, by axe-core, with the devices that break each.
- **The engines' own tools too.** A button in the tools opens Chrome DevTools or Web Inspector for a device, for anything Facets' own don't do.
- **Screenshots.** One device or all of them, the part in view or the full page, at the device's real pixel size, copied or saved.
- **Conditions.** Light or dark, reduced motion, a slow or missing network, a place (its language, time zone and location), and a slower CPU, for every device at once. Simulate Route moves every device from one place to another along the way Apple Maps finds, walking, cycling or driving, as its GPS would report it.
- **Compare.** Two devices, or one device before and after a change: as a swipe, side by side, or with every changed pixel marked.
- **History.** Recent pages in the History menu, suggestions as you type, and a searchable History window.
- **Tabs.** ⌘T opens a tab with its own site and devices; tabs and windows come back as you left them.
- **For agents.** Settings › Advanced lets an agent that speaks MCP drive Facets from this Mac: open tabs and pages and wait for them, see each device's page as a tree of elements, click, tap, type, press keys and scroll with real input, set any screen size, read every device's console, network, storage, audit and timings, run JavaScript, simulate a route, and take, save and compare screenshots.
- **Every device fits.** Zoom to Fit shows every page at one shared size, so all of them fit in the window; Arrange Panes packs them tightly. Drag a device by the tab on its bar to move it.
- **Keyboard first.** ⌘T for a new tab, ⌘L to type an address, ⌘R to reload every device, ⌘[ and ⌘] (or a mouse's back and forward buttons) for Back and Forward, ⌥⌘I for the developer tools, ⌥⌘C for the console, ⌥⌘K to compare, ⌘Y for history, ⌘9 for Zoom to Fit.
- **Settings** for the devices a new tab offers, each platform's default browser, the search engine, showing the full address, and removing every device's cookies and caches.

## Build

Facets builds with Xcode 26. Chromium comes from the [Chromium Embedded Framework](https://bitbucket.org/chromiumembedded/cef): fetch the pinned build once (about 350 MB unpacked, checked against its SHA-1), then build.

```sh
tools/fetch-cef.sh
xcodebuild -project Facets.xcodeproj -scheme Facets -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/Facets.app
```

Open in Simulator needs Xcode's iOS simulators. [docs/development.md](docs/development.md) covers how the parts fit.

`tools/release.sh VERSION` builds, signs, notarizes and publishes a release. It needs the maintainer's Developer ID certificate, App Store Connect API key (`ASC_KEY` path, `ASC_ID`, `ASC_ISSUER` in the environment) and Sparkle signing key, so forks should change the team, feed URL and keys first.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

## Limits

- A WebKit pane on the Mac can't switch stylesheet `@media (hover: …)` and `(pointer: …)` rules or show a notch's safe areas. Open in Simulator for those.
- Firefox can't be embedded in another app, so Facets runs the installed Firefox hidden, with a profile of its own, and keeps it in step over WebDriver BiDi. A Firefox device's pane shows its page from Firefox's screenshots and sends the pane's clicks, scrolling and keys back, so it's slower to follow than the other panes, most of all on animated pages. In the developer tools it has Console, Network, Performance's load timings and Audits; Elements, Application, Sources and Recording aren't available. Reduce Motion and network speeds don't apply to it, and its touch is the same page script as Safari's.
- An unfolded foldable is one flat screen; the fold's viewport segments aren't emulated.
- Sync Scrolling follows the page's main scroll, not scrollable areas inside it.
- Sync Clicks and Typing finds an element by its place in the page, so a device whose layout has a different set of elements may miss it or reach another one.
- The developer tools reach WebKit pages through WebKit's own Web Inspector, kept hidden, which is not a public interface; a macOS update can break them until Facets catches up. WebKit devices can't be set offline, and a place gives them its location but not its language or time zone.

## License

MIT. See [LICENSE](LICENSE).

Facets includes [axe-core](https://github.com/dequelabs/axe-core) by Deque Systems, unchanged, under the Mozilla Public License 2.0; its licence and third-party notices are in `Facets/ThirdParty/`. The Chromium Embedded Framework is downloaded at build time under its own BSD licence; the app carries that licence and Chromium's credits in its resources.
