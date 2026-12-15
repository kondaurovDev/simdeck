# A web page: `simdeck web`

A web app in the simulator's Safari is driven through its DOM, not by pixels:
`simdeck web` talks to the tab through the simulator's Web Inspector — the
channel Safari's Develop menu uses, nothing to install — finds elements by
`data-testid`, text or CSS, and reads back what it did. The same commands drive
a desktop browser on the Mac («A desktop browser» below).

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
The hit test and the touch itself are the background process's, on its one
connection to the simulator's input service ([architecture.md](architecture.md),
«Input: why dtuhidd»).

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

## A desktop browser: `--browser`

`simdeck web start <url> --browser chrome` drives a Chromium browser on the Mac
instead — for a web app's wide layout, which no simulator shows. `chrome`,
`chromium`, `brave` and `edge` are the apps as installed; a path names any other
app or binary. Every other command is the same: the session remembers which
browser it is.

```sh
simdeck web start http://localhost:3000/ --browser chrome --window 1920x1080
simdeck web hover "#card"                          # the mouse stays on it
simdeck web shot hover.png
simdeck web click "#save"                          # a real click, where the element is
simdeck web tap "#delete" --dialog dismiss         # its confirm() refused; accepted unless told
simdeck web tabs                                   # the tabs; web tab 2 moves the session there
simdeck web stop                                   # the browser quits
```

The browser is the session's own: a process started for it with an empty
profile, never the person's Chrome with its sign-ins, and without a window
unless `--show`. `--window` is the viewport in CSS pixels, 1440×900 unless
given; `@2` (`1440x900@2`) renders it at a retina screen's density, which a
page's `srcset` and a shot's pixels follow. Its colours are light, `--dark`
makes them dark (`prefers-color-scheme`): said either way, since a browser left
to itself takes the Mac's appearance and a check would follow the Mac. A second
`start` keeps the running browser, its cookies with it, when the browser, the
window, the colours and the profile are the same; `--fresh` then clears it as
it does a tab. `stop`, or 15 minutes idle, quits the
browser and removes its profile. A file the page saves lands in the profile
(`~/Library/Caches/simdeck/web/chromium-<owner>/Downloads`), not in the
person's Downloads. An address that does not answer fails the `start` or the
`open` with the browser's reason (`net::ERR_CONNECTION_REFUSED`); a local
`file://` page opens.

**A kept profile.** `--profile <name>` starts the browser on a profile that
stays (`~/Library/Application Support/simdeck/profiles/<name>`,
`SIMDECK_PROFILE_DIR` moves the folder): a sign-in made once by hand in a
`--show` window — a passkey, another site's login — is there on every later
start, with or without a window. `stop` quits that browser by the protocol
(`Browser.close`), so its cookies reach the disk, and leaves the profile; a
cookie set by `web cookie` is given a year there, since one without an end goes
when the browser quits. One browser a profile: a second session asking for it is
told which session has it. `web profiles` lists them, `web profiles rm <name>`
removes one. `--fresh` clears the page's site in a kept profile as it does in a
tab.

**Dialogs.** An `alert`, `confirm` or `prompt` a command raises is answered by
that command and named after its output, on stderr: `confirm "Delete it?" —
accepted`. Accepted unless told — a prompt with its own default; `--dialog
dismiss` refuses, `--dialog <text>` answers a prompt with the text. A dialog
that opens between two commands — from a timer, after a request — is the
browser's own and nothing can answer it: the next command says the page does
not answer, and `web open <url>` loads it anew.

**Tabs.** A link or a script that opens a tab puts it in front, and the
session's own behind it, paused: the error for an element not found says so.
`web tabs` lists them, numbered in the order the session met them, the
session's marked; `web tab <n>` (or a part of the address or title) moves the
session there and brings that tab to the front; `web tab close` closes the
session's tab and goes back to the one that opened it.

`SIMDECK_BROWSER` and `SIMDECK_WINDOW` are `--browser` and `--window` for a
`start` that names neither: a scenario written for the simulator runs in a
desktop browser unchanged (`SIMDECK_BROWSER=chrome node check.js`). A `start`
with `--device` or `--app` stays the simulator's.

The mouse is real there. `web hover <target>` moves it onto the element and
leaves it: what shows on hover stays for the next command, a shot included.
`web click <target>` presses at the element's centre, so whatever covers it
takes the click — what `tap --touch` is in the simulator; `tap` stays the
element's `click()`. `tap --touch` needs the simulator, `hover` and `click` a
desktop browser. `web click --holding shift` holds modifiers through the click
(`cmd`, `alt`, `ctrl`, joined by `+`), `--double` clicks twice; `web drag <from>
<to>` presses on one element's centre, carries the mouse to the other's in steps
and lets go — a range dragged over, a handle moved; a page's HTML drag-and-drop
(`draggable`) is not started by it.

The keyboard is real there too (`Input.dispatchKeyEvent`): the page gets trusted
`keydown`, `beforeinput` and `keyup`, as from a hand. `web key <key>` presses any
key into whatever has the focus, its modifiers held around it — `enter`, `left`,
`shift+down`, `cmd+a`, a character; the names are `simdeck key`'s, so `delete` is
⌫ and `forwarddelete` ⌦. `web type <text>` types into the focus, key by key, any
language; `web type <target> <text>` gives the field the focus with the caret at
its end first (by `focus()`, not a click) and reads the value back. macOS turns
an editing key into a command before a field sees it and the protocol does not,
so each key carries its own (`deleteBackward`, `moveLeftAndModifySelection`,
`selectAll`; the table is `WebKeys.swift`): a combination missing there reaches
the page as an event and edits nothing. A Windows key code must not go out as
`nativeVirtualKeyCode`: with it, after a ⇧← Chrome 158 answered every mouse event 5 s
late. In the simulator `key` and `type` stay
the DOM's, as above. Not there: the clipboard (⌘C, ⌘V would be the Mac's own).

