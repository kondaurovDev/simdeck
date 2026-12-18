import CoreGraphics
import Foundation

/// One element of the screen's accessibility tree, frames in points.
public struct Element: Codable {
  public var role: String
  public var label: String?
  public var value: String?
  public var identifier: String?
  public var frame: Frame
  public var children: [Element]
  /// Said on the root when the screen holds what this tree cannot show.
  public var note: String? = nil

  public struct Frame: Codable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var center: CGPoint { CGPoint(x: x + width / 2, y: y + height / 2) }
  }

  public var isField: Bool { ["TextField", "TextArea", "SearchField", "SecureTextField"].contains(role) }

  /// What a target is matched by: the label, and for a field what it holds.
  public var text: String { label.flatMap { $0.isEmpty ? nil : $0 } ?? (isField ? value ?? "" : "") }

  public func flattened() -> [Element] { [self] + children.flatMap { $0.flattened() } }

  /// Safari's page is drawn by a process of its own (WebContent) that the app's tree does not
  /// reach: the tree shows the browser's bars only, and says where the page is read.
  public func notingThePage() -> Element {
    guard role == "Application", label == "Safari" else { return self }
    var noted = self
    noted.note = "the page is not in this tree: simdeck web tree reads it"
    return noted
  }
}

/// Reads the tree through AccessibilityPlatformTranslation, which turns the simulator's
/// accessibility into macOS elements; requests go to the device through SimDevice, as
/// idb's accessibility commands do (MIT, facebook/idb).
public enum Accessibility {
  // The translator holds its delegate weakly.
  private static var bridges: [Bridge] = []

  public static func frontmost(_ simulator: Simulator, timeout: TimeInterval = 3) throws -> Element {
    let deadline = Date().addingTimeInterval(timeout)
    while true {
      let root = try read(simulator) { translator, token in
        typealias Front = @convention(c) (AnyObject, Selector, UInt32, NSString) -> AnyObject?
        guard
          let (front, selector) = ObjC.method(
            translator, "frontmostApplicationWithDisplayId:bridgeDelegateToken:", as: Front.self)
        else { return nil }
        return front(translator, selector, 0, token)
      }
      if root.frame.width > 0 { return root }
      // Safari on an iPad (a scene beside a hidden window) is no frontmost application to the
      // translator, though its elements answer a hit test: the app is read through the pid
      // of what is in the middle of the screen.
      if let app = try? application(atCentreOf: simulator), app.frame.width > 0 { return app }
      if (try? AutomationSession.wake(simulator)) == true { continue }
      // An app just brought up answers with an empty element until its accessibility wakes.
      if Date() > deadline { return root }
      Thread.sleep(forTimeInterval: 0.25)
    }
  }

  private static func application(atCentreOf simulator: Simulator) throws -> Element {
    let centre = CGPoint(x: simulator.screen.width / 2, y: simulator.screen.height / 2)
    return try read(simulator) { translator, token in
      typealias At = @convention(c) (AnyObject, Selector, CGPoint, UInt32, NSString) -> AnyObject?
      typealias ForPid = @convention(c) (AnyObject, Selector, Int32) -> AnyObject?
      typealias Pid = @convention(c) (AnyObject, Selector) -> Int32
      guard
        let (at, atSelector) = ObjC.method(
          translator, "objectAtPoint:displayId:bridgeDelegateToken:", as: At.self),
        let hit = at(translator, atSelector, centre, 0, token),
        let (pid, pidSelector) = ObjC.method(hit, "pid", as: Pid.self),
        let (forPid, forPidSelector) = ObjC.method(
          translator, "translationApplicationObjectForPid:", as: ForPid.self)
      else { return nil }
      return forPid(translator, forPidSelector, pid(hit, pidSelector))
    }
  }

  /// Whether the on-screen keyboard is up. It is missing from the app's tree, but a hit
  /// test low on the screen lands on a key: a one-letter button, or one of the keys named
  /// below — in any layout.
  public static func keyboardVisible(_ simulator: Simulator) throws -> Bool {
    let screen = try simulator.uprightScreen()
    let keys: Set<String> = ["shift", "delete", "space", "more", "emoji", "Return", "dictation"]
    let points = [
      CGPoint(x: screen.width * 0.5, y: screen.height * 0.86),
      CGPoint(x: screen.width * 0.15, y: screen.height * 0.8),
      CGPoint(x: screen.width * 0.5, y: screen.height * 0.93),
    ]
    for point in points {
      guard let hit = try? element(at: point, in: simulator), hit.role == "Button" else { continue }
      if let id = hit.identifier, keys.contains(id) { return true }
      if (hit.label ?? "").count == 1, hit.frame.height < 80 { return true }
    }
    return false
  }

  /// The element under a point, whichever process draws it.
  public static func element(at point: CGPoint, in simulator: Simulator) throws -> Element {
    do {
      return try hit(point, in: simulator)
    } catch {
      // A web page not yet asked for its accessibility answers no hit test until an
      // automation client wakes it, as an app launched fresh does.
      guard (try? AutomationSession.wake(simulator)) == true else { throw error }
      return try hit(point, in: simulator)
    }
  }

