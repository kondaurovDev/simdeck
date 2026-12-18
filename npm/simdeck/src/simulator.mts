import { commander, outliving } from "./command.mts"
import { shooter, type Shot } from "./shot.mts"

export type Point = { x: number; y: number }
/** In points, upright as the device stands. */
export type Frame = Point & { width: number; height: number }

/** A node of the accessibility tree. */
export type Element = {
  role: string
  label?: string
  value?: string
  /** A React Native `testID`, a UIKit `accessibilityIdentifier`. */
  identifier?: string
  frame: Frame
  children: Element[]
  /** On the root, when the screen holds what the tree cannot show (Safari's page). */
  note?: string
}

/** `#identifier`, a label, or what a field holds; a point; an element read earlier. */
export type Target = string | Point | Element

export type Orientation = "portrait" | "left" | "right" | "upside-down"
export type HardwareButton = "home" | "lock" | "siri" | "volume-up" | "volume-down"
export type Screen = { width: number; height: number; scale: number; orientation: Orientation }
export type App = { bundleId: string; name: string }
/** iOS's own prompt on screen. */
export type Alert = { texts: string[]; buttons: Element[] }
export type Device = {
  udid: string
  name: string
  state: "Booted" | "Shutdown" | (string & {})
  runtime: string
}

const centre = ({ frame }: Element): Point => ({
  x: frame.x + frame.width / 2,
  y: frame.y + frame.height / 2,
})

const wordsOf = (target: Target): Array<string | number> => {
  if (typeof target === "string") return [target]
  const { x, y } = "frame" in target ? centre(target) : target
  return [x, y]
}

const coordinate = ({ latitude, longitude }: Coordinate) => `${latitude},${longitude}`
export type Coordinate = { latitude: number; longitude: number }

/** The simulators of this Mac, the booted ones first. */
export const devices = () => commander([], {}).json<Device[]>("devices")

/**
 * A simulator driven by `simdeck`, one call a step. `device` is its UDID, its name or a part
 * of it; without one, the only booted simulator. What fails throws a `SimdeckError` with
 * simdeck's own reason, and so does a call with no answer in `timeoutMs` (three minutes).
 */
export function simulator(device?: string, { timeoutMs }: { timeoutMs?: number } = {}) {
  const { run, json } = commander([], { device }, timeoutMs)
  const act = async (...args: Parameters<typeof run>) => {
    await run(...args)
  }

  return {
    device,

    // What is on screen.
    /** The frontmost app's accessibility tree. */
    tree: () => json<Element>("tree"),
    at: ({ x, y }: Point) => json<Element>("at", [x, y]),
    screen: () => json<Screen>("screen"),
    /** Until the target is on screen; throws after `seconds`. */
    wait: async (target: string, seconds = 5) =>
      JSON.parse(
        await run("wait", [target], { timeout: seconds, json: true }, outliving(seconds)),
      ) as Element,
    /** A PNG of the screen; `max` bounds its longer side in pixels, `crop` is a target or a frame. */
    shot: shooter<{ max?: number; crop?: string | Frame }>((file, { name, max, crop }) =>
      json<Shot>("shot", file === undefined ? [] : [file], {
        name,
        max,
        crop: typeof crop === "object" ? [crop.x, crop.y, crop.width, crop.height].join() : crop,
      }),
    ),

    // A hand.
    /** `hold` in seconds: 0.8 is a long press. */
    tap: (target: Target, options: { nth?: number; hold?: number } = {}) =>
      act("tap", wordsOf(target), options),
    swipe: (
      from: Point,
      to: Point,
      options: { duration?: number; edge?: "top" | "left" | "bottom" | "right" } = {},
    ) => act("swipe", [from.x, from.y, to.x, to.y], options),
    /** Half a screen: `on` reads further, `back` returns. */
    scroll: (way: "on" | "back") => act("scroll", [way]),
    /** A `#back` or `#close` button, else the edge swipe. */
    back: () => act("back"),
    /** Into the focused field, any language; `into` taps a field first. */
    type: (text: string, options: { into?: string } = {}) => act("type", [text], options),
    /** `enter`, `cmd+a`, `shift+tab`, a character; several are pressed in turn. */
    key: (...keys: [string, ...string[]]) => act("key", keys),
    button: (button: HardwareButton, options: { hold?: number } = {}) =>
      act("button", [button], options),
    rotate: (orientation: Orientation) => act("rotate", [orientation]),
    keyboard: {
      isUp: async () => (await run("keyboard")) === "up",
      show: () => act("keyboard", ["show"]),
      hide: () => act("keyboard", ["hide"]),
    },

    // Apps.
    apps: (options: { all?: boolean } = {}) => json<App[]>("apps", [], options),
    install: (path: string) => act("install", [path]),
    uninstall: (bundleId: string) => act("uninstall", [bundleId]),
    /** Until it is on screen. */
    launch: (bundleId: string, options: { timeout?: number } = {}) =>
      act("launch", [bundleId], options),
    terminate: (bundleId: string) => act("terminate", [bundleId]),
    /** A link; iOS's «Open in …?» is answered. */
    open: (url: string) => act("open", [url]),
    logs: async (
      bundleId: string,
      options: { last?: string; errors?: boolean; all?: boolean } = {},
    ) => (await run("logs", [bundleId], options)).split("\n").filter((line) => line !== ""),
    /** An app's folder on the Mac. */
    container: (bundleId: string, kind: "app" | "data" | (string & {}) = "data") =>
      run("container", [bundleId, kind]),

    // The simulator around them.
    alert: {
      /** iOS's prompt, or null when there is none. */
      read: () => json<Alert | null>("alert"),
      accept: () => act("alert", ["accept"]),
      dismiss: () => act("alert", ["dismiss"]),
    },
    /** Not notifications: iOS keeps those behind its own prompt. */
    permission: (action: "grant" | "revoke" | "reset", service: string, bundleId: string) =>
      act("permission", [action, service, bundleId]),
    push: (bundleId: string, notification: { title: string; body?: string } | { file: string }) =>
      "file" in notification
        ? act("push", [bundleId, notification.file])
        : act("push", [bundleId], notification),
    location: {
      set: (at: Coordinate) => act("location", [coordinate(at)]),
      /** `speed` in metres a second. */
      route: (points: Coordinate[], options: { speed?: number } = {}) =>
        act("location", ["route", ...points.map(coordinate)], options),
      clear: () => act("location", ["clear"]),
    },
    appearance: (mode: "light" | "dark") => act("appearance", [mode]),
    statusBar: {
      /** Full bars and battery at `time`, 9:41 unless given. */
      clean: (options: { time?: string } = {}) => act("status-bar", ["clean"], options),
      clear: () => act("status-bar", ["clear"]),
    },
    biometrics: (action: "enroll" | "unenroll" | "match" | "fail") => act("biometrics", [action]),
    clipboard: {
      get: () => run("clipboard", ["get"]),
      set: (text: string) => act("clipboard", ["set", text]),
    },
    media: (...files: [string, ...string[]]) => act("media", files),
    safariExtension: (bundleId: string) => act("safari-extension", [bundleId]),
    boot: () => act("boot"),
    shutdown: () => act("shutdown"),
  }
}

export type Simulator = ReturnType<typeof simulator>
