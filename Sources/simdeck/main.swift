import CoreGraphics
import Foundation
import SimdeckCore

let usage = """
  simdeck — drive the iOS simulator from the command line

    simdeck devices                      the simulators, booted first
    simdeck screen                       the screen: size in points, scale
    simdeck tree                         the frontmost app's accessibility tree
    simdeck at <x> <y>                   the element under a point
    simdeck tap <x> <y> | <target>       a target is #identifier, a label, or what a field holds
    simdeck swipe <x1> <y1> <x2> <y2>    a finger from one point to another
    simdeck scroll <on|back>             half a screen further, or back (up and down: the finger's way)
    simdeck back                         a #back or #close button, else the edge swipe
    simdeck button <home|lock|siri|volume-up|volume-down>   a hardware button (--hold for a long press)
    simdeck keyboard [show|hide|toggle]  the on-screen keyboard (key presses hide it); bare: is it up
    simdeck type <text>                  type into the focused field, any language; --into <target> taps it first
                                         (--keys: US key presses instead)
    simdeck key <key>…                   enter, tab, cmd+a, shift+tab, …
    simdeck wait <target>                until the target is on screen
    simdeck rotate <portrait|left|right|upside-down>   turn the device (left/right as Simulator's ⌘←/⌘→)
    simdeck orientation                  how the screen stands now
    simdeck appearance <light|dark>      the system appearance
    simdeck safari-extension <bundle-id> a Safari Web Extension on, allowed on all websites
    simdeck shot [file.png]              the screen; --crop <target|x,y,w,h>, --max <px>; without a file, the
                                         temporary folder (--name <word> starts its name)
    simdeck apps                         the user apps installed (--all for every app)
    simdeck install <path.app>           install a build
    simdeck launch <bundle-id>           launch, and wait until it is on screen
    simdeck terminate <bundle-id>        quit it
    simdeck uninstall <bundle-id>        remove it
    simdeck open <url>                   open a link; iOS's «Open in …?» is answered

    simdeck permission <grant|revoke|reset> <service> <bundle-id>   camera, location, photos, … (not notifications)
    simdeck alert [accept|dismiss]       the system prompt on screen: its text and buttons, or answered
    simdeck push <bundle-id> <file.json> | --title <t> [--body <b>]   a push notification
    simdeck location <lat,lon> | route <lat,lon>… [--speed m/s] | run <scenario> | list | clear
    simdeck logs <bundle-id>             the app's log (--last 5m, --errors, --all with Apple's, --follow)
    simdeck container <bundle-id> [app|data|groups]   its folder on the Mac
    simdeck media <file>…                photos, videos, contacts into the library
    simdeck clipboard get | set <text>   the simulator's pasteboard, unless the Mac's is synced into it
    simdeck status-bar clean | clear     9:41, full bars and battery (--time), or the real one
    simdeck biometrics <enroll|unenroll|match|fail>   Face ID / Touch ID
    simdeck boot | shutdown | erase      of --device; erase only a simulator that is shut down
    simdeck clone <new name>             of --device, shut down

    simdeck web …                        a page through its DOM, in Safari or a desktop browser — simdeck web help

  The quick commands (tree, tap, swipe, key, …) run in a background process (simdeck
  serve) that keeps the connections warm; it starts on first use and ends after 10 min
  idle. simdeck daemon status|stop; SIMDECK_NO_DAEMON=1 runs every command in place.

  options
    --device <udid|name>   which simulator: its UDID, name or a part of it (default: the only booted one)
    --json                 machine-readable output
    --nth <n>              the n-th match of a target (from 0)
    --hold <seconds>       how long a tap holds (a long press)
    --duration <seconds>   how long a swipe takes (0.3)
    --edge <side>          a swipe from that edge: top, left, bottom, right (home, back, …)
    --timeout <seconds>    how long wait waits (5)
  """

func printJSON(_ value: some Encodable) throws {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
  emit(String(decoding: try encoder.encode(value), as: UTF8.self))
}

func describe(_ element: Element) -> String {
  let id = element.identifier.map { " #\($0)" } ?? ""
  let shown = [element.label, element.value].compactMap { $0 }.joined(separator: " = ")
  let center = element.frame.center
  return "\(element.role)\(id) \(shown.debugDescription) (\(Int(center.x)), \(Int(center.y))) \(Int(element.frame.width))×\(Int(element.frame.height))"
}

func printTree(_ element: Element, depth: Int = 0) {
  emit(String(repeating: "  ", count: depth) + describe(element))
  for child in element.children { printTree(child, depth: depth + 1) }
}

