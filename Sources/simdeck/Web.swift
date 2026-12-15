import Foundation
import SimdeckCore

let webUsage = """
  simdeck web — a page driven through its DOM: Safari (or an app's web view) in the simulator, or a desktop browser

    simdeck web start [url] [--fresh]    take the tab on screen (send it to url); --fresh clears cookies and storage;
                                         --json: what started, for a script;
                                         --while <pid>: the session ends with that process
    simdeck web start --app <bundle-id>  the web view that app shows (isInspectable = true); the rest is the same
    simdeck web start <url> --browser chrome   a desktop browser of the session's own, no window: chrome, chromium,
                                         brave, edge or a path; --window 1440x900[@2] its viewport, --show a window,
                                         --dark its colours, --profile <name> a profile kept between sessions
    simdeck web tree                     what is on the page: role, target, text, value, state (--json)
    simdeck web open <url|/path>         navigate; a path is on the page's origin
    simdeck web tap <target>             scroll into view and click; --touch: a real touch on it
    simdeck web hover <target>           the mouse moved onto it and left there (a desktop browser)
    simdeck web click <target>           a real click at its centre: what covers it takes the click (a desktop browser)
    simdeck web type <target> <text>     append to a field; the value is read back
    simdeck web key enter|escape|tab     on the focused element
    simdeck web text <target>            its text      simdeck web texts <target>   every match's
    simdeck web count <target>           how many visible elements match
    simdeck web wait <target>            until one is visible (--timeout, 10 s)
    simdeck web gone <target>            until none is visible
    simdeck web eval <js>                an expression's value; a promise is awaited
    simdeck web url                      the page's address
    simdeck web cookie <name> <value>    set for the page's host, then reload (--http-only, --secure)
    simdeck web shot [file.png]          the page as its browser renders it (--max <px> to scale down; without
                                         a file, the temporary folder: --name <word> starts its name)
    simdeck web tabs                     a desktop browser's tabs; web tab <n|text> moves the session to one,
                                         web tab close closes its tab and goes back to the one that opened it
    simdeck web profiles                 the kept profiles; web profiles rm <name> removes one
    simdeck web stop                     end this session

  SIMDECK_BROWSER and SIMDECK_WINDOW are --browser and --window for a start that names neither
  a device nor an app: a scenario written for the simulator, run in a desktop browser.

  A dialog a command raises in a desktop browser (alert, confirm, prompt) is accepted and named
  in the command's output; --dialog dismiss refuses it, --dialog <text> answers a prompt.

  --as <name> drives a second device in the same scenario (its own simulator and tab):
  simdeck web start <url> --as guest, then every guest call with --as guest.

  A target is #<data-testid>, text=<words>, or a CSS selector — visible elements only:
  shown and not covered for good. A session is one tab, kept between calls; each agent
  (SIMDECK_OWNER, else the Claude Code session) gets a simulator, or a browser, of its own.
  """