Not there: a browser without a window names itself `HeadlessChrome` in its
user agent. Chromium only: Firefox and desktop Safari speak WebDriver, another
protocol.

## From TypeScript

`simdeck-cli` on npm exports the commands as functions (`npm/simdeck/src`): `page()` is a
web session, `simulator(device?)` a simulator, `simdeck(args)` any command. It lives
beside the binary, not in the projects that use it, so both are one version: garage's copy
of it (until 2026-12-15) had to follow each new command by hand and read what started out
of a sentence. A value a script needs comes as `--json`, never out of the words a person
reads; a command added here gets its function in the same commit, and a refusal is a
`SimdeckError` with simdeck's own reason.

- Each `page()` is an owner of its own (`--as page-<id>`), started with
  `--while <its process>`. Until 0.6.0 two scenarios run by one agent were one owner: both
  started the same Chrome and each aborted the other's load (2026-12-15). A session meant
  to outlive its process is named: `page({ session })`.
- Words go after a lone `--`, so a text that begins with dashes is typed, not read as an
  option.
- `click`, `drag`, `key`, `type` are a hand's, `tap` is the element's `click()`: a check of
  what a person can do uses the first.
- It runs the binary shipped beside it; `SIMDECK_BIN` names another (a checkout's build).
- Each call is a process and a connection of its own (some 30–100 ms): nothing is held
  between two calls. One process for a whole scenario would change how the package talks to
  simdeck, not its functions.
- Its tests (`npm test` in `npm/simdeck`, one file at a time: a Safari session and the
  simulator's own tests would share the booted iPhone) drive a page in a headless Chrome and are the
  real check of the keyboard and the mouse.

## How it is built

A session asks five things of its page, whichever browser shows it
(`PageChannel.swift`): an expression's value, the cookies read, one deleted, one
set, a picture of the viewport. Everything else — finding, tapping, typing,
reading — is the page scripts, the same for every browser.

**A desktop browser** (`Chromium.swift`) is reached over the Chrome DevTools
Protocol. Started with `--remote-debugging-port=0`, the browser writes the port
it chose to `DevToolsActivePort` in its profile; the tab's WebSocket is
`ws://127.0.0.1:<port>/devtools/page/<target>`, and on it JSON commands:
`Runtime.evaluate` (which awaits a promise itself), `Network.getCookies`,
`deleteCookies` and `setCookie`, `Page.captureScreenshot`,
`Input.dispatchMouseEvent`, and `Page.navigate` for an address — a blank page
may not send itself to a file through `location`, and the protocol names a
refusal. The WebSocket is Foundation's, read with a deadline like the Unix
socket (`WebSocket.swift`). Each command's connection enables the `Page` domain
first: only then is a dialog an event (`Page.javascriptDialogOpening`) the
command can answer while it waits for its own reply; a page that does not
answer `Page.enable` in 5 s is held by a dialog opened with nobody connected.
The tabs are the browser's page targets, asked for on the tab's own socket
(`Target.getTargets`, `activateTarget`, `closeTarget`); the browser lists them
in no steady order, so the session file keeps the order it met them in.
`--blink-settings=preferredColorScheme` sets the colours. `--window-size` is the window's size,
bars included, so the viewport is measured after the start and the window
resized by the difference (`Browser.setWindowBounds`). The profile is given
`--use-mock-keychain` — a new one asks the login keychain otherwise — and a
`Preferences` file that points its downloads into itself. A process of its own
watches the session (`simdeck web watch`) and ends the browser when the session
is left idle or the browser has quit.

**The simulator.** `Sources/SimdeckCore/Web/`. The simulator's `webinspectord` listens on a Unix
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
(`PageScripts.swift`); the page's browser runs them.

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
viewport (`Page.snapshotRect`), saved and scaled as a simulator's shot is (`Screenshot.save`):
without a file it goes to the temporary folder, and `--json` gives its size, how many CSS
pixels one of its pixels is, and its glance — the layout viewport, so with the keyboard up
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
simulator up; one started with `--while <pid>` ends within seconds of that process,
killed or not, and its file with it. A holder whose connection broke ends alone: the
session's next command starts another. Safari is launched before the inspector is asked
for it, and its first connection is waited for 30 s: on a simulator just booted, Safari's
first launch took some 19 s, outlasted the old 15, and each failed try ended
webinspectord, which launchd brings back no sooner than 10 s (2026-12-15). Starts in the simulator take turns (`start.lock`): two at once would find
the same one free. Two checks at once are two simulators: one Safari's tabs share its
cookies and storage.

A desktop browser holds no simulator: each owner has a browser of its own, so
any number run at once, beside a simulator session of another owner. One owner
has one session — starting a browser ends its Safari session, and the other way
round.

**A browser a session, not a context** (2026-12-15). Playwright runs one browser and gives
each test an isolated context in it (`Target.createBrowserContext`): lighter, a quicker
start. Here each session starts a Chromium of its own on a profile of its own, and its
watch ends it with the session. A shared browser would need a process that outlives every
session and knows when the last has gone; sessions asking for another window size,
colours or a kept profile would need browsers of their own anyway; and a kept profile is
a folder, which a context is not. Four scenarios at once start in about two seconds each,
so the cost is memory. Worth revisiting when tens run side by side.

Two devices in one scenario — two players, a sender and a receiver — are two
owners: `--as <name>` makes the call's owner `<owner>-<name>`, so
`simdeck web start <url> --as guest` takes a second simulator and every later
`--as guest` call drives it.
