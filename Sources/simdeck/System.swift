import Foundation
import SimdeckCore

/// The commands about the simulator around the app; false when `command` is none of them.
func runSystem(_ command: String, _ rest: [String], _ arguments: Arguments, on simulator: Simulator) throws -> Bool {
  // Ending, erasing or copying a simulator is never a guess: it is named.
  func named() throws {
    guard arguments.options["--device"] != nil else { throw SimdeckError("\(command) needs --device <udid|name>") }
  }
  func none(_ usage: String) throws {
    guard rest.isEmpty else { throw SimdeckError(usage) }
  }
  switch command {
  case "permission":
    guard rest.count == 3, let action = Simulator.PermissionAction(rawValue: rest[0]) else {
      throw SimdeckError("permission grant|revoke|reset <service> <bundle-id>")
    }
    try simulator.permission(action, rest[1], rest[2])
    emit("\(rest[0]) \(rest[1]) \(rest[2])")
  case "alert":
    guard rest.count <= 1 else { throw SimdeckError("alert [accept|dismiss]") }
    let found = SystemAlert(try Accessibility.frontmost(simulator))
    if rest.isEmpty, arguments.flags.contains("--json") {
      struct Prompt: Encodable { let texts: [String]; let buttons: [Element] }
      try printJSON(found.map { Prompt(texts: $0.texts, buttons: $0.buttons) })
      return true
    }
    guard let alert = found else {
      throw SimdeckError("no system alert on screen")
    }
    switch rest.first {
    case nil:
      emit(alert.texts.joined(separator: "\n"))
      for button in alert.buttons { emit(describe(button)) }
    case "accept", "dismiss":
      guard let button = alert.button(accept: rest[0] == "accept") else {
        throw SimdeckError("the alert has no button to \(rest[0]): \(alert.buttons.compactMap(\.label).joined(separator: ", "))")
      }
      try Input.for(simulator).tap(button.frame.center)
      emit("tapped \(describe(button))")
    default: throw SimdeckError("alert [accept|dismiss]")
    }
  case "push":
    let usage = "push <bundle-id> <file.json> | push <bundle-id> --title <t> [--body <b>]"
    guard let bundleId = rest.first else { throw SimdeckError(usage) }
    let payload: Data
    if rest.count == 2 {
      guard let data = FileManager.default.contents(atPath: rest[1]) else { throw SimdeckError("cannot read \(rest[1])") }
      payload = data
    } else if rest.count == 1, let title = arguments.options["--title"] {
      payload = try Simulator.pushPayload(title: title, body: arguments.options["--body"])
    } else {
      throw SimdeckError(usage)
    }
    try simulator.push(payload, to: bundleId)
    emit("pushed to \(bundleId)")
  case "location":
    switch rest.first {
    case "list" where rest.count == 1:
      emit(try simulator.locationScenarios(), terminator: "")
    case "clear" where rest.count == 1:
      try simulator.clearLocation()
      emit("cleared")
    case "run" where rest.count == 2:
      try simulator.runLocation(rest[1])
      emit("running \(rest[1])")
    case "route":
      let speed = arguments.options["--speed"] == nil ? nil : try arguments.number("--speed", default: 20)
      try simulator.route(try rest.dropFirst().map(Simulator.Coordinate.init), speed: speed)
      emit("on the way, \(rest.count - 1) points")
    case let text? where rest.count == 1:
      let at = try Simulator.Coordinate(text)
      try simulator.setLocation(at)
      emit("at \(at.text)")
    default: throw SimdeckError("location <lat,lon> | route <lat,lon>… | run <scenario> | list | clear")
    }
  case "logs":
    guard rest.count == 1, let bundleId = rest.first else { throw SimdeckError("logs <bundle-id>") }
    let filter = Simulator.LogFilter(
      errors: arguments.flags.contains("--errors"), all: arguments.flags.contains("--all"))
    if arguments.flags.contains("--follow") {
      try simulator.followLogs(bundleId, filter: filter)
    } else {
      for line in try simulator.logs(bundleId, filter: filter, last: arguments.options["--last"] ?? "5m") { emit(line) }
    }
  case "container":
    guard (1...2).contains(rest.count) else { throw SimdeckError("container <bundle-id> [app|data|groups|<group>]") }
    emit(try simulator.container(rest[0], rest.count == 2 ? rest[1] : "data"))
  case "media":
    guard !rest.isEmpty else { throw SimdeckError("media <file>…") }
    try simulator.addMedia(rest)
    emit("added \(rest.count)")
  case "clipboard":
    switch (rest.first, rest.count) {
    case ("get", 1): emit(try simulator.pasteboard())
    case ("set", 2...):
      try simulator.setPasteboard(rest.dropFirst().joined(separator: " "))
      emit("set")
    default: throw SimdeckError("clipboard get | set <text>")
    }
  case "status-bar":
    switch rest {
    case ["clean"]:
      try simulator.cleanStatusBar(time: arguments.options["--time"] ?? "9:41")
      emit("clean")
    case ["clear"]:
      try simulator.clearStatusBar()
      emit("cleared")
    default: throw SimdeckError("status-bar clean|clear")
    }
  case "biometrics":
    guard rest.count == 1, let action = Simulator.Biometrics(rawValue: rest[0]) else {
      throw SimdeckError("biometrics \(Simulator.Biometrics.allCases.map(\.rawValue).joined(separator: "|"))")
    }
    try simulator.biometrics(action)
    emit(action.rawValue)
  case "boot":
    try none("boot --device <udid|name>")
    try named()
    try simulator.boot()
    emit("booted \(simulator.name)")
  case "shutdown":
    try none("shutdown --device <udid|name>")
    try named()
    try simulator.shutdown()
    emit("shut down \(simulator.name)")
  case "erase":
    try none("erase --device <udid|name>")
    try named()
    try simulator.erase()
    emit("erased \(simulator.name)")
  case "clone":
    guard rest.count == 1 else { throw SimdeckError("clone <new name> --device <udid|name>") }
    try named()
    emit(try simulator.clone(as: rest[0]))
  default: return false
  }
  return true
}
