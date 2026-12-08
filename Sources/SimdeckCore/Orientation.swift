import CoreGraphics
import Foundation

/// How the device stands, named as Simulator's menu names it: `right` is ⌘→ from portrait
/// (the camera on the right), `left` is ⌘←.
public enum Orientation: String, CaseIterable, Codable {
  case portrait, left, right, upsideDown = "upside-down"

  // The device-orientation event and the screen's interface orientation number the two
  // landscapes the other way round.
  var eventValue: UInt32 {
    switch self {
    case .portrait: 1
    case .upsideDown: 2
    case .right: 4
    case .left: 3
    }
  }

  init?(interface raw: UInt32) {
    switch raw {
    case 1: self = .portrait
    case 2: self = .upsideDown
    case 3: self = .right
    case 4: self = .left
    default: return nil
    }
  }

  public var isLandscape: Bool { self == .left || self == .right }

  /// A point on the screen as it stands, in the portrait frame the HID digitizer takes
  /// (`portrait` is the screen's portrait size). Measured on Xcode 27 by tapping Safari's
  /// Tabs button turned `right`.
  func portraitPoint(_ point: CGPoint, portrait: CGSize) -> CGPoint {
    switch self {
    case .portrait: point
    case .upsideDown: CGPoint(x: portrait.width - point.x, y: portrait.height - point.y)
    case .right: CGPoint(x: point.y, y: portrait.height - point.x)
    case .left: CGPoint(x: portrait.width - point.y, y: point.x)
    }
  }
}

extension Orientation {
  /// An edge of the screen as it stands, named in the digitizer's portrait frame.
  func portraitEdge(_ edge: Edge) -> Edge {
    switch (self, edge) {
    case (_, .none), (.portrait, _): edge
    case (.upsideDown, .top): .bottom
    case (.upsideDown, .bottom): .top
    case (.upsideDown, .left): .right
    case (.upsideDown, .right): .left
    case (.right, .left): .bottom
    case (.right, .right): .top
    case (.right, .top): .left
    case (.right, .bottom): .right
    case (.left, .left): .top
    case (.left, .right): .bottom
    case (.left, .top): .right
    case (.left, .bottom): .left
    }
  }
}

extension Simulator {
  /// The screen in points as it stands now: the tree's frames and a screenshot both come
  /// turned upright.
  public func uprightScreen() throws -> CGSize {
    try orientation().isLandscape ? CGSize(width: screen.height, height: screen.width) : screen
  }

  /// The interface's orientation now, from SimulatorKit's screen.
  ///
  /// SimulatorKit has been seen not to answer for minutes (an iPad, 2026-12-08: its init
  /// waiting on a queue of its own): the read runs beside the main thread, which serves its
  /// queue meanwhile, and gives up after 5 s.
  public func orientation() throws -> Orientation {
    let done = DispatchSemaphore(value: 0)
    let guarded = NSLock()
    var answer: Result<Orientation, Error>?
    Thread.detachNewThread {
      let read = Result { try self.readOrientation() }
      guarded.lock()
      answer = read
      guarded.unlock()
      done.signal()
    }
    let deadline = Date().addingTimeInterval(5)
    while done.wait(timeout: .now() + (Thread.isMainThread ? 0.002 : 5)) == .timedOut {
      if Date() > deadline { throw SimdeckError("the simulator's screen did not answer in 5 s") }
      if Thread.isMainThread { CFRunLoopRunInMode(.defaultMode, 0.002, true) }
    }
    guarded.lock()
    defer { guarded.unlock() }
    return try answer!.get()
  }

  private func readOrientation() throws -> Orientation {
    Frameworks.load()
    guard let screenClass = NSClassFromString("SimulatorKit.SimDeviceScreen") else {
      throw SimdeckError("SimulatorKit's SimDeviceScreen is out of reach")
    }
    typealias Init = @convention(c) (Unmanaged<AnyObject>, Selector, AnyObject, Int) -> Unmanaged<AnyObject>?
    typealias UInt32Getter = @convention(c) (AnyObject, Selector) -> UInt32
    let selector = NSSelectorFromString("initWithDevice:screenID:")
    // Which step gave nothing is the only trace of a failure that does not repeat.
    func missing(_ what: String) -> SimdeckError { SimdeckError("the screen's orientation is out of reach: \(what)") }
    guard let initMethod = class_getMethodImplementation(screenClass, selector),
      let screen = unsafeBitCast(initMethod, to: Init.self)(
        .passRetained(screenClass.alloc()), selector, device, 1)?.takeRetainedValue()
    else { throw missing("SimDeviceScreen gave no screen 1") }
    guard let display = ObjC.get(screen, "screen") else { throw missing("the screen has no display") }
    // The properties come a moment after the screen: unknown (0) until then.
    let deadline = Date().addingTimeInterval(1)
    while true {
      do {
        guard let properties = ObjC.get(display, "screenProperties") else {
          throw missing("the display has no properties")
        }
        guard let (getter, getterSelector) = ObjC.method(properties, "uiOrientation", as: UInt32Getter.self) else {
          throw missing("the properties name no uiOrientation")
        }
        let value = getter(properties, getterSelector)
        guard let orientation = Orientation(interface: value) else { throw missing("uiOrientation is \(value)") }
        return orientation
      } catch {
        if Date() > deadline { throw error }
        Thread.sleep(forTimeInterval: 0.05)
      }
    }
  }

  /// Turns the device as Simulator's Device → Rotate does: a device-orientation GSEvent on
  /// its PurpleWorkspacePort (the message serve-sim's HIDInjector sends).
  public func rotate(to orientation: Orientation) throws {
    let port = try lookup("PurpleWorkspacePort")
    var message = [UInt8](repeating: 0, count: 112)
    let result = message.withUnsafeMutableBytes { bytes -> kern_return_t in
      let base = bytes.baseAddress!
      let header = base.assumingMemoryBound(to: mach_msg_header_t.self)
      header.pointee.msgh_bits = mach_msg_bits_t(MACH_MSG_TYPE_COPY_SEND)
      header.pointee.msgh_size = 108
      header.pointee.msgh_remote_port = port
      header.pointee.msgh_local_port = mach_port_t(MACH_PORT_NULL)
      header.pointee.msgh_voucher_port = mach_port_t(MACH_PORT_NULL)
      header.pointee.msgh_id = 0x7B
      // The event type (device orientation changed, sent by the host), the payload's
      // size, the orientation.
      base.storeBytes(of: UInt32(50) | 0x20000, toByteOffset: 0x18, as: UInt32.self)
      base.storeBytes(of: UInt32(4), toByteOffset: 0x48, as: UInt32.self)
      base.storeBytes(of: orientation.eventValue, toByteOffset: 0x4C, as: UInt32.self)
      return mach_msg_send(header)
    }
    if result != KERN_SUCCESS { throw SimdeckError("the orientation event was not sent (\(result))") }
  }
}

