import Foundation
import SimdeckCore

let webUsage = """
  simdeck web — Safari (or an app's web view) in the simulator, driven through its DOM (the Web Inspector)

    simdeck web start [url] [--fresh]    take the tab on screen (send it to url); --fresh clears cookies and storage
    simdeck web start --app <bundle-id>  the web view that app shows (isInspectable = true); the rest is the same
    simdeck web tree                     what is on the page: role, target, text, value, state (--json)
    simdeck web open <url|/path>         navigate; a path is on the page's origin
    simdeck web tap <target>             scroll into view and click; --touch: a real touch on it
    simdeck web type <target> <text>     append to a field; the value is read back
    simdeck web key enter|escape|tab     on the focused element
    simdeck web text <target>            its text      simdeck web texts <target>   every match's
    simdeck web count <target>           how many visible elements match
    simdeck web wait <target>            until one is visible (--timeout, 10 s)
    simdeck web gone <target>            until none is visible
    simdeck web eval <js>                an expression's value; a promise is awaited
    simdeck web url                      the page's address
    simdeck web cookie <name> <value>    set for the page's host, then reload (--http-only, --secure)
    simdeck web shot <file.png>          the page as WebKit renders it (--max <px> to scale down)
    simdeck web stop                     end this session

  --as <name> drives a second device in the same scenario (its own simulator and tab):
  simdeck web start <url> --as guest, then every guest call with --as guest.

  A target is #<data-testid>, text=<words>, or a CSS selector — visible elements only:
  shown and not covered for good. A session is one tab, kept between calls; each agent
  (SIMDECK_OWNER, else the Claude Code session) gets a simulator of its own.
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
  case "start":
    guard rest.count <= 1 else { throw SimdeckError("web start [url] [--fresh]") }
    let url = rest.first
    let started = try WebSession.start(
      url: url, device: arguments.options["--device"], fresh: arguments.flags.contains("--fresh"),
      app: arguments.options["--app"])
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
    emit("opened \(try WebSession.current().open(try target(1, "open <url|/path>")))")
  case "tree":
    guard rest.isEmpty else { throw SimdeckError("web tree") }
    let nodes = try WebSession.current().tree()
    if json { return try printJSON(nodes) }
    for node in nodes { emit(describe(node)) }
  case "url":
    emit(try WebSession.current().url())
  case "tap":
    let what = try target(1, "tap <target>")
    if arguments.flags.contains("--touch") {
      let point = try WebSession.current().touch(
        what, nth: nth, hold: try arguments.number("--hold", default: 0.05))
      emit("touched \(what) at \(Int(point.x)),\(Int(point.y))")
    } else {
      try WebSession.current().tap(what, nth: nth)
      emit("tapped \(what)")
    }
  case "type":
    guard rest.count == 2 else { throw SimdeckError("web type <target> <text>") }
    let value = try WebSession.current().type(rest[0], rest[1])
    guard value.contains(rest[1]) else {
      throw SimdeckError("typed \(rest[1].debugDescription), \(rest[0]) holds \(value.debugDescription)")
    }
    if json { return try printJSON(value) }
    emit("typed \(rest[1].debugDescription) into \(rest[0])")
  case "key":
    let name = try target(1, "key enter|escape|tab")
    try WebSession.current().key(name)
    emit("pressed \(name)")
  case "text":
    emit(try WebSession.current().text(try target(1, "text <target>"), nth: nth))
  case "texts":
    let values = try WebSession.current().texts(try target(1, "texts <target>"))
    if json { return try printJSON(values) }
    values.forEach { emit($0) }
  case "count":
    emit(try WebSession.current().count(try target(1, "count <target>")))
  case "wait":
    let what = try target(1, "wait <target>")
    try WebSession.current().wait(what, seconds: timeout)
    emit("found \(what)")
  case "gone":
    let what = try target(1, "gone <target>")
    try WebSession.current().gone(what, seconds: timeout)
    emit("gone \(what)")
  case "eval":
    let value = try WebSession.current().evaluate(try target(1, "eval <js>"))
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
    try WebSession.current().setCookie(
      name: rest[0], value: rest[1], httpOnly: arguments.flags.contains("--http-only"),
      secure: arguments.flags.contains("--secure"))
    emit("cookie \(rest[0]) set")
  case "shot":
    let max = arguments.options["--max"].flatMap(Int.init)
    emit(try WebSession.current().shot(to: try target(1, "shot <file.png>"), maxPixels: max))
  default:
    throw SimdeckError("no web command \(command) — simdeck web help")
  }
}

func describe(_ node: WebSession.Node) -> String {
  var parts = [node.role]
  if let target = node.target { parts.append(target + (node.nth > 0 ? " --nth \(node.nth)" : "")) }
  if !node.text.isEmpty { parts.append(node.text.debugDescription) }
  if let value = node.value { parts.append("= \(value.debugDescription)") }
  if !node.states.isEmpty { parts.append("[\(node.states.joined(separator: ", "))]") }
  return String(repeating: "  ", count: node.depth) + parts.joined(separator: " ")
}
