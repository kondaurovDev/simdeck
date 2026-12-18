# simdeck

Hands and eyes for a coding agent or a script: tap, type and read an app in the
iOS simulator, a page in its Safari, or a page in desktop Chrome. One native
binary for the Mac, called from a shell or from TypeScript.

```sh
simdeck tree                       # what is on screen: role, #identifier, label, centre
simdeck tap "Sign in"              # by label, #identifier, or what a field holds
simdeck type "Привет, café 😀"     # any language, into the focused field
simdeck wait "Welcome"
simdeck shot --max 1600            # into the temp folder; prints where, and the scale
```

## Install

```sh
brew install --cask kondaurovDev/tap/simdeck
npm i -g simdeck-cli               # or as a dev dependency, for the TypeScript API
curl -fsSL https://raw.githubusercontent.com/kondaurovDev/simdeck/main/install.sh | sh
```

An Apple silicon Mac with Xcode 27, the only version simdeck is tried on. Nothing
is added to your app or to the simulator.

## An app in the simulator

```sh
simdeck install MyApp.app && simdeck launch com.example.myapp
simdeck open "myapp://settings"    # iOS's «Open in …?» is answered
simdeck tree --json                # for a script
simdeck scroll on                  # or back; swipe 220 800 220 300
simdeck back
simdeck rotate right               # taps and the tree follow
simdeck shot header.png --crop "#header"
```

And the simulator around it:

```sh
simdeck permission grant camera com.example.myapp
simdeck alert accept               # the system prompt on screen (English), or dismiss
simdeck push com.example.myapp --title "Hi" --body "There"
simdeck location 55.75,37.61
simdeck logs com.example.myapp --last 2m --errors
simdeck biometrics enroll && simdeck biometrics match
simdeck appearance dark
simdeck status-bar clean           # 9:41, full bars
```

`--device <udid|name>` picks the simulator when more than one is booted.
`simdeck help` lists every command.

## A web page

Driven through its DOM — by `data-testid`, text or CSS — in the simulator's
Safari or in a desktop browser (Chrome, Chromium, Brave, Edge) with a profile of
its own and no window. `simdeck tree` on Safari shows the browser's bars only, and
says so: the page is read with `simdeck web tree`.

```sh
simdeck web start http://localhost:3000/                    # Safari in the simulator
simdeck web start http://localhost:3000/ --browser chrome   # or a desktop browser
simdeck web tree                   # what is on the page, with the targets to use
simdeck web type "#email" "you@example.com"
simdeck web tap "#submit"
simdeck web wait "text=Welcome"
simdeck web shot page.png
simdeck web stop
```

`web tap` calls the element's `click()`. To check what a person can do, use real
input, which a covered button does not get: `web tap --touch` in the simulator;
`web click`, `web drag` and `web key shift+down` in a desktop browser.

An app's own web view is driven the same way: `simdeck web start --app <bundle-id>`.
Sign-ins, tabs, dialogs, dark pages: [docs/web.md](docs/web.md).

## From TypeScript

The npm package carries the binary and a typed API over it. A scenario is a plain
script, or a test in the runner you already have:

```ts
import { page, simulator } from "simdeck-cli"

const phone = simulator("iPhone")
await phone.open("myapp://settings")
await phone.wait("Account")
await phone.tap("Sign out", { hold: 0.8 })
const shot = await phone.shot({ name: "settings", max: 1600 })   // { path, width, height, pointsPerPixel, glance }

const web = page()
await web.start("http://localhost:3000/", { browser: "chrome", window: "1440x900" })
await web.click("#row-1")
await web.key("shift+down")
await web.click("#delete")
await web.wait("#undo")
await web.stop()
```

Without `browser` the page is Safari in the simulator, with `touch` in place of
`click`. Each `page()` is a session of its own, with its own browser or simulator and its
own cookies, and ends with the process: scenarios run side by side, and one scenario
drives two pages. `page({ session: "shop" })` goes on with the session
`simdeck web --as shop` left open. `simdeck(["tap", "Sign in"])` runs any other command.

## With a coding agent

Let it run `simdeck` and tell it to start with `simdeck help` and `simdeck web help`.
It reads the screen as text (`tree`, `web tree`), acts by name rather than by
pixels, and takes a screenshot when the layout is the question. Two agents do not
share a web session: each Claude Code session gets its own simulator or browser, and
`SIMDECK_OWNER` names an owner for anything else.

## What it is not

- **Not a test framework.** No runner, no assertions, no recorded traces.
- **Not for every browser.** Chromium on the desktop and Safari in the simulator;
  no Firefox, no desktop Safari. For a web page across browsers, use Playwright.
- **Not for real devices**, Android, or an Intel Mac.

## Status

Early; used on its author's own apps. It drives the simulator through
Apple's private frameworks, so a new Xcode can break it until it is updated.
Known gaps and what is next: [docs/plan.md](docs/plan.md).

## Build

```sh
swift build -c release    # .build/release/simdeck
cd npm/simdeck && npm ci && SIMDECK_BIN=../../.build/release/simdeck npm test    # the TypeScript API, in Chrome
```

An Apple silicon Mac, Xcode installed (`xcode-select -p` names the one used).

## How it works

[docs/architecture.md](docs/architecture.md).

## Credits

The simulator's input wire format and the accessibility bridge follow
[idb](https://github.com/facebook/idb) by Meta (MIT), which mapped them first.

## License

MIT — [license](license).