  // The hit test takes the point in the screen's portrait frame, as the digitizer does,
  // and answers with frames as the screen stands.
  private static func portraitPoint(_ point: CGPoint, in simulator: Simulator) -> CGPoint {
    ((try? simulator.orientation()) ?? .portrait).portraitPoint(point, portrait: simulator.screen)
  }

  private static func hit(_ point: CGPoint, in simulator: Simulator) throws -> Element {
    let point = portraitPoint(point, in: simulator)
    return try read(simulator, children: false) { translator, token in
      typealias At = @convention(c) (AnyObject, Selector, CGPoint, UInt32, NSString) -> AnyObject?
      guard
        let (at, selector) = ObjC.method(
          translator, "objectAtPoint:displayId:bridgeDelegateToken:", as: At.self)
      else { return nil }
      return at(translator, selector, point, 0, token)
    }
  }

  private static func read(
    _ simulator: Simulator, children: Bool = true,
    _ translation: (NSObject, NSString) -> AnyObject?
  ) throws -> Element {
    Frameworks.load()
    guard let translatorClass = NSClassFromString("AXPTranslator") as? NSObject.Type,
      let translator = translatorClass.perform(NSSelectorFromString("sharedInstance"))?
        .takeUnretainedValue() as? NSObject
    else { throw SimdeckError("AccessibilityPlatformTranslation is out of reach") }
    let bridge = Bridge(device: simulator.device)
    bridges.append(bridge)
    defer { bridges.removeAll { $0 === bridge } }
    translator.setValue(bridge, forKey: "bridgeTokenDelegate")
    translator.setValue(true, forKey: "supportsDelegateTokens")
    let token = UUID().uuidString as NSString
    guard let object = translation(translator, token) as? NSObject else {
      throw SimdeckError("the simulator's accessibility does not answer")
    }
    object.setValue(token, forKey: "bridgeDelegateToken")
    guard
      let element = translator.perform(
        NSSelectorFromString("macPlatformElementFromTranslation:"), with: object)?
        .takeUnretainedValue()
    else { throw SimdeckError("no element for the translation") }
    return convert(element, token, children: children)
  }

  private static func convert(_ element: AnyObject, _ token: NSString, children: Bool) -> Element {
    (ObjC.get(element, "translation") as? NSObject)?.setValue(token, forKey: "bridgeDelegateToken")
    let role = (ObjC.get(element, "accessibilityRole") as? String) ?? ""
    let value = ObjC.get(element, "accessibilityValue").map { "\($0)" }
    typealias FrameGetter = @convention(c) (AnyObject, Selector) -> CGRect
    let rect = ObjC.method(element, "accessibilityFrame", as: FrameGetter.self)
      .map { getter, selector in getter(element, selector) } ?? .zero
    let kids = children ? (ObjC.get(element, "accessibilityChildren") as? [AnyObject]) ?? [] : []
    return Element(
      role: role.hasPrefix("AX") ? String(role.dropFirst(2)) : role,
      label: (ObjC.get(element, "accessibilityLabel") as? String).flatMap { $0.isEmpty ? nil : $0 },
      value: value.flatMap { $0.isEmpty ? nil : $0 },
      identifier: (ObjC.get(element, "accessibilityIdentifier") as? String).flatMap {
        $0.isEmpty ? nil : $0
      },
      frame: Element.Frame(
        x: rect.origin.x, y: rect.origin.y, width: rect.width, height: rect.height),
      children: kids.map { convert($0, token, children: true) })
  }
}

// The translator asks its delegate for a callback per token; the callback carries each
// request to the device and waits for the answer.
private final class Bridge: NSObject {
  let device: NSObject
  let queue = DispatchQueue(label: "simdeck.accessibility")

  init(device: NSObject) { self.device = device }

  @objc(accessibilityTranslationDelegateBridgeCallbackWithToken:)
  func callback(withToken token: NSString) -> Any {
    let block: @convention(block) (AnyObject) -> AnyObject? = { [device, queue] request in
      typealias Send = @convention(c) (
        AnyObject, Selector, AnyObject, DispatchQueue, @escaping @convention(block) (AnyObject?) -> Void
      ) -> Void
      guard
        let (send, selector) = ObjC.method(
          device, "sendAccessibilityRequestAsync:completionQueue:completionHandler:", as: Send.self)
      else { return nil }
      let done = DispatchSemaphore(value: 0)
      var response: AnyObject?
      send(device, selector, request, queue) { answer in
        response = answer
        done.signal()
      }
      _ = done.wait(timeout: .now() + 5)
      return response
    }
    return block as AnyObject
  }

  @objc(accessibilityTranslationConvertPlatformFrameToSystem:withToken:)
  func convert(_ rect: CGRect, withToken token: NSString) -> CGRect { rect }

  @objc(accessibilityTranslationRootParentWithToken:)
  func rootParent(withToken token: NSString) -> Any? { nil }
}
