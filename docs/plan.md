# Plan

Status: first version works on Xcode 27 / iOS 27.2 (2026-11-28) — devices,
screen, tree, at, tap (and long press), swipe, type, key, wait, and Safari
through its Web Inspector (`simdeck web`, [web.md](web.md)) — checked on an
iPhone 18 Pro Max simulator: Settings navigated by label, text typed into
Shortcuts' search, iOS's «Open in …?» prompt read and cancelled.

## Known gaps

- **A web page is not in the tree.** Its content is a process of its own
  (WebContent), which the app's tree does not reach: `tree` shows Safari's bars
  and tabs, `at` reads any element of the page by point. idb finds such content
  by hit-testing a grid of points over what the app's tree leaves uncovered
  (`discoverRemoteElements`) — slow, and flat. Climbing from a hit element to
  the page's root does not work: its platform element answers no
  `accessibilityParent`. A page is better driven through Safari's Web Inspector
  (`simdeck web`) than through accessibility. Safari's tree ends with a note that
  says so (`note` in `--json`): its bars alone were taken for a broken tree
  (2026-12-18). An app's web view gets no note — nothing in its tree marks it.
- _Fixed 2026-11-28:_ Safari on an iPad (a scene beside a hidden window) gave no
  tree at all — `frontmostApplicationWithDisplayId:` answers nothing for it. The
  app is now read by the pid of the element at the screen's centre
  (`translationApplicationObjectForPid:`).
- _Fixed 2026-11-28:_ an app launched fresh (the Ledger dev client opened by its
  link) answered an empty application to every read until an automation client
  had asked — AXe woke it, simdeck alone did not for 18 s. simdeck now opens and
  closes Xcode's remote automation session (testmanagerd, XCUIAutomation) once
  when a read comes back empty; the running apps then load their accessibility.
  About 0.6 s, once per call, and nothing changes on the device.
- _Fixed 2026-11-28:_ portrait only. `rotate` and `orientation`; the tree and a
  screenshot come turned upright on Xcode 27, and touches are turned into the
  digitizer's portrait frame (checked on Safari: right and left on an iPhone,
  upside-down on an iPad).
- _Fixed 2026-11-28:_ US keyboard only. `type` goes through testmanagerd's
  `_XCTD_sendString:keysPerSecond:` (what XCUITest's typeText uses) on the
  automation session: any language, emoji included, and no hardware keyboard is
  announced; `--keys` keeps the US key presses.
- _Fixed 2026-11-28:_ every command connected anew. `simdeck serve` keeps the
  connections; a tree read is 0.02 s through it (0.23 s without), a tap 0.17 s.
- _Fixed 2026-11-28:_ the on-screen keyboard could not be brought back. Each
  `dtuhidd` session registers virtual devices, a keyboard among them, so key
  presses (`key`, `type --keys`) put iOS in hardware-keyboard mode and hide the
  on-screen keyboard; Simulator's old ⌘K (an Indigo button) is dropped on
  Xcode 27. The HID Consumer usage Eject (0xB8) toggles it, as on an iPad's
  keyboard: `simdeck keyboard show|hide|toggle`, its state read from the key a
  hit test finds low on the screen.
- **`button home` does nothing on a device without a home button** (every Face ID
  model): `swipe … --edge bottom` is home there.
- **A locked screen's tree is the home screen behind it.** The lock button's
  first press turns the display off, the second wakes it; a swipe up from the
  bottom edge on a sleeping display leaves it dimmed.

- **The screen's orientation was out of reach for some minutes** (an iPad Pro simulator,
  2026-12-08): first a read that never returned — SimulatorKit's `SimDeviceScreen` init
  waiting on a queue of its own — then a minute of «out of reach», then fine. Not
  reproduced since: with the daemon up or down, the display off, a debug build. A read now
  gives up after 5 s, tries the screen's properties for a second, and names the step that
  gave nothing.
- **A dialog that opens between two commands in a desktop browser** holds the
  page, and nothing can answer it but loading the page anew: the browser hands a
  dialog only to a connection that is there when it opens ([web.md](web.md),
  «A desktop browser»). A process that stays connected for the session could
  answer those too.

## Next

In order of use:

1. **A scenario in one call:** `simdeck run <steps.json>` — taps, typing, waits
   and shots in order, the first failure stopping it with a screenshot — so a
   repeatable check needs no Node script.
