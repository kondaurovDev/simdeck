import AppKit
import Foundation

/// The simulator around the app — permissions, pushes, location, logs, its pasteboard and
/// its life — mostly through `simctl`.
extension Simulator {
  // MARK: - Permissions

  public enum PermissionAction: String, CaseIterable { case grant, revoke, reset }

  /// `camera` is not in simctl's help and works (iOS 27.2); notifications are kept by
  /// SpringBoard, not TCC, and simctl refuses them.
  public func permission(_ action: PermissionAction, _ service: String, _ bundleId: String) throws {
    if service == "notifications" {
      throw SimdeckError("simctl cannot set notifications: let the app ask, then simdeck alert accept")
    }
    try Apps.simctl(["privacy", udid, action.rawValue, service, bundleId])
  }

  // MARK: - Pushes

  public func push(_ payload: Data, to bundleId: String) throws {
    guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any], object["aps"] != nil
    else { throw SimdeckError("a push is a JSON object with an aps key") }
    try Shell.run("/usr/bin/xcrun", ["simctl", "push", udid, bundleId, "-"], input: payload)
  }

  public static func pushPayload(title: String, body: String?) throws -> Data {
    var alert = ["title": title]
    alert["body"] = body
    return try JSONSerialization.data(withJSONObject: ["aps": ["alert": alert]])
  }

  // MARK: - Location

  public struct Coordinate: Equatable {
    public let text: String
    /// "55.75,37.61", within the globe's range.
    public init(_ text: String) throws {
      let parts = text.split(separator: ",", omittingEmptySubsequences: false).map { Double($0) }
      guard parts.count == 2, let latitude = parts[0], let longitude = parts[1],
        abs(latitude) <= 90, abs(longitude) <= 180
      else { throw SimdeckError("\(text) is no <lat,lon>") }
      self.text = text
    }
  }

  public func setLocation(_ at: Coordinate) throws { try Apps.simctl(["location", udid, "set", at.text]) }

  public func route(_ points: [Coordinate], speed: Double?) throws {
    guard points.count > 1 else { throw SimdeckError("a route is two points or more") }
    try Apps.simctl(
      ["location", udid, "start"] + (speed.map { ["--speed=\($0)"] } ?? []) + points.map(\.text))
  }

  public func runLocation(_ scenario: String) throws { try Apps.simctl(["location", udid, "run", scenario]) }
  public func clearLocation() throws { try Apps.simctl(["location", udid, "clear"]) }
  public func locationScenarios() throws -> String { try Apps.simctl(["location", udid, "list"]) }

  // MARK: - Logs

  public struct LogFilter {
    public var errors = false
    public var all = false
    public init(errors: Bool = false, all: Bool = false) {
      self.errors = errors
      self.all = all
    }

    func predicate(process: String) -> String {
      let name = process.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
      // Activities (taps, transitions) are events too, without a message of the app's.
      var parts = ["process == \"\(name)\"", "eventType == logEvent"]
      if !all { parts.append("NOT (subsystem BEGINSWITH \"com.apple.\") AND sender != \"libMobileGestalt.dylib\"") }
      if errors { parts.append("(messageType == error OR messageType == fault)") }
      return parts.joined(separator: " AND ")
    }
  }

  /// `log` run inside the simulator: `Logger`, `os_log` and `NSLog`; `print` goes to stdout
  /// and never reaches it.
  public func logCommand(_ bundleId: String, filter: LogFilter, last: String?) throws -> [String] {
    let executable = try executableName(bundleId)
    let base = ["simctl", "spawn", udid, "log"]
    let predicate = ["--predicate", filter.predicate(process: executable), "--style", "compact"]
    guard let last else { return base + ["stream", "--level", "info"] + predicate }
    return base + ["show", "--last", last, "--info"] + predicate
  }

  public func logs(_ bundleId: String, filter: LogFilter, last: String) throws -> [String] {
    try Shell.run("/usr/bin/xcrun", try logCommand(bundleId, filter: filter, last: last))
      .split(separator: "\n").map(String.init)
      .filter { !$0.hasPrefix("getpwuid_r") && !$0.hasPrefix("Timestamp ") }
  }

  /// Until interrupted: this process becomes `log stream`, so ending it ends the stream.
  public func followLogs(_ bundleId: String, filter: LogFilter) throws {
    let words = ["/usr/bin/xcrun"] + (try logCommand(bundleId, filter: filter, last: nil))
    var argv: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
    execv(words[0], &argv)
    throw SimdeckError("log stream did not start: \(String(cString: strerror(errno)))")
  }

  private func executableName(_ bundleId: String) throws -> String {
    let app = URL(fileURLWithPath: try container(bundleId, "app"))
    guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Info.plist")),
      let name = info["CFBundleExecutable"] as? String
    else { throw SimdeckError("\(bundleId) has no executable") }
    return name
  }

  // MARK: - Data

  public func container(_ bundleId: String, _ kind: String) throws -> String {
    try Apps.simctl(["get_app_container", udid, bundleId, kind])
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  public func addMedia(_ files: [String]) throws {
    let paths = files.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    for path in paths where !FileManager.default.fileExists(atPath: path) {
      throw SimdeckError("no file \(path)")
    }
    try Apps.simctl(["addmedia", udid] + paths)
  }

  // MARK: - Pasteboard

  /// The simulator's pasteboard can be kept in step with the Mac's: what is read then is
  /// whatever the person copied last, so it is not printed.
  public func pasteboard() throws -> String {
    let text = try Apps.simctl(["pbpaste", udid])
    if !text.isEmpty, text == NSPasteboard.general.string(forType: .string) {
      throw SimdeckError(Self.synced)
    }
    return text
  }

  public func setPasteboard(_ text: String) throws {
    // simctl reads its input in the locale's encoding.
    try Shell.run(
      "/usr/bin/env", ["LC_ALL=en_US.UTF-8", "xcrun", "simctl", "pbcopy", udid], input: Data(text.utf8))
    if try Shell.run("/usr/bin/env", ["LC_ALL=en_US.UTF-8", "xcrun", "simctl", "pbpaste", udid]) != text {
      throw SimdeckError("not kept. \(Self.synced)")
    }
  }

  private static let synced =
    "the simulator's pasteboard follows the Mac's (Simulator's Edit → Automatically Sync Pasteboard)"

  // MARK: - Status bar

  public func cleanStatusBar(time: String) throws {
    try Apps.simctl([
      "status_bar", udid, "override", "--time", time, "--dataNetwork", "wifi", "--wifiMode", "active",
      "--wifiBars", "3", "--cellularMode", "active", "--cellularBars", "4", "--batteryState", "discharging",
      "--batteryLevel", "100",
    ])
  }

  public func clearStatusBar() throws { try Apps.simctl(["status_bar", udid, "clear"]) }

  // MARK: - Face ID / Touch ID

  public enum Biometrics: String, CaseIterable { case enroll, unenroll, match, fail }

  /// The Darwin notifications Simulator's Features menu posts: an enrollment state, and a
  /// face (`pearl`) or finger shown to the sensor — the device listens to its own.
  public func biometrics(_ action: Biometrics) throws {
    func notify(_ arguments: String...) throws {
      try Apps.simctl(["spawn", udid, "notifyutil"] + arguments)
    }
    let enrollment = "com.apple.BiometricKit.enrollmentChanged"
    switch action {
    case .enroll, .unenroll:
      try notify("-s", enrollment, action == .enroll ? "1" : "0")
      try notify("-p", enrollment)
    case .match, .fail:
      let result = action == .match ? "match" : "nomatch"
      for sensor in ["pearl", "fingerTouch"] { try notify("-p", "com.apple.BiometricKit_Sim.\(sensor).\(result)") }
    }
  }

  // MARK: - Life

  public func boot() throws {
    if !isBooted { try Apps.simctl(["boot", udid]) }
    try Apps.simctl(["bootstatus", udid])
  }

  public func shutdown() throws { try Apps.simctl(["shutdown", udid]) }

  /// Everything on it is lost, so a booted one — in use, perhaps by another agent — is refused.
  public func erase() throws {
    if state != "Shutdown" { throw SimdeckError("\(name) is \(state): simdeck shutdown first") }
    try Apps.simctl(["erase", udid])
  }

  /// The new simulator's UDID.
  public func clone(as newName: String) throws -> String {
    if state != "Shutdown" { throw SimdeckError("\(name) is \(state): only a shut down simulator can be cloned") }
    return try Apps.simctl(["clone", udid, newName]).trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// A system prompt on screen: SpringBoard's, in English.
public struct SystemAlert {
  public let texts: [String]
  public let buttons: [Element]

  static let accepting = ["Allow", "Allow While Using App", "Allow Full Access", "OK", "Open", "Continue"]
  static let dismissing = ["Don’t Allow", "Don't Allow", "Cancel", "Not Now", "Ask App Not to Track"]

  /// A prompt is the frontmost application while it is up, its name blank; the home screen's
  /// is not, and the status bar alone has no answers among its elements.
  public init?(_ root: Element) {
    guard (root.label ?? "").trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
    let elements = root.flattened().dropFirst()
    buttons = elements.filter { $0.role == "Button" && $0.frame.width > 0 }
    let names = buttons.compactMap(\.label)
    guard names.contains(where: { (Self.accepting + Self.dismissing).contains($0) }) else { return nil }
    texts = elements.filter { $0.role == "StaticText" }.compactMap(\.label)
  }

  public func button(accept: Bool) -> Element? {
    for name in accept ? Self.accepting : Self.dismissing {
      if let button = buttons.first(where: { $0.label == name }) { return button }
    }
    return nil
  }
}
