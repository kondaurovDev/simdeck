import { randomUUID } from "node:crypto"

import { commander, outliving } from "./command.mts"
import { shooter, type Shot } from "./shot.mts"

export type StartOptions = {
  /** A simulator by its UDID, its name or a part of it. */
  device?: string
  /** Cookies and the origin's storage cleared. */
  fresh?: boolean
  /** A desktop browser of the session's own: chrome, chromium, brave, edge or a path. */
  browser?: string
  /** Its viewport: `1440x900`, `1440x900@2`. */
  window?: string
  dark?: boolean
  /** A window on screen; without it the browser has none. */
  show?: boolean
  /** A profile kept between sessions. */
  profile?: string
}

/** What started: a desktop browser by its name and viewport, a simulator by its UDID. */
export type Started = {
  browser?: string
  udid?: string
  reused: boolean
  width?: number
  height?: number
}

export type Nth = { nth?: number }

/** A line of `tree()`: `target` with `nth` is what the other calls take. */
export type PageNode = {
  role: string
  target?: string
  nth: number
  text: string
  value?: string
  states: string[]
  depth: number
}

/**
 * A page — Safari in the simulator, or a desktop browser — driven by `simdeck web`, one
 * call a step. A target is `#<data-testid>`, `text=<words>` or a CSS selector, visible
 * elements only.
 *
 * Each `page()` is a session of its own — its browser or its simulator, its cookies — so
 * scenarios run at once and one scenario drives two; it ends with the process. `session`
 * takes one that outlives it instead: a name is the command line's `--as <name>`, `true`
 * the session `simdeck web` drives without one.
 */
export function page({ session }: { session?: string | true } = {}) {
  const own = session === undefined
  const { run, json } = commander(["web"], {
    as: own ? `page-${randomUUID().slice(0, 8)}` : session === true ? undefined : session,
  })
  const act = async (...args: Parameters<typeof run>) => {
    await run(...args)
  }

  return {
    start: (url?: string, options: StartOptions = {}) =>
      json<Started>("start", url === undefined ? [] : [url], {
        ...options,
        while: own ? process.pid : undefined,
      }),
    stop: () => act("stop"),
    /** A URL, or a path on the page's origin; the address it arrived at. */
    open: async (target: string) => (await run("open", [target])).replace(/^opened /, ""),
    url: () => run("url"),
    /** Set for the page's host, then the page is loaded anew. */
    cookie: (
      cookie: string,
      value: string,
      options: { httpOnly?: boolean; secure?: boolean } = {},
    ) => act("cookie", [cookie, value], options),

    // A hand.
    /** A real click at the element's centre: what covers it takes the click (a desktop browser). */
    click: (target: string, options: Nth & { holding?: string; double?: boolean } = {}) =>
      act("click", [target], options),
    /** A real touch on the element (the simulator). */
    touch: (target: string, options: Nth & { hold?: number } = {}) =>
      act("tap", [target], { ...options, touch: true }),
    /** The mouse moved onto the element and left there (a desktop browser). */
    hover: (target: string, options: Nth = {}) => act("hover", [target], options),
    /** The mouse pressed on one element, carried to the other and let go (a desktop browser). */
    drag: (from: string, to: string, options: Nth = {}) => act("drag", [from, to], options),
    /** A key into whatever has the focus: `enter`, `shift+down`, `cmd+a`, a character. */
    key: (key: string) => act("key", [key]),
    /** Key presses into whatever has the focus (a desktop browser). */
    type: (text: string) => act("type", [text]),
    /** Typed after what the field holds; the value read back. */
    typeInto: (target: string, text: string) => json<string>("type", [target, text]),
    /** The element's `click()`: no mouse, no touch — what covers the element does not count. */
    tap: (target: string, options: Nth = {}) => act("tap", [target], options),

    // What is on the page.
    /** What a person could reach: role, target, text, value, state. */
    tree: () => json<PageNode[]>("tree"),
    text: (target: string, options: Nth = {}) => run("text", [target], options),
    texts: (target: string) => json<string[]>("texts", [target]),
    count: async (target: string) => Number(await run("count", [target])),
    /** Until one is visible; throws after `seconds`. */
    wait: (target: string, seconds = 10) =>
      act("wait", [target], { timeout: seconds }, outliving(seconds)),
    /** Until none is visible; throws after `seconds`. */
    gone: (target: string, seconds = 10) =>
      act("gone", [target], { timeout: seconds }, outliving(seconds)),
    /** An expression's value in the page, a promise awaited. `Value` is the caller's word for it. */
    evaluate: <Value = unknown,>(js: string) => json<Value>("eval", [js]),
    /** The viewport as its browser renders it; a point is a CSS pixel. */
    shot: shooter<{ max?: number }>((file, { name, max }) =>
      json<Shot>("shot", file === undefined ? [] : [file], { name, max }),
    ),
  }
}

export type Page = ReturnType<typeof page>