2. **Video:** `simdeck record <file> [--seconds]` over `simctl io recordVideo`,
   cropped and scaled like `shot` — a flow shown whole, not as frames.
3. **A web page in the tree,** for a check that mixes native and web: content
   from another process found by hit-testing a grid over what the app's tree
   leaves uncovered, as idb does (Known gaps above). Only when such a check needs
   it; a page alone is `simdeck web`.
4. **Real devices** over USB (CoreDevice): input, the tree and screenshots on an
   iPhone. Large; only if a check needs the hardware.
5. **Screenshots compared:** `simdeck diff <before> <after>` — the changed
   regions of two folders of shots (garage's `native-tour` before and after a
   refactor) marked on a picture each.

## Done

- 2026-12-15: 0.6.1 — `web start` on a simulator just booted connects at the first try
  (Safari launched first, its connection waited for 30 s), and a Safari session left by its
  script removes its own file — checked on an iPad Pro booted afresh twice and an iPhone 18
  Pro Max, iOS 27.2.
- 2026-12-15: the simulator's commands as typed functions (`simulator()`), each `page()` a
  session of its own that ends with its process (`web start --while <pid>`), `scroll
  on|back`, `alert --json`, `shot` and `web shot` without a file (the temporary folder,
  `--name`) answering one shape with a glance of the picture, words after `--` ([web.md](web.md), «From TypeScript») —
  checked in Chrome with several pages at once and a killed scenario, and in an iPhone's
  Settings. Known gap: the simulator's own commands have no owner, so two agents can tap
  in one phone.
- 2026-12-15: in a desktop browser — real keys and typing (`web key`, `web type`),
  `web click --holding` and `--double`, `web drag`; the TypeScript API in the npm
  package ([web.md](web.md), «From TypeScript»).
- 2026-12-08: in a desktop browser — `--dark`, `--profile <name>` (a profile
  kept between sessions), `web tabs` / `web tab`, a dialog answered by the
  command that raises it (`--dialog`), a local file or a refused address by
  `Page.navigate`; and input only through the background process, `web tap
  --touch` and `open` included ([architecture.md](architecture.md), «Input: why
  dtuhidd»).
- 2026-12-08: `web start <url> --browser chrome` — a desktop Chromium browser of
  the session's own, driven by the same commands over the Chrome DevTools
  Protocol, with `web hover` and `web click` for a real mouse
  ([web.md](web.md), «A desktop browser») — checked on Chrome 158, macOS 27.2,
  with and without a window; Safari in an iPad simulator driven as before.
- 2026-12-03: a command reaches the background process by its command word, wherever
  `--device` stands, and `keyboard`, `type`, `alert` go there too — `dtuhidd` keeps a
  subscriber for every connection, and a simulator up for days lost short taps
  ([architecture.md](architecture.md), «Input: why dtuhidd»).
- 2026-11-30: `web tree` and `web start --app <bundle-id>` (an app's WKWebView) —
  checked on an iPhone 17 simulator, iOS 27.2.
- 2026-11-30: `permission`, `alert`, `push`, `location`, `logs`, `container`,
  `media`, `clipboard`, `status-bar`, `biometrics`, `boot`, `shutdown`, `erase`,
  `clone` — checked on an iPhone 17 simulator, iOS 27.2 (`clipboard set` only with
  the pasteboard following the Mac's, where it refuses).
- 2026-11-28: 0.1.0 released — GitHub release, `simdeck-cli` on npm (trusted
  publishing), `kondaurovDev/tap/simdeck`, `install.sh`.
- 2026-11-28: edge swipes (`swipe --edge`), hardware buttons (`button`: lock,
  siri, volume, home where there is one).
- 2026-11-28: `shot`, `apps`, `install`, `launch`, `terminate`, `uninstall`,
  `open`; `back`, `scroll`, `appearance`, `safari-extension`, `type --into`,
  devices named by a part of their name.
- 2026-11-28: the background process (`simdeck serve`, `daemon`), quick commands
  only.
- 2026-11-28: two devices in one Safari scenario (`web … --as <name>`).
- 2026-11-28: the release prepared, not published.
- 2026-11-28: `keyboard show|hide|toggle`.
- 2026-11-28: `web tap --touch` — a real touch on a page's element (iPhone upright
  and turned, iPad).
