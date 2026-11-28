import Foundation

/// Xcode's remote automation session to a simulator — the channel to testmanagerd that UI
/// tests use (XCUIAutomation). Opening one makes the apps already running load their
/// accessibility: an app launched fresh answers the translator with an empty element until
/// some automation client has asked (the Ledger dev client, 2026-11-28, stayed empty for
/// 18 s). The effect outlives the session for those apps; nothing on the device is changed.
/// The same session types text (`type`).
public enum AutomationSession {
  private static var woken = false

  /// A long-lived process serves many commands: each may wake the apps launched since.
  public static func newCommand() { woken = false }

  /// Opens a session and closes it, once per command: true when it did so now.
  @discardableResult
  static func wake(_ simulator: Simulator) throws -> Bool {
    if woken { return false }
    woken = true
    let session = try open(simulator)
    session.perform(NSSelectorFromString("invalidate"))
    return true
  }

  /// Types `text` as XCUITest's typeText does — testmanagerd drives the keyboard, so any
  /// language types and no hardware keyboard is announced (which hides the on-screen one).
  public static func type(_ text: String, on simulator: Simulator, keysPerSecond: Int = 40) throws {
    let session = try open(simulator)
    defer { session.perform(NSSelectorFromString("invalidate")) }
    guard let server = session.perform(NSSelectorFromString("remoteAutomationServer"))?
      .takeUnretainedValue() as? NSObject
    else { throw SimdeckError("the automation session has no server") }
    typealias Send = @convention(c) (AnyObject, Selector, NSString, NSNumber) -> AnyObject?
    typealias Handle = @convention(c) (
      AnyObject, Selector, @escaping @convention(block) (UnsafeRawPointer?, NSError?) -> Void
    ) -> Void
    // The server is a DTX proxy: it answers by forwarding, so `responds(to:)` says no.
    let selector = NSSelectorFromString("_XCTD_sendString:keysPerSecond:")
    let send = unsafeBitCast(server.method(for: selector), to: Send.self)
    guard let receipt = send(server, selector, text as NSString, NSNumber(value: keysPerSecond)),
      let (handle, handleSelector) = ObjC.method(receipt, "handleCompletion:", as: Handle.self)
    else { throw SimdeckError("testmanagerd cannot type") }
    let done = DispatchSemaphore(value: 0)
    var failure: NSError?
    handle(receipt, handleSelector) { _, error in
      failure = error
      done.signal()
    }
    let seconds = 10 + Double(text.count) / Double(max(keysPerSecond, 1))
    if done.wait(timeout: .now() + seconds) == .timedOut {
      throw SimdeckError("testmanagerd did not finish typing in \(Int(seconds)) s")
    }
    if let failure { throw SimdeckError("typing failed: \(failure.localizedDescription)") }
  }

  private static func open(_ simulator: Simulator) throws -> NSObject {
    let path = "\(Frameworks.developerDir)/../SharedFrameworks/XCUIAutomation.framework/XCUIAutomation"
    guard dlopen(path, RTLD_NOW) != nil else {
      throw SimdeckError("XCUIAutomation is out of reach: \(String(cString: dlerror()))")
    }
    guard let providerClass = NSClassFromString("XCUIDeviceRemoteDaemonConnectionProvider") as? NSObject.Type,
      let provider = providerClass.perform(
        NSSelectorFromString("connectionProviderForSimDevice:"), with: simulator.device)?
        .takeUnretainedValue(),
      let sessionClass = NSClassFromString("XCUIDeviceRemoteAutomationSession")
    else { throw SimdeckError("XCUIAutomation has no remote automation session") }
    typealias Request = @convention(c) (
      AnyObject, Selector, AnyObject, @escaping @convention(block) (AnyObject?, NSError?) -> Void
    ) -> Void
    let selector = NSSelectorFromString("requestSessionWithDaemonConnectionProvider:completion:")
    guard let method = class_getClassMethod(sessionClass, selector) else {
      throw SimdeckError("XCUIAutomation cannot request a session")
    }
    let request = unsafeBitCast(method_getImplementation(method), to: Request.self)
    let answered = DispatchSemaphore(value: 0)
    var session: NSObject?
    var failure: NSError?
    request(sessionClass, selector, provider) { opened, error in
      session = opened as? NSObject
      failure = error
      answered.signal()
    }
    if answered.wait(timeout: .now() + 10) == .timedOut {
      throw SimdeckError("testmanagerd opened no automation session in 10 s")
    }
    guard let session else {
      throw SimdeckError("no automation session: \(failure?.localizedDescription ?? "no reason given")")
    }
    return session
  }
}