// Only what is on screen: a scrolled list reports its whole content.
func find(_ target: String, nth: Int, in root: Element, screen: CGSize) -> Element? {
  let visible = root.flattened().dropFirst().filter { element in
    let center = element.frame.center
    return element.frame.width > 0 && center.x >= 0 && center.y >= 0 && center.x <= screen.width
      && center.y <= screen.height
  }
  if target.hasPrefix("#") {
    let id = String(target.dropFirst())
    let hits = visible.filter { $0.identifier == id }
    return hits.indices.contains(nth) ? hits[nth] : nil
  }
  let exact = visible.filter { $0.text == target }
  let hits = exact.isEmpty ? visible.filter { $0.text.localizedCaseInsensitiveContains(target) } : exact
  return hits.indices.contains(nth) ? hits[nth] : nil
}

func point(_ arguments: ArraySlice<String>) -> CGPoint? {
  guard arguments.count == 2, let x = Double(arguments.first!), let y = Double(arguments.last!) else {
    return nil
  }
  return CGPoint(x: x, y: y)
}

func run(_ arguments: Arguments) throws {
  guard let command = arguments.positional.first else {
    emit(usage)
    return
  }
  let rest = arguments.positional.dropFirst()
  let json = arguments.flags.contains("--json")
  if command == "help" || arguments.flags.contains("--help") {
    emit(usage)
    return
  }
  if command == "web" { return try runWeb(arguments) }
  if command == "devices" {
    let all = try Simulator.all().sorted { ($0.isBooted ? 0 : 1, $0.name) < ($1.isBooted ? 0 : 1, $1.name) }
    struct Row: Encodable { let udid, name, state, runtime: String }
    let rows = all.map { Row(udid: $0.udid, name: $0.name, state: $0.state, runtime: $0.runtime) }
    if json { return try printJSON(rows) }
    for row in rows { emit("\(row.udid)  \(row.state.padding(toLength: 9, withPad: " ", startingAt: 0))  \(row.name) · \(row.runtime)") }
    return
  }
  let simulator = try Simulator.find(arguments.options["--device"])
  if try runSystem(command, Array(rest), arguments, on: simulator) { return }
  switch command {
  case "screen":
    struct Screen: Encodable { let width, height, scale: Double; let orientation: String }
    let upright = try simulator.uprightScreen()
    let screen = Screen(
      width: upright.width, height: upright.height, scale: simulator.scale,
      orientation: try simulator.orientation().rawValue)
    if json { return try printJSON(screen) }
    emit("\(simulator.name): \(Int(screen.width))×\(Int(screen.height)) pt @\(Int(screen.scale))x, \(screen.orientation)")
  case "tree":
    let root = try Accessibility.frontmost(simulator).notingThePage()
    if json { return try printJSON(root) }
    printTree(root)
    if let note = root.note { emit("(\(note))") }
  case "at":
    guard let at = point(rest) else { throw SimdeckError("at <x> <y>") }
    let element = try Accessibility.element(at: at, in: simulator)
    if json { return try printJSON(element) }
    emit(describe(element))
  case "page-point":
    // `web tap --touch` asks where its page point is on screen (Web.swift).
    guard rest.count == 4, let x = Double(rest[rest.startIndex + 1]), let y = Double(rest[rest.startIndex + 2]),
      let width = Double(rest[rest.startIndex + 3])
    else { throw SimdeckError("page-point <probe> <x> <y> <width>") }
    let probe = WebSession.Probe(udid: simulator.udid, label: rest[rest.startIndex], x: x, y: y, width: width)
    let point = try WebSession.screenPoint(of: probe, on: simulator)
    emit("\(point.x) \(point.y)")
  case "tap":
    let hold = try arguments.number("--hold", default: 0.05)
    if let at = point(rest) {
      try Input.for(simulator).tap(at, hold: hold)
      emit("tapped \(Int(at.x)),\(Int(at.y))")
      return
    }
    guard rest.count == 1, let target = rest.first else { throw SimdeckError("tap <x> <y> | tap <target>") }
    let nth = Int(try arguments.number("--nth", default: 0))
    let root = try Accessibility.frontmost(simulator)
    guard let element = find(target, nth: nth, in: root, screen: try simulator.uprightScreen()) else {
      throw SimdeckError("no element \(target.debugDescription) on screen")
    }
    try Input.for(simulator).tap(element.frame.center, hold: hold)
    emit("tapped \(describe(element))")
  case "swipe":
    let numbers = rest.compactMap(Double.init)
    guard numbers.count == 4, rest.count == 4 else { throw SimdeckError("swipe <x1> <y1> <x2> <y2>") }
    var edge = Edge.none
    if let name = arguments.options["--edge"] {
      guard let named = Edge(name: name) else { throw SimdeckError("--edge top|left|bottom|right") }
      edge = named
    }
    try Input.for(simulator).swipe(
      from: CGPoint(x: numbers[0], y: numbers[1]), to: CGPoint(x: numbers[2], y: numbers[3]),
      duration: try arguments.number("--duration", default: 0.3), edge: edge)
    emit("swiped")
  case "type":
    guard !rest.isEmpty else { throw SimdeckError("type <text>") }
    let text = rest.joined(separator: " ")
    if let target = arguments.options["--into"] {
      let root = try Accessibility.frontmost(simulator)
      guard let field = find(target, nth: 0, in: root, screen: try simulator.uprightScreen()) else {
        throw SimdeckError("no element \(target.debugDescription) on screen")
      }
      try Input.for(simulator).tap(field.frame.center)
      Thread.sleep(forTimeInterval: 0.3)
    }
    if arguments.flags.contains("--keys") {
      try Input.for(simulator).press(try Keyboard.strokes(for: text))
    } else {
      try AutomationSession.type(text, on: simulator)
    }
    emit("typed \(text.debugDescription)")
  case "key":
    guard !rest.isEmpty else { throw SimdeckError("key <key>…") }
    try Input.for(simulator).press(try rest.map(Keyboard.stroke(named:)))
    emit("pressed \(rest.joined(separator: " "))")
  case "wait":
    guard rest.count == 1, let target = rest.first else { throw SimdeckError("wait <target>") }
    let timeout = try arguments.number("--timeout", default: 5)
    let deadline = Date().addingTimeInterval(timeout)
    while true {
      let root = try Accessibility.frontmost(simulator, timeout: 0)
      if let element = find(target, nth: 0, in: root, screen: try simulator.uprightScreen()) {
        if json { return try printJSON(element) }
        emit("found \(describe(element))")
        return
      }
      if Date() > deadline { throw SimdeckError("no element \(target.debugDescription) after \(timeout) s") }
      Thread.sleep(forTimeInterval: 0.25)
    }
  case "shot":
    guard rest.count <= 1 else { throw SimdeckError("shot [file.png]") }
    var crop: CGRect?
    if let target = arguments.options["--crop"] {
      let numbers = target.split(separator: ",").compactMap { Double($0) }
      if numbers.count == 4 {
        crop = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
      } else {
        let root = try Accessibility.frontmost(simulator)
        guard let element = find(target, nth: 0, in: root, screen: try simulator.uprightScreen()) else {
          throw SimdeckError("no element \(target.debugDescription) on screen")
        }
        let f = element.frame
        crop = CGRect(x: f.x, y: f.y, width: f.width, height: f.height)
      }
    }
    let shot = try Screenshot.take(
      simulator, to: rest.first, name: arguments.options["--name"], crop: crop, maxPixels: arguments.options["--max"].flatMap(Int.init))
    if json { return try printJSON(shot) }
    emit("\(shot.path) — \(shot.width)×\(shot.height) px, \(String(format: "%.3f", shot.pointsPerPixel)) pt per px")
  case "scroll":
    // `up` and `down` are the finger's way; `on` and `back` the reader's.
    guard rest.count == 1, let word = rest.first, ["on", "back", "up", "down"].contains(word) else {
      throw SimdeckError("scroll on|back")
    }
    let direction = ["on": "up", "back": "down"][word] ?? word
    let screen = try simulator.uprightScreen()
    let x = screen.width / 2
    let (from, to) = direction == "up" ? (screen.height * 0.7, screen.height * 0.2) : (screen.height * 0.2, screen.height * 0.7)
    try Input.for(simulator).swipe(from: CGPoint(x: x, y: from), to: CGPoint(x: x, y: to))
    emit("scrolled \(word)")
  case "back":
    // A modal's #close or a screen's #back where the app gives one; iOS's own edge swipe
    // pops a pushed screen whose native back button carries no id.
    let screen = try simulator.uprightScreen()
    let root = try Accessibility.frontmost(simulator)
    if let button = find("#back", nth: 0, in: root, screen: screen) ?? find("#close", nth: 0, in: root, screen: screen) {
      try Input.for(simulator).tap(button.frame.center)
      emit("tapped \(describe(button))")
    } else {
      try Input.for(simulator).swipe(
        from: CGPoint(x: 2, y: screen.height / 2), to: CGPoint(x: 300, y: screen.height / 2),
        duration: 0.3, edge: .left)
      emit("edge swipe")
    }
  case "appearance":
    guard rest.count == 1, let mode = rest.first.flatMap(Simulator.Appearance.init(rawValue:)) else {
      throw SimdeckError("appearance light|dark")
    }
    try simulator.setAppearance(mode)
    emit(mode.rawValue)
  case "safari-extension":
    guard rest.count == 1, let bundleId = rest.first else { throw SimdeckError("safari-extension <bundle-id>") }
    emit("\(try simulator.enableSafariExtension(bundleId)): on, all websites allowed")
  case "keyboard":
    let visible = try Accessibility.keyboardVisible(simulator)
    let wanted: Bool
    switch rest.first {
    case nil:
      emit(visible ? "up" : "down")
      return
    case "show": wanted = true
    case "hide": wanted = false
    case "toggle": wanted = !visible
    default: throw SimdeckError("keyboard [show|hide|toggle]")
    }
    if wanted != visible {
      try Input.for(simulator).press(.eject)
      let deadline = Date().addingTimeInterval(2)
      while try Accessibility.keyboardVisible(simulator) != wanted, Date() < deadline {
        Thread.sleep(forTimeInterval: 0.2)
      }
    }
    let now = try Accessibility.keyboardVisible(simulator)
    if now != wanted {
      throw SimdeckError("the on-screen keyboard stays \(now ? "up" : "down") — is a text field focused?")
    }
    emit(now ? "up" : "down")
  case "button":
    guard rest.count == 1, let button = rest.first.flatMap(Button.init(rawValue:)) else {
      throw SimdeckError("button \(Button.allCases.map(\.rawValue).joined(separator: "|"))")
    }
    try Input.for(simulator).press(button, hold: try arguments.number("--hold", default: 0.1))
    emit("pressed \(button.rawValue)")
  case "orientation":
    emit(try simulator.orientation().rawValue)
  case "rotate":
    guard rest.count == 1, let to = rest.first.flatMap(Orientation.init(rawValue:)) else {
      throw SimdeckError("rotate \(Orientation.allCases.map(\.rawValue).joined(separator: "|"))")
    }
    try simulator.rotate(to: to)
    let deadline = Date().addingTimeInterval(3)
    while try simulator.orientation() != to, Date() < deadline { Thread.sleep(forTimeInterval: 0.1) }
    emit("rotated to \(try simulator.orientation().rawValue)")
  case "apps":
    let apps = try Apps.installed(on: simulator, all: arguments.flags.contains("--all"))
    if json { return try printJSON(apps) }
    for app in apps { emit("\(app.bundleId)  \(app.name)") }
  case "install":
    guard rest.count == 1, let path = rest.first else { throw SimdeckError("install <path.app>") }
    emit("installed \(try Apps.install(path, on: simulator))")
  case "launch":
    guard rest.count == 1, let bundleId = rest.first else { throw SimdeckError("launch <bundle-id>") }
    let root = try Apps.launch(bundleId, on: simulator, timeout: try arguments.number("--timeout", default: 15))
    emit("launched \(bundleId) — \(root.label ?? "on screen")")
  case "terminate":
    guard rest.count == 1, let bundleId = rest.first else { throw SimdeckError("terminate <bundle-id>") }
    try Apps.terminate(bundleId, on: simulator)
    emit("terminated \(bundleId)")
  case "uninstall":
    guard rest.count == 1, let bundleId = rest.first else { throw SimdeckError("uninstall <bundle-id>") }
    try Apps.uninstall(bundleId, on: simulator)
    emit("uninstalled \(bundleId)")
  case "open":
    guard rest.count == 1, let url = rest.first else { throw SimdeckError("open <url>") }
    let answered = try Apps.open(url, on: simulator) { point in
      _ = try Daemon.answer(["tap", String(Double(point.x)), String(Double(point.y)), "--device", simulator.udid])
    }
    emit("opened \(url)\(answered ? " — «Open» pressed" : "")")
  default:
    throw SimdeckError("no command \(command) — simdeck help")
  }
}

func execute(_ arguments: [String]) -> Int32 {
  do {
    try run(try Arguments(arguments))
    return 0
  } catch {
    emitError("simdeck: \(error)\n")
    return 1
  }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "serve":
  do { try Daemon.serve(execute) } catch {
    FileHandle.standardError.write(Data("simdeck: \(error)\n".utf8))
    exit(1)
  }
case "--version", "version":
  print(simdeckVersion)
case "daemon":
  switch arguments.dropFirst().first {
  case "stop": print(Daemon.stop() ? "stopped" : "not running")
  case "status", nil:
    if let info = Daemon.readInfo(), Daemon.alive(info.pid) {
      print("running, pid \(info.pid)\(info.binary == Daemon.binaryStamp ? "" : " (an older build)")")
    } else {
      print("not running")
    }
  default: print("daemon status|stop")
  }
default:
  if let code = Daemon.forward(arguments) { exit(code) }
  // A quick command the daemon could not take is run here, with a connection of its own.
  Input.permitted = DaemonCommands.runs(arguments)
  exit(execute(arguments))
}
