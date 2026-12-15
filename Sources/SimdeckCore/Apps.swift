import CoreGraphics
import Foundation

/// An app installed on a simulator.
public struct InstalledApp: Codable {
  public let bundleId: String
  public let name: String
  public let type: String
}

/// Installing, launching and opening, through `simctl` — Xcode's own tool, always there
/// beside the frameworks simdeck opens.
public enum Apps {
  @discardableResult
  static func simctl(_ arguments: [String]) throws -> String {
    try Shell.run("/usr/bin/xcrun", ["simctl"] + arguments)
  }

  /// The bundle identifier of the app installed.
  @discardableResult
  public static func install(_ path: String, on simulator: Simulator) throws -> String {
    let app = URL(fileURLWithPath: path).standardizedFileURL
    guard
      let info = NSDictionary(contentsOf: app.appendingPathComponent("Info.plist")),
      let bundleId = info["CFBundleIdentifier"] as? String
    else { throw SimdeckError("\(app.path) is no app bundle (no Info.plist with CFBundleIdentifier)") }
    try simctl(["install", simulator.udid, app.path])
    return bundleId
  }

  /// Launched and on screen: its accessibility answers within `timeout`.
  public static func launch(_ bundleId: String, on simulator: Simulator, timeout: TimeInterval) throws
    -> Element
  {
    try simctl(["launch", simulator.udid, bundleId])
    let name = try installed(on: simulator, all: true).first { $0.bundleId == bundleId }?.name
    let deadline = Date().addingTimeInterval(timeout)
    var asked = Date()
    while true {
      // Waking reaches only the apps already up: one slower than the first try is woken again.
      if Date().timeIntervalSince(asked) > 2 {
        AutomationSession.newCommand()
        asked = Date()
      }
      let root = try Accessibility.frontmost(simulator, timeout: 0)
      if root.frame.width > 0, name == nil || root.label == name { return root }
      if Date() > deadline {
        throw SimdeckError("\(bundleId) launched but is not on screen after \(Int(timeout)) s (\(root.label ?? "nothing") is)")
      }
      Thread.sleep(forTimeInterval: 0.25)
    }
  }

  public static func terminate(_ bundleId: String, on simulator: Simulator) throws {
    try simctl(["terminate", simulator.udid, bundleId])
  }

  public static func uninstall(_ bundleId: String, on simulator: Simulator) throws {
    try simctl(["uninstall", simulator.udid, bundleId])
  }

  /// Opened, and iOS's «Open in "<App>"?» answered when it comes (a second or so) by `tap`
  /// on its button — the caller's, since a touch is the daemon's to send. True when the
  /// question was answered.
  @discardableResult
  public static func open(_ url: String, on simulator: Simulator, tap: (CGPoint) throws -> Void) throws -> Bool {
    try simctl(["openurl", simulator.udid, url])
    var deadline = Date().addingTimeInterval(1.5)
    // A touch while the question slides in is lost: its button is pressed once it stands
    // where it stood a moment before.
    var seen: CGPoint?
    var since = Date()
    while Date() < deadline {
      Thread.sleep(forTimeInterval: 0.25)
      guard let root = try? Accessibility.frontmost(simulator, timeout: 0) else { continue }
      let elements = root.flattened()
      guard elements.contains(where: { ($0.label ?? "").hasPrefix("Open in") }),
        let button = elements.first(where: { $0.role == "Button" && $0.label == "Open" })
      else { continue }
      if seen == button.frame.center, Date().timeIntervalSince(since) >= 0.4 {
        try tap(button.frame.center)
        return true
      }
      if seen == nil { deadline = deadline.addingTimeInterval(1) }
      if seen != button.frame.center { since = Date() }
      seen = button.frame.center
    }
    return false
  }

  /// User apps, or every app with `all`.
  public static func installed(on simulator: Simulator, all: Bool = false) throws -> [InstalledApp] {
    let listing = try simctl(["listapps", simulator.udid])
    guard
      let apps = try PropertyListSerialization.propertyList(from: Data(listing.utf8), format: nil)
        as? [String: [String: Any]]
    else { throw SimdeckError("simctl listapps answered nothing readable") }
    return apps.map { bundleId, info in
      InstalledApp(
        bundleId: bundleId,
        name: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? bundleId,
        type: info["ApplicationType"] as? String ?? "")
    }
    .filter { all || $0.type == "User" }
    .sorted { $0.bundleId < $1.bundleId }
  }
}
