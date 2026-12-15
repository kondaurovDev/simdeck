// The JavaScript simdeck sends to the page; its browser runs it. Every script runs with PRELUDE.
// Only what a person could reach counts: an element covered for good is not there (a
// navigation stack keeps the covered screen in the DOM), one scrolled out of view or under
// a small pinned bar still is (docs/web.md, «What counts as visible»).
enum PageScripts {
  static let prelude = #"""
    const shown = (el) => {
      const box = el.getBoundingClientRect()
      const style = getComputedStyle(el)
      return box.width > 0 && box.height > 0 && style.visibility !== "hidden" && style.display !== "none"
    }
    const onScreen = (el) => {
      const box = el.getBoundingClientRect()
      let left = box.left, top = box.top, right = box.right, bottom = box.bottom
      for (let up = el.parentElement; up != null; up = up.parentElement) {
        const style = getComputedStyle(up)
        if (style.overflowX !== "visible" || style.overflowY !== "visible") {
          const clip = up.getBoundingClientRect()
          if (style.overflowX !== "visible") { left = Math.max(left, clip.left); right = Math.min(right, clip.right) }
          if (style.overflowY !== "visible") { top = Math.max(top, clip.top); bottom = Math.min(bottom, clip.bottom) }
        }
        if (style.position === "fixed") break
      }
      left = Math.max(left, 0); top = Math.max(top, 0)
      right = Math.min(right, innerWidth); bottom = Math.min(bottom, innerHeight)
      return right > left && bottom > top ? { left, top, right, bottom } : null
    }
    const pinned = (node) => {
      for (let up = node; up != null; up = up.parentElement) {
        const position = getComputedStyle(up).position
        if (position === "fixed" || position === "sticky") return up
      }
      return null
    }
    const scroller = (el) => {
      for (let up = el.parentElement; up != null; up = up.parentElement) {
        const style = getComputedStyle(up)
        const y = /auto|scroll/.test(style.overflowY) && up.scrollHeight > up.clientHeight + 1
        const x = /auto|scroll/.test(style.overflowX) && up.scrollWidth > up.clientWidth + 1
        if (x || y) return up
      }
      const page = document.scrollingElement
      return page != null && page.scrollHeight > page.clientHeight + 1 ? page : null
    }
    const branch = (el, hit) => {
      let node = hit
      while (node.parentElement != null && !node.parentElement.contains(el)) node = node.parentElement
      return node
    }
    const size = (box) => Math.max(box.width, 0) * Math.max(box.height, 0)
    const passable = (el, hit) => {
      const bar = pinned(hit)
      if (bar == null || bar.contains(el)) return false
      const area = scroller(el)
      if (area == null) return false
      const view = area === document.scrollingElement
        ? { left: 0, top: 0, right: innerWidth, bottom: innerHeight }
        : area.getBoundingClientRect()
      const barBox = bar.getBoundingClientRect()
      const branchBox = branch(el, hit).getBoundingClientRect()
      const cover = size(branchBox) > size(barBox) ? branchBox : barBox
      const width = Math.min(view.right, innerWidth, cover.right) - Math.max(view.left, 0, cover.left)
      const height = Math.min(view.bottom, innerHeight, cover.bottom) - Math.max(view.top, 0, cover.top)
      const seen = (Math.min(view.right, innerWidth) - Math.max(view.left, 0)) *
        (Math.min(view.bottom, innerHeight) - Math.max(view.top, 0))
      return seen > 0 && Math.max(width, 0) * Math.max(height, 0) < 0.95 * seen
    }
    const reachable = (el) => {
      const part = onScreen(el)
      if (part == null) return true
      const root = el.getRootNode()
      const space = typeof root.elementFromPoint === "function" ? root : document
      const width = part.right - part.left, height = part.bottom - part.top
      const points = [[0.5, 0.5], [0.25, 0.25], [0.75, 0.25], [0.25, 0.75], [0.75, 0.75]]
      const hits = points.map(([fx, fy]) => space.elementFromPoint(part.left + width * fx, part.top + height * fy))
      if (hits.some((hit) => hit != null && (hit === el || el.contains(hit) || hit.contains(el)))) return true
      return hits.every((hit) => hit != null && passable(el, hit))
    }
    const visible = (el) => shown(el) && reachable(el)
    const find = (target) => {
      let nodes
      if (target.startsWith("#")) {
        nodes = [...document.querySelectorAll('[data-testid="' + target.slice(1) + '"]')]
      } else if (target.startsWith("text=")) {
        const words = target.slice(5).toLowerCase()
        const has = (el) => (el.innerText ?? "").toLowerCase().includes(words)
        nodes = [...document.querySelectorAll("body *")].filter((el) => has(el) && ![...el.children].some(has))
      } else {
        nodes = [...document.querySelectorAll(target)]
      }
      return nodes.filter(visible)
    }
    """#

  // A person acts once the screen stops moving: mid-slide the covered screen's field is
  // still half there and first in the DOM. Finite CSS transitions only.
  static let moving =
    #"document.getAnimations().some((a) => a instanceof CSSTransition && a.playState === "running")"#

  static let tap = #"""
    const el = find(arguments[0])[arguments[1]]
    if (!el) return false
    el.scrollIntoView({ block: "nearest" })
    el.focus?.()
    el.click()
    return true
    """#

  // The element's centre in viewport pixels, scrolled into view, and a layer over the whole
  // viewport labelled for the accessibility hit test that places the viewport on screen.
  static let touchProbe = #"""
    const el = find(arguments[0])[arguments[1]]
    if (!el) return null
    el.scrollIntoView({ block: "center", inline: "center" })
    const box = el.getBoundingClientRect()
    const layer = document.createElement("div")
    layer.id = arguments[2]
    layer.setAttribute("role", "img")
    layer.setAttribute("aria-label", arguments[2])
    layer.style.cssText = "position:fixed;left:0;top:0;width:" + innerWidth + "px;height:" + innerHeight + "px;z-index:2147483647;background:transparent"
    document.documentElement.appendChild(layer)
    return { x: box.left + box.width / 2, y: box.top + box.height / 2, width: layer.getBoundingClientRect().width }
    """#

  // Scrolled at once, whatever the page's `scroll-behavior`: the point is read right after.
  static let centre = #"""
    const el = find(arguments[0])[arguments[1]]
    if (!el) return null
    el.scrollIntoView({ block: "center", inline: "center", behavior: "instant" })
    const box = el.getBoundingClientRect()
    return { x: box.left + box.width / 2, y: box.top + box.height / 2 }
    """#

  static let removeProbe = #"document.getElementById(arguments[0])?.remove()"#

  // Appended through the native setter, then an `input` event: the one programmatic write
  // a React-controlled field takes as typing.
  static let type = #"""
    const el = find(arguments[0])[0]
    if (!el) return null
    el.focus()
    const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype
    Object.getOwnPropertyDescriptor(proto, "value").set.call(el, el.value + arguments[1])
    el.dispatchEvent(new Event("input", { bubbles: true }))
    return el.value
    """#

  static let focusAtEnd = #"""
    const el = find(arguments[0])[0]
    if (!el) return false
    el.focus()
    if (typeof el.value === "string") { try { el.setSelectionRange(el.value.length, el.value.length) } catch {} }
    return true
    """#

  static let value = #"""
    const el = find(arguments[0])[0]
    return el ? (typeof el.value === "string" ? el.value : el.innerText) : null
    """#

  static let key = #"""
    const target = document.activeElement ?? document.body
    for (const type of ["keydown", "keyup"]) {
      target.dispatchEvent(new KeyboardEvent(type, { key: arguments[0], bubbles: true, cancelable: true }))
    }
    """#

  static let text = #"""
    const el = find(arguments[0])[arguments[1]]
    return el ? el.innerText.trim() : null
    """#

  static let texts = #"return find(arguments[0]).map((el) => el.innerText.trim())"#

  // Document order, as `find` counts: a target's `nth` is its place among the visible
  // elements it matches. A control's text is its name, so texts inside it are not listed
  // again; a password's value is not read out.
  static let tree = #"""
    const roles = { A: "link", BUTTON: "button", TEXTAREA: "textbox", SELECT: "combobox", IMG: "image",
      SUMMARY: "button", IFRAME: "iframe", NAV: "navigation", MAIN: "main", DIALOG: "dialog", FORM: "form",
      H1: "heading", H2: "heading", H3: "heading", H4: "heading", H5: "heading", H6: "heading" }
    const inputs = { checkbox: "checkbox", radio: "radio", button: "button", submit: "button", reset: "button",
      range: "slider", search: "searchbox" }
    const roleOf = (el) => {
      const given = el.getAttribute("role")
      if (given) return given
      if (el.tagName === "INPUT") return inputs[el.type] ?? "textbox"
      if (el.tagName === "A" && !el.hasAttribute("href")) return null
      return roles[el.tagName] ?? (el.isContentEditable && !el.parentElement?.isContentEditable ? "textbox" : null)
    }
    const cut = (text) => {
      const line = (text ?? "").replace(/\s+/g, " ").trim()
      return line.length > 120 ? line.slice(0, 119) + "…" : line
    }
    const named = new Set(["button", "link", "heading", "tab", "menuitem", "option", "checkbox", "radio", "switch", "textbox", "searchbox", "combobox", "slider", "image"])
    const form = (el) => /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName)
    const nameOf = (el, role) => {
      const by = (el.getAttribute("aria-labelledby") ?? "").split(/\s+/).filter(Boolean)
        .map((id) => document.getElementById(id)?.innerText ?? "").join(" ")
      const label = by || el.getAttribute("aria-label") || (form(el) && el.labels?.[0]?.innerText)
        || el.getAttribute("alt") || el.getAttribute("placeholder")
      if (label) return cut(label)
      if (form(el)) return /^(button|submit|reset)$/.test(el.type) ? cut(el.value) : ""
      return named.has(role) ? cut(el.innerText) : ""
    }
    const own = (el) => cut([...el.childNodes].filter((n) => n.nodeType === 3).map((n) => n.data).join(" "))
    const quoted = (text) => JSON.stringify(text)
    const targetOf = (el) => {
      const test = el.getAttribute("data-testid")
      if (test) return "#" + test
      if (el.id) return "[id=" + quoted(el.id) + "]"
      const name = form(el) && el.getAttribute("name")
      return name ? "[name=" + quoted(name) + "]" : null
    }
    const nodes = [], found = new Map()
    const place = (el, target) => {
      if (target == null) return 0
      if (!found.has(target)) found.set(target, find(target))
      return Math.max(found.get(target).indexOf(el), 0)
    }
    const walk = (el, depth, inName) => {
      if (/^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE)$/.test(el.tagName)) return
      if (getComputedStyle(el).display === "none") return
      if (el.parentElement?.tagName === "DETAILS" && !el.parentElement.open && el.tagName !== "SUMMARY") return
      let next = depth, covered = inName
      const role = roleOf(el), test = el.getAttribute("data-testid")
      const text = role == null ? own(el) : nameOf(el, role) || own(el)
      const listed = role != null || test || (text && !inName)
      if (listed && visible(el)) {
        const states = []
        if (el.disabled || el.getAttribute("aria-disabled") === "true") states.push("disabled")
        if (el.checked || el.getAttribute("aria-checked") === "true") states.push("checked")
        if (el.getAttribute("aria-selected") === "true") states.push("selected")
        if (el.getAttribute("aria-expanded")) states.push(el.getAttribute("aria-expanded") === "true" ? "expanded" : "collapsed")
        if (el === document.activeElement) states.push("focused")
        if (onScreen(el) == null) states.push("off-screen")
        const target = targetOf(el)
        const holds = form(el) && !/^(checkbox|radio|button|submit|reset|file)$/.test(el.type)
        nodes.push({ depth, role: role ?? "text", target, nth: place(el, target), text, states,
          value: !holds ? null : el.type === "password" ? "•".repeat(el.value.length) : cut(el.value) })
        next = depth + 1
        covered = inName || (role != null && named.has(role))
      }
      for (const child of el.children) walk(child, next, covered)
    }
    if (document.body) walk(document.body, 0, false)
    return nodes
    """#

  static let count = #"return find(arguments[0]).length"#

  // Cookies go through the inspector; the origin's storage and caches here. The leaving
  // document's writes are muted first: a composer saves its draft back on pagehide.
  static let clear = #"""
    (async () => {
      Storage.prototype.setItem = () => {}
      localStorage.clear()
      sessionStorage.clear()
      for (const db of (await indexedDB.databases?.()) ?? []) if (db.name) indexedDB.deleteDatabase(db.name)
      for (const name of (await caches?.keys()) ?? []) await caches.delete(name)
      for (const worker of (await navigator.serviceWorker?.getRegistrations()) ?? []) await worker.unregister()
      return true
    })()
    """#
}
