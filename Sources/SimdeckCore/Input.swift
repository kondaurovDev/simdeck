import CoreGraphics
import Foundation
import XPC

/// Touches and keys through `dtuhidd`, the HID service inside the simulator since Xcode 27
/// (CoreSimulator 1155.4): the older Indigo channel there drops keys and buttons and loses
/// touches. Wire format as idb's DTUHID transport sends it (MIT, facebook/idb).
public final class Input {
  static let service = "com.apple.coredevice.feature.remote.hid.digitizer"

  private let connection: xpc_connection_t
  private let simulator: Simulator
  private let screen: CGSize
  private var orientation: Orientation = .portrait
  private var invalid = false
  private let queue = DispatchQueue(label: "simdeck.input")

  private init(_ simulator: Simulator) throws {
    self.simulator = simulator
    screen = simulator.screen
    connection = try Input.connect(simulator)
    try confirmLiveness()
  }

  // A long-lived process (`simdeck serve`) keeps one connection per simulator; a dropped one
  // (dtuhidd restarted, the simulator rebooted) is made again.
  private static var connections: [String: Input] = [:]

  /// Whether this process may open a connection: the daemon, and a command the daemon could
  /// not take. dtuhidd keeps something of every connection, so one opened by a command of
  /// its own is a leak (docs/architecture.md, «Input: why dtuhidd») — it fails instead.
  public static var permitted = false

  public static func `for`(_ simulator: Simulator) throws -> Input {
    if let input = connections[simulator.udid], !input.invalid { return input }
    guard permitted else {
      throw SimdeckError("a simdeck bug: this command sends input from a process of its own, not through the daemon")
    }
    let input = try Input(simulator)
    connections[simulator.udid] = input
    return input
  }

  // The device may have turned since the last gesture.
  private func refreshOrientation() {
    orientation = (try? simulator.orientation()) ?? .portrait
  }

  deinit { xpc_connection_cancel(connection) }

  private static func connect(_ simulator: Simulator) throws -> xpc_connection_t {
    typealias EndpointFromPort = @convention(c) (mach_port_t, UInt64, UInt64) -> Unmanaged<AnyObject>?
    typealias FromEndpoint = @convention(c) (xpc_object_t) -> Unmanaged<AnyObject>?
    typealias Sim2Host = @convention(c) (xpc_connection_t) -> Void
    guard let endpointFromPort = ObjC.symbol("xpc_endpoint_create_mach_port_4sim", as: EndpointFromPort.self),
      let fromEndpoint = ObjC.symbol("xpc_connection_create_from_endpoint", as: FromEndpoint.self),
      let sim2host = ObjC.symbol("xpc_connection_enable_sim2host_4sim", as: Sim2Host.self)
    else { throw SimdeckError("this macOS has no simulator XPC endpoints") }
    let port = try simulator.lookup(service)
    guard let endpoint = endpointFromPort(port, 0, 0)?.takeRetainedValue() as? xpc_object_t,
      let connection = fromEndpoint(endpoint)?.takeRetainedValue() as? xpc_connection_t
    else { throw SimdeckError("no XPC connection to \(service)") }
    // Without it the service sees the peer but never a payload.
    sim2host(connection)
    return connection
  }

  // dtuhidd is launched on demand and may still be starting: a barrier carrying key usage 0
  // ("no event") is answered once it runs, without the guest seeing a key.
  private func confirmLiveness() throws {
    xpc_connection_set_target_queue(connection, queue)
    xpc_connection_set_event_handler(connection) { [weak self] event in
      if xpc_get_type(event) == XPC_TYPE_ERROR { self?.invalid = true }
    }
    xpc_connection_resume(connection)
    for attempt in 1...3 {
      let answered = DispatchSemaphore(value: 0)
      var ok = false
      let barrier = message("IndigoKeyboardButtonEvent", barrier: true) { payload in
        xpc_dictionary_set_uint64(payload, "usageCode", 0)
        xpc_dictionary_set_uint64(payload, "state", 2)
      }
      xpc_connection_send_message_with_reply(connection, barrier, queue) { reply in
        ok = xpc_get_type(reply) != XPC_TYPE_ERROR
        answered.signal()
      }
      if answered.wait(timeout: .now() + 4) == .success, ok {
        Thread.sleep(forTimeInterval: 0.2)
        return
      }
      if attempt < 3 { Thread.sleep(forTimeInterval: 2) }
    }
    throw SimdeckError("the simulator's HID service (dtuhidd) does not answer")
  }

  private func message(_ type: String, barrier: Bool = false, _ fill: (xpc_object_t) -> Void)
    -> xpc_object_t
  {
    let payload = xpc_dictionary_create(nil, nil, 0)
    fill(payload)
    let message = xpc_dictionary_create(nil, nil, 0)
    xpc_dictionary_set_string(message, "messageType", type)
    xpc_dictionary_set_bool(message, "isBarrier", barrier)
    xpc_dictionary_set_string(message, "featureIdentifier", Input.service)
    xpc_dictionary_set_value(message, "payload", payload)
    return message
  }

