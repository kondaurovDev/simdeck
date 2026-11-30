# Safari: `simdeck web`

A web app in the simulator's Safari is driven through its DOM, not by pixels:
`simdeck web` talks to the tab through the simulator's Web Inspector — the
channel Safari's Develop menu uses, nothing to install — finds elements by
`data-testid`, text or CSS, and reads back what it did.

```sh
simdeck web start http://localhost:3000/ --fresh   # the tab on screen, cookies and storage cleared
simdeck web tree                                   # what is on the page, with the targets to use
simdeck web type "#email" "you@example.com"        # appended; the value is read back
simdeck web tap "#submit"
simdeck web wait "text=Welcome" --timeout 20
simdeck web count "#message"                       # how many visible elements match
simdeck web eval 'localStorage.length'
simdeck web cookie session abc123 --http-only      # signed in without the form
simdeck web shot page.png --max 1600
simdeck web stop
```

Input goes through the DOM: a tap is the element's `click()`, typing is the
value setter plus an `input` event — what a React-controlled field takes as
typing. `web tap --touch` touches the element instead, as a finger does: what
covers it, its size and the keyboard over it count, and a field brings the
on-screen keyboard up. The page's coordinates become the screen's through a
layer laid over the viewport for a moment (`innerWidth` × `innerHeight`, labelled
for accessibility): the hit test reports its frame in screen points — the layout
viewport, which a scrolled page with the keyboard up puts partly above the
screen — and the element's centre is scaled from it, on any turn of the device.

`web tree` lists what a person could reach: role, target, text, what a field
holds, state, one line each, nested as on the page; `--json` for a script. A
target is the test id, else the `id` or a field's `name` as a CSS selector; an
element with none is reached by `text=`. A target several elements share is
given its `--nth`. A password is shown as dots, a closed `<details>` and the
insides of shadow roots and iframes are not listed.

## An app's web view: `--app`

`simdeck web start --app com.example.myapp` drives the page in a WKWebView of
that app, once the app sets `isInspectable = true`; every other command is the
same. The app is launched, or brought to the front, and the visible web view
taken — the newest when several are visible. A URL sends that web view there.
Once the app quits, `start` again.

The app is found by its process (`PID:<pid>`, from `simctl launch`): one signed
ad hoc, with no entitlements, is listed as `process-<name>`, not by its bundle
identifier. `--fresh` clears the web view's page as it does a tab's.

## How it is built

`Sources/SimdeckCore/Web/`. The simulator's `webinspectord` listens on a Unix
socket (`xcrun simctl getenv <udid> RWI_LISTEN_SOCKET`) for binary property
lists, each framed by a 4-byte big-endian length (`UnixSocket.swift`;
Foundation's `PropertyListSerialization` writes and reads them). The messages
(`WebInspector.swift`): `_rpc_reportIdentifier:` and
`_rpc_getConnectedApplications:` to begin, Safari's tabs from
`_rpc_forwardGetListing:`, a channel to one tab from `_rpc_forwardSocketSetup:`,
and on it the inspector protocol's JSON, multiplexed by WebKit's `Target` domain
(`Target.sendMessageToTarget` out, `Target.dispatchMessageFromTarget` back). A
navigation that swaps the web process moves the tab to a new target, which is
followed; provisional targets are skipped. An iOS tab's target has no
`Page.navigate`: `open` and the reloads go through `location` in the page.
Private, undocumented protocol: a new Xcode or iOS can move it.

The scripts the page runs are JavaScript held as strings in the binary
(`PageScripts.swift`); Safari runs them.

**webinspectord stops when its last client leaves**, and launchd starts it
again 10 s after its last start at the soonest — every second call failed with
«no application list» on an iPad. So `start` leaves a process of its own holding
one connection open (`simdeck web hold`, until `stop` or the session's idle
limit), and every connection waits up to 20 s for the daemon's answer.

**Why not WebDriver.** On Xcode 27, `safaridriver` finds no session host on an
iOS 27 simulator («Could not find any session hosts that match the requested
capabilities») though the simulator's inspector reports automation as
available, and nothing on the Mac or in the simulator brings it back. Playwright
never reached the simulator's Safari; Appium goes through safaridriver.

## What counts as visible

A target counts only when a person could reach it: shown, and not covered for
good. Its on-screen part (clipped by the viewport and by its `overflow`
ancestors) is hit-tested at five points; a hit on the element, its descendant or
its ancestor is a reach. Covered everywhere, it still counts when every cover is
a pinned (fixed or sticky) bar it can be scrolled out from under — but not when
the cover's branch is a whole screen: a navigation stack keeps the covered
screen in the DOM, a composer with the same test id included. An element
scrolled out of view counts (a tap scrolls to it). `tap` and `type` first wait
(up to 2 s) for running CSS transitions to end: mid-slide the covered screen's
field is still half there and first in the DOM.

## The tab

`start <url>` takes the tab Safari shows and sends it there; it opens a new one
(`simctl openurl`) only when none is on screen, and without a URL the shown tab
is driven where it stands. A tab cannot be closed from the inspector — it knows
no `Page.close`, `Target.close` or `Browser.close`, and `window.close()` is
refused once the tab has navigated — so a tab per check would pile up. A
background tab is never taken: it is `hidden`, its animation frames paused, a
pushed screen never slides in. Safari just launched comes to the front a moment
later, so the tab on screen is looked for over 3 s.

`--fresh` clears what the tab's page sees — its cookies (`Page.getCookies`,
`Page.deleteCookie`), its origin's localStorage, sessionStorage, IndexedDB,
caches and service workers — and reloads; other sites keep theirs. The leaving
document's `localStorage` writes are muted first: a composer saves its draft
back on `pagehide`. `cookie` sets one with `Page.setCookie` (httpOnly when
asked) for the page's host and reloads. `shot` is WebKit's own render of the
viewport (`Page.snapshotRect`) — the layout viewport, so with the keyboard up
its lower part is the area under the keyboard; `simdeck` has no whole-screen
shot yet.

## Sessions

Each owner drives a simulator of its own: two agents checking in one Safari take
each other's tab away. The owner is `SIMDECK_OWNER`, else the Claude Code
session (`CLAUDE_CODE_SESSION_ID`), else "local"; its session file is
`~/Library/Caches/simdeck/web/session-<owner>.json` (`SIMDECK_STATE_DIR` moves
the folder). `start` takes the simulator this owner already holds, else a booted
one nobody holds (`--device` narrows it by name or UDID); with every booted one
taken it names a spare to boot. `stop` ends only the caller's session. A session
not used for 15 minutes (its file's time is its last command) gives its
simulator up. Two checks at once are two simulators: one Safari's tabs share its
cookies and storage.

Two devices in one scenario — two players, a sender and a receiver — are two
owners: `--as <name>` makes the call's owner `<owner>-<name>`, so
`simdeck web start <url> --as guest` takes a second simulator and every later
`--as guest` call drives it.
