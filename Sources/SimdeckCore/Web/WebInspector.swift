import Darwin
import Foundation

/// A tab in the simulator's Safari, or a web view in an app.
public struct WebPage: Codable {
  public let id: Int
  public let url: String
  public let title: String
}

/// The simulator's Safari (or an app's inspectable web views) over its Web Inspector socket — the channel Safari's Develop menu
/// uses: binary plists to webinspectord (`RWI_LISTEN_SOCKET`), and inside them the inspector
/// protocol's JSON to one tab, multiplexed by WebKit's `Target` domain. Private protocol, as
/// Safari sends it. Not safaridriver, which finds no session host on Xcode 27.
final class WebInspector {
  static let safariBundle = "com.apple.mobilesafari"

  struct NotAnswering: Error, CustomStringConvertible { let description: String }

  private let socket: UnixSocket
  private let udid: String
  private let app: App?

  /// An app other than Safari, known by its process: an app signed ad hoc, with no
  /// entitlements, is not listed under its bundle identifier but as `process-<name>`.
  struct App: Codable, Equatable {
    let bundle: String
    let pid: Int32

    /// Launched, or brought to the front when it runs.
    static func launch(_ bundle: String, on udid: String) throws -> App {
      let output = try Shell.run("/usr/bin/xcrun", ["simctl", "launch", udid, bundle])
      guard let pid = parsePid(output) else { throw SimdeckError("\(bundle) gave no pid: \(output)") }
      return App(bundle: bundle, pid: pid)
    }

    static func parsePid(_ output: String) -> Int32? {
      output.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").last.flatMap { Int32($0) }
    }
  }
  private let connection = UUID().uuidString
  private var appKey: String?
  private var attached: (app: String, page: Int, sender: String)?
  private var target: String?
  private var nextId = 0
  private var replies: [Int: Result<[String: Any], SimdeckError>] = [:]

  /// A webinspectord that stopped is started by launchd 10 s after its last start at the
  /// soonest: the connection waits that out, made again when dropped.
  static func connect(_ udid: String, app: App? = nil, within seconds: TimeInterval = 20) throws -> WebInspector {
    let deadline = Date().addingTimeInterval(seconds)
    while true {
      do {
        return try WebInspector(udid: udid, app: app, answerWithin: max(1, deadline.timeIntervalSinceNow))
      } catch let error as NotAnswering {
        if Date().addingTimeInterval(1) > deadline { throw SimdeckError(error.description) }
        Thread.sleep(forTimeInterval: 0.25)
      }
    }
  }

  static func socketPath(_ udid: String) throws -> String {
    let output = try Shell.run("/usr/bin/xcrun", ["simctl", "getenv", udid, "RWI_LISTEN_SOCKET"])
    let path = output.trimmingCharacters(in: .whitespacesAndNewlines)
    if path.isEmpty { throw SimdeckError("\(udid) names no Web Inspector socket") }
    return path
  }

  private init(udid: String, app: App?, answerWithin seconds: TimeInterval) throws {
    self.udid = udid
    self.app = app
    socket = try UnixSocket(path: WebInspector.socketPath(udid))
    try post("_rpc_reportIdentifier:", ["WIRConnectionIdentifierKey": connection])
    try post("_rpc_getConnectedApplications:", ["WIRConnectionIdentifierKey": connection])
    let listed = try pump(for: seconds) { $0?.selector == "_rpc_reportConnectedApplicationList:" }
    if !listed {
      socket.close()
      throw NotAnswering(description: "Web Inspector: no application list in \(Int(seconds)) s")
    }
  }

  deinit { close() }

  func close() {
    detach()
    socket.close()
  }

  // MARK: - Messages

  struct Message {
    let selector: String
    let argument: [String: Any]
  }

  static func frame(_ selector: String, _ argument: [String: Any]) throws -> Data {
    let body = try PropertyListSerialization.data(
      fromPropertyList: ["__selector": selector, "__argument": argument], format: .binary, options: 0)
    var size = UInt32(body.count).bigEndian
    return Data(bytes: &size, count: 4) + body
  }

