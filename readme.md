# simdeck

Drive the iOS simulator from the command line — tap, swipe, type and read the
screen — for you, a script, or a coding agent. One native binary, nothing else
to install: it talks to the simulator through the same private frameworks
Simulator.app uses.

```sh
simdeck tree                      # what is on screen: role, #identifier, label, centre
simdeck tap "Sign in"             # by label, #identifier, or what a field holds
simdeck type "Привет, café 😀"    # any language, into the focused field
simdeck key enter
simdeck wait "Welcome" --timeout 10
simdeck swipe 220 800 220 300     # scroll
simdeck tree --json               # for a script
simdeck shot screen.png --max 1600 --crop "#header"
simdeck install MyApp.app && simdeck launch com.example.myapp
simdeck open "myapp://settings"   # iOS's «Open in …?» is answered
simdeck rotate right              # left | right | upside-down | portrait; taps and the tree follow
simdeck swipe 220 952 220 500 --edge bottom   # home; --edge left is back
simdeck button lock               # lock, siri, volume-up, volume-down, home
```

The simulator around the app:

```sh
simdeck permission grant camera com.example.myapp   # no prompt; notifications only through one
simdeck alert accept              # the system prompt on screen (English), or dismiss
simdeck push com.example.myapp --title "Hi" --body "There"   # or a JSON file
simdeck location 55.75,37.61      # or route, run <scenario>, list, clear
simdeck logs com.example.myapp --last 2m --errors   # --follow to stream
simdeck biometrics enroll && simdeck biometrics match   # Face ID / Touch ID; fail
simdeck container com.example.myapp   # its data folder on the Mac
simdeck media photo.png
simdeck status-bar clean          # 9:41, full bars; clear brings the real one back
simdeck clone "Copy" --device "iPhone 18"   # boot, shutdown, erase too
```

`--device <udid|name>` picks the simulator when more than one is booted.
`simdeck help` lists every command.

A web app in Safari is driven through its DOM instead — by `data-testid`, text
or CSS, through the simulator's Web Inspector:

```sh
simdeck web start http://localhost:3000/ --fresh
simdeck web tree                  # what is on the page, with the targets to use
simdeck web type "#email" "you@example.com"
simdeck web tap "#submit"
simdeck web wait "text=Welcome"
simdeck web stop
```

An app's own web view is driven the same way: `simdeck web start --app <bundle-id>`.
So is a desktop browser on the Mac — Chrome, Chromium, Brave or Edge, one of
the session's own with no window — for a web app's wide layout:
`simdeck web start <url> --browser chrome --window 1920x1080`, with a real mouse
and keyboard (`web click`, `web drag`, `web key shift+down`, `web type`), its tabs and dialogs, light or `--dark`, and a
profile that keeps a sign-in (`--profile <name>`). [docs/web.md](docs/web.md).

Commands run in a background process that keeps the simulators' connections
warm (a tree read in ~20 ms); it starts on first use and ends when idle.

## From TypeScript

A scenario is a script: the npm package carries the binary and a typed API over it, one
call a step, for Node's own test runner, vitest or a plain script.

```ts
import { page } from "simdeck-cli"

const web = page()
await web.start("http://localhost:3000/", { browser: "chrome", window: "1440x900" })
await web.click("#row-1")
await web.key("shift+down")
await web.click("#delete")
await web.wait("#undo")
await web.stop()
```

Without `browser` the same page is Safari in the simulator (`touch` in place of `click`).
`simdeck([...])` runs any other command. [docs/web.md](docs/web.md), «From TypeScript».

## Install

```sh
brew install kondaurovDev/tap/simdeck
npm i -g simdeck-cli
curl -fsSL https://raw.githubusercontent.com/kondaurovDev/simdeck/main/install.sh | sh
```

## Status

Early. Works on Xcode 27 / iOS 27; older toolchains are not tried. What is done
and what is next: [docs/plan.md](docs/plan.md).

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
