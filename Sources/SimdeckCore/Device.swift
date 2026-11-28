import Foundation

extension Simulator {
  public enum Appearance: String, CaseIterable { case light, dark }

  public func setAppearance(_ appearance: Appearance) throws {
    try Shell.run("/usr/bin/xcrun", ["simctl", "ui", udid, "appearance", appearance.rawValue])
  }

  /// A Safari Web Extension turned on and allowed on every website. Safari's «Allow
  /// Extension» switch is kept out of the accessibility tree and takes no synthetic touch,
  /// so the state goes where Safari keeps it — the entry Safari adds once it has seen the
  /// app installed — with Safari and Settings quit to read it anew.
  public func enableSafariExtension(_ bundleId: String) throws -> String {
    let container = try Shell.run(
      "/usr/bin/xcrun", ["simctl", "get_app_container", udid, "com.apple.mobilesafari", "data"]
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    let file = URL(fileURLWithPath: container).appendingPathComponent(
      "Library/Safari/WebExtensions/Extensions.plist")
    guard let data = try? Data(contentsOf: file),
      var extensions = try PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any]
    else { throw SimdeckError("Safari has no extensions yet: open it once") }
    for app in ["com.apple.mobilesafari", "com.apple.Preferences"] {
      _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "terminate", udid, app])
    }
    guard let key = extensions.keys.first(where: { $0.hasPrefix("\(bundleId) (") }),
      var entry = extensions[key] as? [String: Any]
    else { throw SimdeckError("Safari does not list \(bundleId): install the app, open Safari once") }
    let forever = Date(timeIntervalSince1970: 64_060_588_800)  // 4001-01-01
    let permissions = (entry["Permissions"] as? [String]) ?? []
    entry["Enabled"] = true
    entry["EnabledByUserGesture"] = true
    entry["EnabledModificationDate"] = Date()
    entry["GrantedPermissionOrigins"] = ["*://*/*": forever]
    entry["GrantedPermissions"] = Dictionary(uniqueKeysWithValues: permissions.map { ($0, forever) })
    entry["RevokedPermissionOrigins"] = [String: Any]()
    entry["RevokedPermissions"] = [String: Any]()
    extensions[key] = entry
    let written = try PropertyListSerialization.data(fromPropertyList: extensions, format: .binary, options: 0)
    try written.write(to: file)
    return key
  }
}