func runWeb(_ arguments: Arguments) throws {
  // A second device in one scenario is a second owner: `--as guest` drives its own
  // simulator and tab beside the caller's.
  if let name = arguments.options["--as"] {
    let environment = ProcessInfo.processInfo.environment
    let base = environment["SIMDECK_OWNER"] ?? environment["CLAUDE_CODE_SESSION_ID"] ?? "local"
    setenv("SIMDECK_OWNER", "\(base)-\(name)", 1)
  }
  let words = Array(arguments.positional.dropFirst())
  guard let command = words.first else {
    emit(webUsage)
    return
  }
  let rest = Array(words.dropFirst())
  let json = arguments.flags.contains("--json")
  let nth = Int(try arguments.number("--nth", default: 0))
  let timeout = try arguments.number("--timeout", default: 10)

  // One page a command: its dialogs are answered as --dialog says and named once it ends.
  var opened: WebSession?
  func page() throws -> WebSession {
    if let opened { return opened }
    let session = try WebSession.current()
    try session.answerDialogs(arguments.options["--dialog"])
    opened = session
    return session
  }
  defer { opened?.dialogs.forEach { emitError("\($0)\n") } }

  func target(_ count: Int = 1, _ usage: String) throws -> String {
    guard rest.count == count, let first = rest.first else { throw SimdeckError("web \(usage)") }
    return first
  }

  switch command {
  case "help":
    emit(webUsage)
  case "hold":
    guard rest.count == 3, let idle = Double(rest[2]) else { throw SimdeckError("web hold <udid> <state file> <idle s>") }
    WebSession.hold(udid: rest[0], stateFile: rest[1], idle: idle)
  case "watch":
    guard rest.count == 2, let idle = Double(rest[1]) else { throw SimdeckError("web watch <state file> <idle s>") }
    WebSession.watch(stateFile: rest[0], idle: idle)
  case "start":
    guard rest.count <= 1 else { throw SimdeckError("web start [url] [--fresh]") }
    let url = rest.first
    let tenant = try arguments.options["--while"].map { raw in
      guard let pid = Int32(raw), pid > 0 else { throw SimdeckError("--while takes a process id") }
      return pid
    }
    // A scenario written for the simulator runs in a desktop browser by its environment; a
    // call that names a device or an app stays the simulator's.
    let environment = ProcessInfo.processInfo.environment
    let simulator = ["--device", "--app"].first { arguments.options[$0] != nil }
    if let browser = arguments.options["--browser"] ?? (simulator == nil ? environment["SIMDECK_BROWSER"] : nil) {
      if let simulator { throw SimdeckError("\(simulator) is the simulator's — not with --browser") }
      let asked = arguments.options["--window"] ?? environment["SIMDECK_WINDOW"]
      let options = WebSession.BrowserOptions(
        window: try asked.map { try Chromium.Window($0) }, shown: arguments.flags.contains("--show"),
        dark: arguments.flags.contains("--dark"), profile: arguments.options["--profile"])
      let started = try WebSession.start(
        url: url, browser: browser, options: options, fresh: arguments.flags.contains("--fresh"), tenant: tenant)
      let window = started.window
      if json {
        return try printJSON(
          Started(browser: started.browser, udid: nil, reused: started.reused, width: window.width, height: window.height))
      }
      var said = ["a \(started.browser) session"]
      if started.reused { said.append("the one running") }
      said.append("\(window.width)×\(window.height)\(window.scale == 1 ? "" : " @\(window.scale)")")
      if options.dark { said.append("dark") }
      if let profile = options.profile { said.append("the profile \(profile)") }
      if let url { said.append("at \(url)") }
      emit(said.joined(separator: ", "))
      return
    }
    if let other = ["--window", "--profile"].first(where: { arguments.options[$0] != nil })
      ?? ["--show", "--dark"].first(where: { arguments.flags.contains($0) })
    {
      throw SimdeckError("\(other) needs --browser")
    }
    let started = try WebSession.start(
      url: url, device: arguments.options["--device"], fresh: arguments.flags.contains("--fresh"),
      app: arguments.options["--app"], tenant: tenant)
    if json {
      return try printJSON(Started(browser: nil, udid: started.udid, reused: started.reused, width: nil, height: nil))
    }
    if let app = arguments.options["--app"] {
      emit("a web view session in \(app) on \(started.udid)\(url.map { ", at \($0)" } ?? "")")
      return
    }
    emit(
      "a Safari session on \(started.udid), in \(started.reused ? "the tab on screen" : "a new tab")\(url.map { ", at \($0)" } ?? "")")
  case "stop":
    WebSession.stop()
    emit("stopped")
  case "open":
    emit("opened \(try page().open(try target(1, "open <url|/path>")))")
  case "tree":
    guard rest.isEmpty else { throw SimdeckError("web tree") }
    let nodes = try page().tree()
    if json { return try printJSON(nodes) }
    for node in nodes { emit(describe(node)) }
  case "url":
    emit(try page().url())
  case "tap":
    let what = try target(1, "tap <target>")
    if arguments.flags.contains("--touch") {
      // The page is this process's; the hit test and the touch are the daemon's, on its one
      // HID connection per simulator (docs/architecture.md, «Input: why dtuhidd»).
      let session = try page()
      let probe = try session.probe(what, nth: nth)
      defer { session.removeProbe(probe) }
      let device = ["--device", probe.udid]
      let found = try Daemon.answer(
        ["page-point", probe.label, String(probe.x), String(probe.y), String(probe.width)] + device)
      session.removeProbe(probe)
      let hold = String(try arguments.number("--hold", default: 0.05))
      _ = try Daemon.answer(["tap"] + found.split(separator: " ").map(String.init) + ["--hold", hold] + device)
      emit("touched \(what) at \(found.split(separator: " ").compactMap { Double($0) }.map { String(Int($0)) }.joined(separator: ","))")
    } else {
      try page().tap(what, nth: nth)
      emit("tapped \(what)")
    }
  case "tabs":
    guard rest.isEmpty else { throw SimdeckError("web tabs") }
    let (all, current) = try page().tabs()
    if json { return try printJSON(all) }
    for (index, tab) in all.enumerated() {
      emit("\(index + 1) \(tab.id == current ? "*" : " ") \(tab.url)\(tab.title.isEmpty ? "" : "  \(tab.title.debugDescription)")")
    }
  case "tab":
    let pick = try target(1, "tab <n|text> | tab close")
    if pick == "close" {
      let back = try page().closeTab()
      emit("closed, now on \(back.url)")
    } else {
      emit("now on \(try page().switchTab(pick).url)")
    }
  case "profiles":
    if rest.first == "rm" {
      guard rest.count == 2 else { throw SimdeckError("web profiles rm <name>") }
      try WebSession.removeProfile(rest[1])
      emit("removed \(rest[1])")
    } else {
      guard rest.isEmpty else { throw SimdeckError("web profiles | web profiles rm <name>") }
      Chromium.keptProfiles().forEach { emit($0) }
    }
  case "hover":
    let what = try target(1, "hover <target>")
    let point = try page().hover(what, nth: nth)
    emit("the mouse is over \(what) at \(Int(point.x)),\(Int(point.y))")
  case "click":
    let what = try target(1, "click <target> [--holding shift] [--double]")
    let point = try page().click(
      what, nth: nth, holding: arguments.options["--holding"], double: arguments.flags.contains("--double"))
    emit("clicked \(what) at \(Int(point.x)),\(Int(point.y))")
  case "drag":
    guard rest.count == 2 else { throw SimdeckError("web drag <from> <to>") }
    let points = try page().drag(rest[0], to: rest[1], nth: nth)
    emit(
      "dragged \(rest[0]) from \(Int(points.from.x)),\(Int(points.from.y)) to \(rest[1]) at \(Int(points.to.x)),\(Int(points.to.y))")
  case "type":
    if rest.count == 1 {
      try page().type(rest[0])
      emit("typed \(rest[0].debugDescription)")
      return
    }
    guard rest.count == 2 else { throw SimdeckError("web type [<target>] <text>") }
    let value = try page().type(rest[0], rest[1])
    guard value.contains(rest[1]) else {
      throw SimdeckError("typed \(rest[1].debugDescription), \(rest[0]) holds \(value.debugDescription)")
    }
    if json { return try printJSON(value) }
    emit("typed \(rest[1].debugDescription) into \(rest[0])")
  case "key":
    let name = try target(1, "key <key> — enter, escape, tab; in a desktop browser also shift+down, cmd+a, …")
    try page().key(name)
    emit("pressed \(name)")
  case "text":
    emit(try page().text(try target(1, "text <target>"), nth: nth))
  case "texts":
    let values = try page().texts(try target(1, "texts <target>"))
    if json { return try printJSON(values) }
    values.forEach { emit($0) }
  case "count":
    emit(try page().count(try target(1, "count <target>")))
  case "wait":
    let what = try target(1, "wait <target>")
    try page().wait(what, seconds: timeout)
    emit("found \(what)")
  case "gone":
    let what = try target(1, "gone <target>")
    try page().gone(what, seconds: timeout)
    emit("gone \(what)")
  case "eval":
    let value = try page().evaluate(try target(1, "eval <js>"))
    if json {
      // A script reads any value back: strings quoted, undefined as null.
      let data = try JSONSerialization.data(
        withJSONObject: [value ?? NSNull()], options: [.fragmentsAllowed, .sortedKeys])
      emit(String(String(decoding: data, as: UTF8.self).dropFirst().dropLast()))
    } else if let text = value as? String {
      emit(text)
    } else if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
      emit(number.boolValue)
    } else if let value, JSONSerialization.isValidJSONObject(value) {
      let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
      emit(String(decoding: data, as: UTF8.self))
    } else {
      emit(value.map { "\($0)" } ?? "undefined")
    }
  case "cookie":
    guard rest.count == 2 else { throw SimdeckError("web cookie <name> <value>") }
    try page().setCookie(
      name: rest[0], value: rest[1], httpOnly: arguments.flags.contains("--http-only"),
      secure: arguments.flags.contains("--secure"))
    emit("cookie \(rest[0]) set")
  case "shot":
    let max = arguments.options["--max"].flatMap(Int.init)
    guard rest.count <= 1 else { throw SimdeckError("web shot [file.png]") }
    let shot = try page().shot(to: rest.first, name: arguments.options["--name"], maxPixels: max)
    if json { return try printJSON(shot) }
    emit(shot.path)
  default:
    throw SimdeckError("no web command \(command) — simdeck web help")
  }
}

/// `web start --json`: a desktop browser by its name and viewport, a simulator by its UDID.
struct Started: Encodable {
  let browser: String?
  let udid: String?
  let reused: Bool
  let width: Int?
  let height: Int?
}

func describe(_ node: WebSession.Node) -> String {
  var parts = [node.role]
  if let target = node.target { parts.append(target + (node.nth > 0 ? " --nth \(node.nth)" : "")) }
  if !node.text.isEmpty { parts.append(node.text.debugDescription) }
  if let value = node.value { parts.append("= \(value.debugDescription)") }
  if !node.states.isEmpty { parts.append("[\(node.states.joined(separator: ", "))]") }
  return String(repeating: "  ", count: node.depth) + parts.joined(separator: " ")
}
