# How simdeck works

simdeck runs on the Mac, not inside the simulator. A simulated iOS is a set of
ordinary Mac processes, so it is reached the way Simulator.app reaches it:
through Apple's private frameworks, opened at run time (`dlopen`) and messaged
by selector name, never linked — they move between Xcodes.

| Piece                 | Source                         | What it does                                                                                                                                                                                                                                         |
| --------------------- | ------------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Devices               | `SimdeckCore/Simulator.swift`  | CoreSimulator's device set (`SimServiceContext`): the simulators, their state and screen; `lookup:error:` finds a Mach service inside one.                                                                                                            |
| Input                 | `SimdeckCore/Input.swift`      | Touches and keys to `dtuhidd`, the HID daemon inside the simulator since Xcode 27, over XPC: the service's port from `lookup:error:`, wrapped by `xpc_endpoint_create_mach_port_4sim`, the connection marked `xpc_connection_enable_sim2host_4sim`. |
| Orientation           | `SimdeckCore/Orientation.swift` | `rotate`: a device-orientation GSEvent on the device's `PurpleWorkspacePort`, as Simulator's Device → Rotate sends; `orientation`: SimulatorKit's `SimDeviceScreen` properties. |
| Keyboard              | `SimdeckCore/Keyboard.swift`   | Key names and US text (`type --keys`, `key`) to USB HID usages.                                                                                                                                                                                       |
| Accessibility         | `SimdeckCore/Accessibility.swift` | AccessibilityPlatformTranslation's `AXPTranslator` turns the simulator's accessibility into macOS elements; its delegate carries each request to the device with `-[SimDevice sendAccessibilityRequestAsync:completionQueue:completionHandler:]`.   |
| Automation session    | `SimdeckCore/AutomationSession.swift` | Xcode's remote automation session to testmanagerd (XCUIAutomation's `XCUIDeviceRemoteAutomationSession`, its connection provider `connectionProviderForSimDevice:`): opened and closed to make freshly launched apps load their accessibility; `type` sends text through its `_XCTD_sendString:keysPerSecond:`. |
| Web pages             | `SimdeckCore/Web/`             | A Safari tab through the Web Inspector socket, a desktop Chromium tab through the DevTools Protocol: sessions, the page scripts — [web.md](web.md).                                                                                                                                        |
| Browser input         | `SimdeckCore/Web/WebKeys.swift` | A desktop browser's real keys and drag: key names to `Input.dispatchKeyEvent`, each editing key with the command macOS would give it — [web.md](web.md), «A desktop browser». |
| System                | `SimdeckCore/System.swift`     | Permissions, pushes, location, logs, containers, media, the pasteboard, the status bar, booting and erasing: `simctl`. Face ID / Touch ID: the Darwin notifications Simulator's menu posts, sent with `notifyutil` inside the simulator. System prompts: the blank-named frontmost app's buttons. |
| Daemon                | `simdeck/Daemon.swift`         | `simdeck serve`: one process holding the connections (one `Input` per simulator, the translator, the device set); the CLI sends it each quick command (`SimdeckCore/Arguments.swift`, `DaemonCommands`: found by its command word, wherever the options stand) over `~/Library/Caches/simdeck/daemon.sock` as JSON (arguments, the owner variables, the working directory), starts it on first use, replaces it when the binary is newer (a release by its version, so a Homebrew and an npm copy of one version share it; a checkout's build by its time), and runs the command itself when it cannot reach it. It ends after 10 min idle. |
| CLI                   | `simdeck/main.swift`, `Web.swift` | The commands, target matching, text and JSON output.                                                                                                                                                                                                 |
| npm package           | `npm/simdeck`                  | `simdeck-cli`: a Node launcher, the binary beside it and the TypeScript API (`src`: `simulator()`, `page()`), a process per call — [web.md](web.md), «From TypeScript». |

## Input: why dtuhidd

Until Xcode 26 input went through the Indigo channel (`SimDeviceLegacyHIDClient`,
the messages `IndigoHIDMessageFor*` build). From CoreSimulator 1155.4 (Xcode 27)
the guest drops Indigo keys and buttons and loses touches on some boots, so
simdeck speaks only `dtuhidd`: one XPC dictionary per event —
`messageType` (`IndigoDigitizerEvent`, `IndigoKeyboardButtonEvent`),
`featureIdentifier` (the service name), `isBarrier`, `payload`. A touch is a
contact in 0…1 of the screen with a phase (start, position, end); a key is a
HID usage with state 1 (down) or 2 (up). The daemon is launched on demand, so a
connection first round-trips a barrier carrying key usage 0, which the guest
does not see as a key.

**One connection per simulator, the daemon's (2026-12-03).** `dtuhidd` keeps a subscriber
for every connection it was given: it sees the peer go («invalidated because the client
process … exited») and the subscriber stays, and each new connection's six virtual services
notify all of them: a `dtuhidd` restarted ten minutes before sent 67 notifications per
service, and 78 after eleven more connections. An iPhone simulator up for six days lost short taps (down
and up 50 ms apart) in React Native apps while a long press, a swipe and Settings still
answered; restarting `dtuhidd` (its pid from `xcrun simctl spawn <udid> launchctl list`,
`kill`; launchd brings it back) made them work again. So every command that touches the HID
service runs in the daemon, found by its command word — until this day the CLI looked at the
first word only, and `simdeck --device <name> tap`, how a script names one of two booted
simulators, ran in a process of its own, a connection a command. To see it: `xcrun simctl
spawn <udid> log show --predicate 'process == "dtuhidd"' --last 1m | grep -c
ClientServiceNotification` after a tap — none through the daemon, six per subscriber from a
process of its own (`SIMDECK_NO_DAEMON=1`).

**Kept by the connection, not by a list (2026-12-08).** The list of command words left two
doors open. `web tap --touch`: a `web` command runs in its caller's process, and its touch
connected from there, a subscriber a touch — an iPad's `dtuhidd` answered a new connection
with 1,725 notifications, some 290 subscribers. And `open`, whose tap on iOS's «Open in …?»
did the same. `Input.for` now refuses to connect in a process that is neither the daemon nor
running a quick command the daemon could not take (`Input.permitted`): a new path fails on
its first run instead of leaking. `web tap --touch` asks the daemon where its page point is
on screen (the hidden `page-point`) and for the tap; `open` asks it for the tap
(`Daemon.answer`) — once the prompt's button has stood still for 0.4 s, since a touch while
the prompt slides in is lost, which the old connection's own start-up had hidden. A build
from the checkout (version `0.0.0-dev`) keeps a daemon of its own (`daemon-dev.sock`):
beside an installed simdeck each ended the other's daemon on every call, a connection a
time.

## Accessibility: what to expect

- An app launched fresh answers with an empty element until some automation
  client has asked for its accessibility — a React Native dev client stayed
  empty for good. When a read comes back empty simdeck opens Xcode's remote
  automation session once (what UI tests connect through) and closes it: the
  running apps load their accessibility and keep it. Its `AutomationEnabled`
  and `ApplicationAccessibilityEnabled` defaults stay as they were. An app
  launched after that needs the session again; `tree` retries for up to 3 s.
- A system prompt (`Open in "…"?`, a permission alert) is the frontmost
  application while it is up, so `tree` and `tap` reach it.
- When the translator names no frontmost application (Safari on an iPad, a
  scene beside a hidden window), the app is read by the pid of the element at
  the screen's centre.
- The on-screen keyboard is not in the app's tree either; a hit test low on the
  screen lands on its keys, which is how `keyboard` reads whether it is up. Each
  `dtuhidd` session registers virtual devices, a keyboard among them, so key
  presses switch iOS to hardware-keyboard mode; Eject (Consumer usage 0xB8, as
  an iPad keyboard's key) brings the on-screen keyboard back.
- A web page is a process of its own and is not in its app's tree; `at` reaches
  its elements one point at a time.
- The hit test (`at`, `keyboard`, `web tap --touch`) takes its point in the
  digitizer's portrait frame, like a touch, and answers with frames as the
  screen stands; a web page not yet asked for its accessibility answers no hit
  test until the automation session wakes it.
- Frames are in points, the top left of the screen as it stands at 0,0: a turned
  device's tree, like its screenshot, comes upright (Xcode 27). The digitizer
  takes touches in its portrait frame, so `Input` turns each point by the
  orientation (`right`: `(y, height − x)` of the portrait screen; `left` the
  other way; `upside-down` mirrored) — measured by tapping Safari's Tabs button.

## The simulator around the app

- `simctl privacy` takes `camera`, which its help does not list; it refuses
  `notifications` (SpringBoard keeps them, not TCC), so those go through the
  app's prompt and `alert accept`.
- A push to an app not allowed notifications is reported as an error (simctl: «Source
  is not authorized»), though an app on screen may have received it.
- `alert` knows the English buttons only.
- `logs` leaves out Apple's subsystems (`--all` keeps them). `print` goes to
  stdout, never to the log.
- The pasteboard may follow the Mac's (`PasteboardAutomaticSync`), which then
  overwrites what `clipboard set` writes: the set is read back and fails, and
  `get` does not print what equals the Mac's clipboard.
- `boot`, `shutdown`, `erase` and `clone` need `--device`; `erase` and `clone`
  take only a simulator that is shut down.
