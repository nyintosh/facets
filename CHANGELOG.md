# Changelog

## [1.3.1]
- **Upload controls open a file panel:** clicking a page's file upload control now lets you choose files on Safari, Chrome and Firefox devices; before, only dropping a file onto it worked.

## [1.3]
- **Simulate Route:** every device moves from one place to another along the way Apple Maps finds, walking, cycling or driving, as its GPS would report it: a position a second with heading and speed, at up to 20 times real time. Search for the places with suggestions, or click or right-click the map; pages' `watchPosition` follows the devices in Safari, Chrome and Firefox. Find it under Conditions, or ask for it over MCP with `simulate_route`.
- **Icons in the Conditions and Screenshot menus,** and a new Conditions button that lights up while any condition or a route is on.
- **A place's location reaches every watch:** choosing a place in Conditions now moves pages that are already watching the location on Safari devices too.

## [1.2.2]
- **Safari recordings time script correctly:** a fraction of a second of script no longer reads as seconds.
- **Sources lists only the page's own scripts on Safari devices,** not code run in the page from the console or an agent.
- **Pinching the flame chart zooms where you pinch.**

## [1.2.1]
- **Firefox notices fit narrow panes:** the buttons stack when a pane is too narrow for them side by side, instead of spilling past its edge.

## [1.2]
- **Firefox on Mac, Windows and Android,** in the real Gecko engine: each Firefox device is a page of the installed Firefox, run hidden and drawn in its pane, set up as the device and kept in step with the others, with its console, requests, screenshots, audits and conditions in Facets.
- **Edge, Brave and Opera are gone:** they draw with the same Chromium as Chrome. A device that used one switches to its platform's default browser.
- **Back from the first page** goes back to no page, as Safari goes back to its start page, and Forward opens it again.
- **A new tab starts in the address field,** ready to type, as a new window does.
- **The developer tools name a device with its browser,** such as "Pixel 10 · Firefox", where a tab has the same device in two browsers.
- **MCP names a device with its browser,** such as "Pixel 10 / Chrome", where a tab has the same device in two browsers.

## [1.1]
- **Tabs:** ⌘T opens a tab with its own site, devices and tools; tabs and windows come back as you left them.
- **Single-page apps follow along:** a move to another address inside a web app spreads to every device, which keeps its app's state.
- **Sync Clicks and Typing:** a click or what you type on one device happens on the others too.
- **Developer tools where you want them:** docked at the bottom, left or right, or in a window of their own.
- **Back and Forward** show the page they went to in the address field, and work from a mouse's back and forward buttons and swipes.
- **A page's location** works on every device, after Facets asks once per site, as Safari does.
- **MCP server** in Settings › Advanced, so an agent can drive every device: tabs, pages that are waited for until ready, element snapshots with refs, real clicks, taps, typing, keys and scrolling, custom screen sizes, console, network with request details, storage and cookies, audits, timings, screenshots of a page, an element or a region, and before-and-after or two-page comparisons.
- **CPU throttling** in Conditions, for Chromium devices.
- **Actual Size puts the devices in one row** that scrolls sideways, as the first Facets did.
- **Icon buttons** take clicks across their whole box, not only on the symbol.

## [1.0]
- **One website on every device at once,** in the real engines: WebKit for Safari and every iPhone and iPad browser, Chromium for Chrome, Edge, Opera, Brave and Samsung Internet. Each device has its real screen size, user agent and touch.
- **Developer tools for every device:** Elements, Console, Network, Application, Sources with a debugger, Performance and Audits, docked under the devices, for one device or all of them, in both engines.
- **Screenshots** of one device or all, the visible part or the full page, at real pixel size.
- **Conditions** for every device: light or dark, reduced motion, slow or no network, and a place.
- **Compare** two devices, or one before and after a change.
- **History,** with suggestions as you type.
- **Updates** from Check for Updates… in the Facets menu.