  func post(_ selector: String, _ argument: [String: Any]) throws {
    try socket.write(WebInspector.frame(selector, argument))
  }

  /// Reads and handles messages until `done` holds — asked first with nil (the state may
  /// already answer), then with each message — or the time is up.
  @discardableResult
  private func pump(for seconds: TimeInterval, _ done: (Message?) -> Bool) throws -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    if done(nil) { return true }
    while let frame = try socket.readFrame(until: deadline) {
      guard
        let decoded = try? PropertyListSerialization.propertyList(from: frame, format: nil)
          as? [String: Any],
        let selector = decoded["__selector"] as? String
      else { continue }
      let message = Message(selector: selector, argument: decoded["__argument"] as? [String: Any] ?? [:])
      handle(message)
      if done(message) || done(nil) { return true }
    }
    return false
  }

  // The application's key ("PID:…") follows its process; the tab's target follows a
  // navigation that swaps the web process (provisional targets are skipped).
  private func handle(_ message: Message) {
    let argument = message.argument
    switch message.selector {
    case "_rpc_reportConnectedApplicationList:":
      appKey = nil
      for (_, entry) in argument["WIRApplicationDictionaryKey"] as? [String: Any] ?? [:] {
        noteApplication(entry as? [String: Any] ?? [:])
      }
    case "_rpc_applicationConnected:":
      noteApplication(argument)
    case "_rpc_applicationDisconnected:":
      if argument["WIRApplicationIdentifierKey"] as? String == appKey { appKey = nil }
    case "_rpc_applicationSentData:":
      handleData(argument)
    default:
      break
    }
  }

  private func noteApplication(_ entry: [String: Any]) {
    guard let key = entry["WIRApplicationIdentifierKey"] as? String else { return }
    let bundle = entry["WIRApplicationBundleIdentifierKey"] as? String
    if app.map({ key == "PID:\($0.pid)" }) ?? (bundle == WebInspector.safariBundle) { appKey = key }
  }

  private func handleData(_ argument: [String: Any]) {
    guard let attached else { return }
    if let destination = argument["WIRDestinationKey"] as? String, destination != attached.sender {
      return
    }
    let raw = argument["WIRMessageDataKey"]
    guard let data = (raw as? Data) ?? (raw as? String)?.data(using: .utf8),
      let message = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return }
    let params = message["params"] as? [String: Any] ?? [:]
    switch message["method"] as? String {
    case "Target.targetCreated":
      let info = params["targetInfo"] as? [String: Any] ?? [:]
      if info["type"] as? String == "page", info["isProvisional"] as? Bool != true {
        target = "\(info["targetId"] ?? "")"
      }
    case "Target.didCommitProvisionalTarget":
      target = "\(params["newTargetId"] ?? "")"
    case "Target.targetDestroyed":
      if "\(params["targetId"] ?? "")" == target { target = nil }
    case "Target.dispatchMessageFromTarget":
      if let text = params["message"] as? String, let body = text.data(using: .utf8),
        let inner = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
      {
        settle(inner)
      }
    default:
      // The outer reply to a forwarded message: only its failure is news.
      if message["error"] != nil { settle(message) }
    }
  }

  private func settle(_ reply: [String: Any]) {
    guard let id = reply["id"] as? Int else { return }
    if let error = reply["error"] {
      let text = (error as? [String: Any])?["message"] as? String ?? "\(error)"
      replies[id] = .failure(SimdeckError(text))
    } else {
      replies[id] = .success(reply["result"] as? [String: Any] ?? [:])
    }
  }

  // MARK: - The application and its pages

  /// The application's key; Safari is launched first when it is not connected.
  private func applicationKey() throws -> String {
    if let appKey { return appKey }
    if app == nil { _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "launch", udid, WebInspector.safariBundle]) }
    try pump(for: 15) { _ in self.appKey != nil }
    if let appKey { return appKey }
    guard let app else { throw SimdeckError("Safari did not connect to the Web Inspector") }
    throw SimdeckError(
      kill(app.pid, 0) == 0
        ? "\(app.bundle) did not connect to the Web Inspector — has it shown a web view?"
        : "\(app.bundle) has quit — simdeck web start --app \(app.bundle)")
  }

  func pages() throws -> [WebPage] {
    let app = try applicationKey()
    try post(
      "_rpc_forwardGetListing:",
      ["WIRConnectionIdentifierKey": connection, "WIRApplicationIdentifierKey": app])
    var listing: [String: Any]?
    let answered = try pump(for: 5) { message in
      guard let message, message.selector == "_rpc_applicationSentListing:",
        message.argument["WIRApplicationIdentifierKey"] as? String == app
      else { return false }
      listing = message.argument["WIRListingKey"] as? [String: Any] ?? [:]
      return true
    }
    if !answered { throw SimdeckError("Web Inspector: no tab listing in 5 s") }
    return (listing ?? [:]).values.compactMap { value in
      guard let tab = value as? [String: Any], tab["WIRTypeKey"] as? String == "WIRTypeWebPage",
        let id = (tab["WIRPageIdentifierKey"] as? NSNumber)?.intValue
      else { return nil }
      return WebPage(id: id, url: tab["WIRURLKey"] as? String ?? "", title: tab["WIRTitleKey"] as? String ?? "")
    }
  }

  /// Inspect one tab; its page target answers `send` from then on.
  func attach(_ page: Int) throws {
    let app = try applicationKey()
    guard try pages().contains(where: { $0.id == page }) else {
      throw SimdeckError(
        self.app.map { "\($0.bundle) has no web view \(page) any more — simdeck web start --app \($0.bundle)" }
          ?? "Safari has no tab \(page) any more (closed?) — simdeck web start <url>")
    }
    detach()
    let sender = UUID().uuidString
    attached = (app, page, sender)
    target = nil
    try post(
      "_rpc_forwardSocketSetup:",
      [
        "WIRConnectionIdentifierKey": connection, "WIRApplicationIdentifierKey": app,
        "WIRPageIdentifierKey": page, "WIRSenderKey": sender, "WIRAutomaticallyPause": false,
      ])
    try waitForTarget(5)
  }

  @discardableResult
  private func waitForTarget(_ seconds: TimeInterval) throws -> String {
    try pump(for: seconds) { _ in self.target != nil }
    guard let target else {
      throw SimdeckError("Web Inspector: the tab has no page target after \(Int(seconds)) s")
    }
    return target
  }

  /// One inspector-protocol command to the attached tab's page.
  func send(_ method: String, _ params: [String: Any] = [:], timeout: TimeInterval = 10) throws
    -> [String: Any]
  {
    guard let attached else { throw SimdeckError("no tab attached") }
    let targetId = try waitForTarget(timeout)
    nextId += 1
    let id = nextId
    let inner = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
    let outer = try JSONSerialization.data(withJSONObject: [
      "id": id, "method": "Target.sendMessageToTarget",
      "params": ["targetId": targetId, "message": String(decoding: inner, as: UTF8.self)],
    ])
    try post(
      "_rpc_forwardSocketData:",
      [
        "WIRConnectionIdentifierKey": connection, "WIRApplicationIdentifierKey": attached.app,
        "WIRPageIdentifierKey": attached.page, "WIRSenderKey": attached.sender,
        "WIRSocketDataKey": outer,
      ])
    try pump(for: timeout) { _ in self.replies[id] != nil }
    guard let reply = replies.removeValue(forKey: id) else {
      throw SimdeckError("Web Inspector: \(method) got no answer in \(Int(timeout)) s")
    }
    return try reply.get()
  }

  private func detach() {
    if let attached, socket.isOpen {
      try? post(
        "_rpc_forwardDidClose:",
        [
          "WIRConnectionIdentifierKey": connection, "WIRApplicationIdentifierKey": attached.app,
          "WIRPageIdentifierKey": attached.page, "WIRSenderKey": attached.sender,
        ])
    }
    attached = nil
    target = nil
  }
}