  private enum Phase: UInt64 { case start = 0, position = 1, end = 2 }

  // Points come as the screen stands; the digitizer takes them in its portrait frame.
  private func touch(_ point: CGPoint, _ phase: Phase, edge: Edge = .none) {
    let point = orientation.portraitPoint(point, portrait: screen)
    let edge = orientation.portraitEdge(edge)
    xpc_connection_send_message(
      connection,
      message("IndigoDigitizerEvent") { payload in
        let one = xpc_dictionary_create(nil, nil, 0)
        xpc_dictionary_set_double(one, "x", point.x / screen.width)
        xpc_dictionary_set_double(one, "y", point.y / screen.height)
        xpc_dictionary_set_value(payload, "pointOne", one)
        xpc_dictionary_set_uint64(payload, "eventType", phase.rawValue)
        xpc_dictionary_set_uint64(payload, "edge", edge.rawValue)
        xpc_dictionary_set_uint64(payload, "target", 0)
      })
  }

  /// A hardware button by its HID usage (`IndigoButtonEvent`).
  private func button(page: UInt64, usage: UInt64, down: Bool) {
    xpc_connection_send_message(
      connection,
      message("IndigoButtonEvent") { payload in
        xpc_dictionary_set_uint64(payload, "usagePage", page)
        xpc_dictionary_set_uint64(payload, "usageCode", usage)
        xpc_dictionary_set_uint64(payload, "state", down ? 1 : 2)
      })
  }

  private func key(_ usage: UInt64, down: Bool) {
    xpc_connection_send_message(
      connection,
      message("IndigoKeyboardButtonEvent") { payload in
        xpc_dictionary_set_uint64(payload, "usageCode", usage)
        xpc_dictionary_set_uint64(payload, "state", down ? 1 : 2)
      })
  }

  // Sent is not delivered: the events get a moment to reach the guest before the
  // connection goes.
  private func drain() {
    let sent = DispatchSemaphore(value: 0)
    xpc_connection_send_barrier(connection) { sent.signal() }
    sent.wait()
    Thread.sleep(forTimeInterval: 0.1)
  }

  // MARK: - Gestures

  public func tap(_ point: CGPoint, hold: TimeInterval = 0.05) {
    refreshOrientation()
    touch(point, .start)
    Thread.sleep(forTimeInterval: hold)
    touch(point, .end)
    drain()
  }

  /// A swipe; `edge` marks it as starting at that edge of the screen as it stands — what
  /// the system gestures (home, back, Notification Centre) recognise, not the coordinates.
  public func swipe(from: CGPoint, to: CGPoint, duration: TimeInterval = 0.3, edge: Edge = .none) {
    refreshOrientation()
    let steps = max(1, Int(hypot(to.x - from.x, to.y - from.y) / 10))
    let delay = duration / Double(steps + 1)
    touch(from, .start, edge: edge)
    for step in 1...steps {
      let t = Double(step) / Double(steps)
      touch(CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t), .position, edge: edge)
      Thread.sleep(forTimeInterval: delay)
    }
    // Held still before lifting, so a scroll stops where the finger does; a system gesture
    // lifts moving — a pause at the bottom edge's end opens the app switcher, not home.
    if edge == .none {
      touch(to, .position, edge: edge)
      Thread.sleep(forTimeInterval: delay)
    }
    touch(to, .end, edge: edge)
    drain()
  }

  public func press(_ button: Button, hold: TimeInterval = 0.1) {
    self.button(page: 0x0C, usage: button.usage, down: true)
    Thread.sleep(forTimeInterval: hold)
    self.button(page: 0x0C, usage: button.usage, down: false)
    drain()
  }

  public func press(_ strokes: [KeyStroke]) {
    for stroke in strokes {
      for modifier in stroke.modifiers { key(modifier, down: true) }
      key(stroke.usage, down: true)
      Thread.sleep(forTimeInterval: 0.015)
      key(stroke.usage, down: false)
      for modifier in stroke.modifiers.reversed() { key(modifier, down: false) }
      Thread.sleep(forTimeInterval: 0.015)
    }
    drain()
  }
}

/// The screen edge a contact starts at, as `dtuhidd` numbers it.
public enum Edge: UInt64, CaseIterable {
  case none = 0, top = 1, left = 2, bottom = 3, right = 4

  public init?(name: String) {
    guard let edge = Edge.allCases.first(where: { "\($0)" == name }), edge != .none else { return nil }
    self = edge
  }
}

/// Hardware buttons by their HID Consumer-page usage. Eject is what toggles the on-screen
/// keyboard on iOS, as on an iPad's Magic Keyboard — and on Xcode 27, Simulator's ⌘K.
public enum Button: String, CaseIterable {
  case home, lock, siri, volumeUp = "volume-up", volumeDown = "volume-down", eject

  var usage: UInt64 {
    switch self {
    case .home: 0x40
    case .lock: 0x30
    case .siri: 0xCF
    case .volumeUp: 0xE9
    case .volumeDown: 0xEA
    case .eject: 0xB8
    }
  }
}
