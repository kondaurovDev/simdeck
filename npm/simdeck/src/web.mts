import { simdeck } from "./run.mts"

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

/**
 * A page — Safari in the simulator, or a desktop browser — driven by `simdeck web`, one
 * call a step. A target is `#<data-testid>`, `text=<words>` or a CSS selector, visible
 * elements only. `name` is a second session in one scenario (`--as`).
 */
export function page(name?: string) {
  const web = (...args: Array<string | number>) =>
    simdeck(["web", ...args.map(String), ...(name == null ? [] : ["--as", name])])
  const json = async (...args: Array<string | number>): Promise<unknown> =>
    JSON.parse(await web(...args, "--json"))
  const nthOf = (options: Nth) => (options.nth == null ? [] : ["--nth", options.nth])

  return {
    start: async (url?: string, options: StartOptions = {}): Promise<Started> => {
      const started = await json(
        "start",
        ...(url == null ? [] : [url]),
        ...(options.fresh ? ["--fresh"] : []),
        ...(options.device == null ? [] : ["--device", options.device]),
        ...(options.browser == null ? [] : ["--browser", options.browser]),
        ...(options.window == null ? [] : ["--window", options.window]),
        ...(options.dark ? ["--dark"] : []),
        ...(options.show ? ["--show"] : []),
        ...(options.profile == null ? [] : ["--profile", options.profile]),
      )
      return started as Started
    },
    stop: async () => {
      await web("stop")
    },
    /** A URL, or a path on the page's origin; the address it arrived at. */
    open: async (target: string) => (await web("open", target)).replace(/^opened /, ""),
    url: () => web("url"),
    /** Set for the page's host, then the page is loaded anew. */
    cookie: async (
      cookie: string,
      value: string,
      options: { httpOnly?: boolean; secure?: boolean } = {},
    ) => {
      await web(
        "cookie",
        cookie,
        value,
        ...(options.httpOnly ? ["--http-only"] : []),
        ...(options.secure ? ["--secure"] : []),
      )
    },

    /** The element's `click()`: no mouse, no touch — what covers the element does not count. */
    tap: async (target: string, options: Nth = {}) => {
      await web("tap", target, ...nthOf(options))
    },
    /** A real touch on the element (the simulator). */
    touch: async (target: string, options: Nth & { hold?: number } = {}) => {
      await web(
        "tap",
        target,
        "--touch",
        ...nthOf(options),
        ...(options.hold == null ? [] : ["--hold", options.hold]),
      )
    },
    /** A real click at the element's centre: what covers it takes the click (a desktop browser). */
    click: async (
      target: string,
      options: Nth & { holding?: string; double?: boolean } = {},
    ) => {
      await web(
        "click",
        target,
        ...nthOf(options),
        ...(options.holding == null ? [] : ["--holding", options.holding]),
        ...(options.double ? ["--double"] : []),
      )
    },
    /** The mouse moved onto the element and left there (a desktop browser). */
    hover: async (target: string, options: Nth = {}) => {
      await web("hover", target, ...nthOf(options))
    },
    /** The mouse pressed on one element, carried to the other and let go (a desktop browser). */
    drag: async (from: string, to: string, options: Nth = {}) => {
      await web("drag", from, to, ...nthOf(options))
    },
    /** A key into whatever has the focus: `enter`, `shift+down`, `cmd+a`, a character. */
    key: async (key: string) => {
      await web("key", key)
    },
    /** Key presses into whatever has the focus (a desktop browser). */
    type: async (text: string) => {
      await web("type", text)
    },
    /** Typed after what the field holds; the value read back. */
    typeInto: async (target: string, text: string) => String(await json("type", target, text)),

    text: (target: string, options: Nth = {}) => web("text", target, ...nthOf(options)),
    texts: async (target: string) => {
      const values = await json("texts", target)
      return Array.isArray(values) ? values.map(String) : []
    },
    count: async (target: string) => Number(await web("count", target)),
    /** Until one is visible; throws after `seconds`. */
    wait: async (target: string, seconds = 10) => {
      await web("wait", target, "--timeout", seconds)
    },
    /** Until none is visible; throws after `seconds`. */
    gone: async (target: string, seconds = 10) => {
      await web("gone", target, "--timeout", seconds)
    },
    /** An expression's value in the page; a promise is awaited. */
    evaluate: (js: string) => json("eval", js),
    /** The page as its browser renders it. */
    shot: (file: string, options: { max?: number } = {}) =>
      web("shot", file, ...(options.max == null ? [] : ["--max", options.max])),
  }
}

export type Page = ReturnType<typeof page>
