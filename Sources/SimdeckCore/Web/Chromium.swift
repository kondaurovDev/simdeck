import Darwin
import Foundation

/// A Chromium browser on the Mac — Chrome, Chromium, Brave, Edge — as a process of the
/// session's own, with a profile of its own, driven over the Chrome DevTools Protocol: JSON
/// on a WebSocket the browser opens on a local port (docs/web.md, «A desktop browser»).
public enum Chromium {
  static let apps = [
    "chrome": "Google Chrome", "chromium": "Chromium", "brave": "Brave Browser", "edge": "Microsoft Edge",
  ]

  static var folders: [URL] {
    let home = FileManager.default.homeDirectoryForCurrentUser
    return [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
  }

  /// The viewport: `1440x900`, or `1440x900@2` for a retina screen's pixels.
  public struct Window: Codable, Equatable {
    public var width: Int
    public var height: Int
    public var scale: Double

    static let standard = Window(width: 1440, height: 900, scale: 1)

    init(width: Int, height: Int, scale: Double) {
      self.width = width
      self.height = height
      self.scale = scale
    }

    public init(_ text: String) throws {
      let parts = text.lowercased().split(separator: "@", omittingEmptySubsequences: false)
      let sides = (parts.first ?? "").split(separator: "x", omittingEmptySubsequences: false).map { Int($0) }
      let scale = parts.count == 2 ? Double(parts[1]) : 1
      guard parts.count <= 2, sides.count == 2, let width = sides[0], let height = sides[1], let scale,
        width > 0, height > 0, scale > 0
      else { throw SimdeckError("--window takes <width>x<height>, or <width>x<height>@2: \(text)") }
      self.init(width: width, height: height, scale: scale)
    }
  }

  struct Running: Codable, Equatable {
    var pid: Int32
    var port: Int
    /// The tab, as the protocol names it.
    var target: String
    var profile: String
    var executable: String
    var window: Window
    var shown: Bool
    // Added after 0.4.0, whose session files are still read.
    var dark: Bool?
    /// A profile kept between sessions, by its name; nil for the session's own.
    var kept: String?
    /// The tabs in the order the session met them: the browser lists them in none.
    var tabs: [String]?

    var name: String { URL(fileURLWithPath: executable).lastPathComponent }
  }

  /// The browser's tabs in the order they were first seen: `known` first, as it stood, then
  /// the new ones.
  static func ordered(_ tabs: [Tab], known: [String]) -> [Tab] {
    let old = known.compactMap { id in tabs.first { $0.id == id } }
    return old + tabs.filter { !known.contains($0.id) }
  }

  /// A tab of the browser, as `web tabs` lists it.
  public struct Tab: Codable, Equatable {
    public let id: String
    public let url: String
    public let title: String
    /// The tab whose page opened it.
    public let opener: String?
  }

  // MARK: - The browser on disk

  /// The binary of `chrome`, `chromium`, `brave` or `edge` as installed, else of the app or
  /// the binary at a path.
  static func executable(_ pick: String, in folders: [URL] = folders) throws -> String {
    if let app = apps[pick.lowercased()] {
      for folder in folders {
        if let found = binary(of: folder.appendingPathComponent("\(app).app")) { return found }
      }
      throw SimdeckError("\(app) is not in \(folders.map(\.path).joined(separator: " or ")) — --browser also takes a path")
    }
    let path = URL(fileURLWithPath: (pick as NSString).expandingTildeInPath)
    if path.pathExtension == "app", let found = binary(of: path) { return found }
    var folder: ObjCBool = false
    if FileManager.default.fileExists(atPath: path.path, isDirectory: &folder), !folder.boolValue,
      FileManager.default.isExecutableFile(atPath: path.path)
    {
      return path.path
    }
    throw SimdeckError("no browser \(pick.debugDescription) — \(apps.keys.sorted().joined(separator: ", ")), or a path to one")
  }

  static func binary(of app: URL) -> String? {
    guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
      let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
      let name = info["CFBundleExecutable"] as? String
    else { return nil }
    let binary = app.appendingPathComponent("Contents/MacOS/\(name)").path
    return FileManager.default.isExecutableFile(atPath: binary) ? binary : nil
  }

  // MARK: - Starting and ending

  static func arguments(profile: String, window: Window, shown: Bool, dark: Bool) -> [String] {
    var list = [
      "--user-data-dir=\(profile)", "--remote-debugging-port=0",
      "--window-size=\(window.width),\(window.height)", "--force-device-scale-factor=\(window.scale)",
      // Said either way: a browser left to itself takes the Mac's appearance.
      "--blink-settings=preferredColorScheme=\(dark ? 0 : 1)",
      "--no-first-run", "--no-default-browser-check", "--disable-sync", "--disable-background-networking",
      // A new profile asks the login keychain for «Chrome Safe Storage» otherwise.
      "--use-mock-keychain", "--password-store=basic",
      // A window behind another, or none at all, keeps its timers and frames.
      "--disable-renderer-backgrounding", "--disable-backgrounding-occluded-windows",
      "--disable-background-timer-throttling",
    ]
    if !shown { list.append("--headless=new") }
    return list + ["about:blank"]
  }

  /// A browser of the session's own, its one tab blank. `profile` is made anew, unless it is
  /// one `kept` between sessions under that name.
  static func launch(executable: String, profile: URL, window: Window, shown: Bool, dark: Bool, kept: String?)
    throws -> Running
  {
    if kept == nil { try? FileManager.default.removeItem(at: profile) }
    try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
    // The file is the browser's own once it has run.
    if !FileManager.default.fileExists(atPath: profile.appendingPathComponent("Default/Preferences").path) {
      try writePreferences(in: profile)
    }
    // A browser already on this profile takes the new one's place and the new one quits.
    try? FileManager.default.removeItem(at: profile.appendingPathComponent("DevToolsActivePort"))
    let pid = try Detached.spawn(
      [executable] + arguments(profile: profile.path, window: window, shown: shown, dark: dark))
    var running = Running(
      pid: pid, port: 0, target: "", profile: profile.path, executable: executable, window: window, shown: shown,
      dark: dark, kept: kept)
    do {
      let door: (port: Int, path: String)
      do { door = try debuggingPort(in: profile, of: pid) } catch {
        throw kept.map { SimdeckError("\(error) — is the profile \($0) open in another browser?") } ?? error
      }
      running.port = door.port
      running.target = try firstTab(port: door.port, browser: door.path)
      return running
    } catch {
      end(running)
      throw error
    }
  }

  static let downloads = "Downloads"

  // A file the page saves would land in the person's own Downloads otherwise.
  static func writePreferences(in profile: URL) throws {
    let folder = profile.appendingPathComponent("Default")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let preferences = [
      "download": ["default_directory": profile.appendingPathComponent(downloads).path, "prompt_for_download": false]
    ]
    try JSONSerialization.data(withJSONObject: preferences).write(to: folder.appendingPathComponent("Preferences"))
  }

  /// `DevToolsActivePort`, which the browser writes into its profile: the port it chose, then
  /// the path of its own socket.
  static func parsePort(_ text: String) -> (port: Int, path: String)? {
    let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    guard lines.count >= 2, let port = Int(lines[0]), lines[1].hasPrefix("/") else { return nil }
    return (port, lines[1])
  }

  private static func debuggingPort(in profile: URL, of pid: Int32, within seconds: TimeInterval = 20) throws -> (
    port: Int, path: String
  ) {
    let file = profile.appendingPathComponent("DevToolsActivePort")
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
      if let text = try? String(contentsOf: file, encoding: .utf8), let found = parsePort(text) { return found }
      if !alive(pid) { throw SimdeckError("the browser quit as it started") }
      Thread.sleep(forTimeInterval: 0.05)
    }
    throw SimdeckError("the browser opened no debugging port in \(Int(seconds)) s")
  }

  private static func firstTab(port: Int, browser path: String) throws -> String {
    let browser = try ChromiumPage(port: port, path: path)
    defer { browser.close() }
    let deadline = Date().addingTimeInterval(10)
    repeat {
      let targets = try browser.send("Target.getTargets")["targetInfos"] as? [[String: Any]] ?? []
      if let tab = targets.first(where: { $0["type"] as? String == "page" }), let id = tab["targetId"] as? String {
        return id
      }
      Thread.sleep(forTimeInterval: 0.1)
    } while Date() < deadline
    throw SimdeckError("the browser opened no tab")
  }

  static func alive(_ pid: Int32) -> Bool {
    // A child that has exited answers kill() until it is reaped.
    waitpid(pid, nil, WNOHANG)
    return kill(pid, 0) == 0
  }

  /// The browser asked to quit, killed with its helpers when it does not; its profile
  /// removed unless it is a kept one.
  static func end(_ running: Running) {
    let pid = running.pid
    // Asked by the protocol first: a kept profile's cookies reach the disk on a quit of
    // the browser's own, not on a signal.
    if alive(pid), running.kept != nil, running.port != 0,
      let browser = try? ChromiumPage(port: running.port, path: "/devtools/page/\(running.target)")
    {
      _ = try? browser.send("Browser.close", timeout: 3)
      let asked = Date().addingTimeInterval(5)
      while alive(pid), Date() < asked { Thread.sleep(forTimeInterval: 0.05) }
    }
    if alive(pid) { kill(pid, SIGTERM) }
    let deadline = Date().addingTimeInterval(5)
    while alive(pid), Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
    if alive(pid) { kill(-pid, SIGKILL) }
    if running.kept == nil { try? FileManager.default.removeItem(atPath: running.profile) }
  }

  // MARK: - Kept profiles

  /// Profiles kept between sessions: a sign-in made once by hand stays. Not in the caches,
  /// which the system may empty.
  static var profiles: URL {
    if let custom = ProcessInfo.processInfo.environment["SIMDECK_PROFILE_DIR"] { return URL(fileURLWithPath: custom) }
    return FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/simdeck/profiles")
  }

  static func keptProfile(_ name: String) throws -> URL {
    guard name.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]*$", options: .regularExpression) != nil else {
      throw SimdeckError("a profile's name is letters, digits, dots and dashes: \(name.debugDescription)")
    }
    return profiles.appendingPathComponent(name)
  }

  public static func keptProfiles() -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: profiles.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
  }
}

enum Detached {
  /// A process in a session of its own, which outlives the command that started it; its
  /// output goes nowhere.
  static func spawn(_ arguments: [String]) throws -> Int32 {
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    for descriptor: Int32 in [0, 1, 2] {
      posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", descriptor == 0 ? O_RDONLY : O_WRONLY, 0)
    }
    var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { (text: String) in strdup(text) } + [nil]
    defer { argv.forEach { free($0) } }
    var pid: pid_t = 0
    let result = posix_spawn(&pid, arguments[0], &actions, &attributes, &argv, environ)
    if result != 0 { throw SimdeckError("\(URL(fileURLWithPath: arguments[0]).lastPathComponent) did not start (\(result))") }
    return pid
  }
}

/// One target of a Chromium browser — a tab, or the browser itself — on its socket.
final class ChromiumPage: PageChannel {
  private let socket: WebSocket
  private var nextId = 0

  init(port: Int, path: String) throws {
    guard let url = URL(string: "ws://127.0.0.1:\(port)\(path)") else { throw SimdeckError("no socket at \(path)") }
    socket = WebSocket(url)
  }

  /// A tab: its dialogs are answered by the command that raises them.
  convenience init(_ running: Chromium.Running) throws {
    try self.init(port: running.port, path: "/devtools/page/\(running.target)")
    lasting = running.kept != nil
    // Without the Page domain a dialog is the browser's own, and nothing can answer it;
    // one that opened between two commands is that, and the page does not answer.
    do { try send("Page.enable", timeout: 5) } catch { held = true }
  }

  /// How a JavaScript dialog is answered, and what a `prompt` is given.
  struct Answer: Equatable {
    var accept = true
    var text: String?

    /// `accept`, `dismiss`, or the text a `prompt` is answered with.
    init(_ word: String? = nil) {
      switch word {
      case nil, "accept": break
      case "dismiss": accept = false
      default: text = word
      }
    }
  }

  var answer = Answer()
  /// The dialogs answered on this connection, as a person would read them.
  private(set) var dialogs: [String] = []
  private var held = false

  private func answerDialog(_ opening: [String: Any]) throws {
    // An accepted prompt is given its own default unless told: the protocol's is "".
    let text = answer.text ?? opening["defaultPrompt"] as? String ?? ""
    let params: [String: Any] = ["accept": answer.accept, "promptText": text]
    nextId += 1
    let body = try JSONSerialization.data(withJSONObject: [
      "id": nextId, "method": "Page.handleJavaScriptDialog", "params": params,
    ])
    try socket.send(String(decoding: body, as: UTF8.self))
    let kind = opening["type"] as? String ?? "dialog"
    let said = (opening["message"] as? String ?? "").debugDescription
    let given = kind == "prompt" && answer.accept ? " with \(text.debugDescription)" : ""
    dialogs.append("\(kind) \(said) — \(answer.accept ? "accepted" : "dismissed")\(given)")
  }

  func close() { socket.close() }

  /// One protocol command; what the browser reports in between is passed over.
  @discardableResult
  func send(_ method: String, _ params: [String: Any] = [:], timeout: TimeInterval = 10) throws -> [String: Any] {
    nextId += 1
    let id = nextId
    let body = try JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params])
    try socket.send(String(decoding: body, as: UTF8.self))
    let deadline = Date().addingTimeInterval(timeout)
    while let text = try socket.read(until: deadline) {
      guard let reply = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { continue }
      if reply["method"] as? String == "Page.javascriptDialogOpening" {
        try answerDialog(reply["params"] as? [String: Any] ?? [:])
      }
      guard reply["id"] as? Int == id else { continue }
      if let error = reply["error"] {
        throw SimdeckError("\(method): \((error as? [String: Any])?["message"] as? String ?? "\(error)")")
      }
      return reply["result"] as? [String: Any] ?? [:]
    }
    throw SimdeckError("the browser: \(method) got no answer in \(Int(timeout)) s")
  }

  /// What `Runtime.evaluate` answered: the value, or the page's error.
  static func value(of reply: [String: Any]) throws -> Any? {
    let result = reply["result"] as? [String: Any]
    if let thrown = reply["exceptionDetails"] as? [String: Any] {
      let exception = thrown["exception"] as? [String: Any]
      let said =
        (exception?["description"] as? String) ?? (exception?["value"]).map { "\($0)" }
        ?? (thrown["text"] as? String) ?? "an error"
      throw SimdeckError("in the page: \(said)")
    }
    return result?["value"] ?? result?["unserializableValue"]
  }

  func evaluate(_ expression: String) throws -> Any? {
    if held {
      throw SimdeckError(
        "the page does not answer — a dialog that opened between two commands holds it, and nothing answers that one: simdeck web open <url> loads the page anew")
    }
    return try ChromiumPage.value(
      of: send(
        "Runtime.evaluate",
        ["expression": expression, "awaitPromise": true, "returnByValue": true, "userGesture": true], timeout: 30))
  }

  func navigate(to url: String) throws {
    let reply = try send("Page.navigate", ["url": url], timeout: 30)
    if let refused = reply["errorText"] as? String, !refused.isEmpty {
      throw SimdeckError("\(url) did not load: \(refused)")
    }
    // A page a dialog held is let go by the navigation.
    held = false
  }

  func cookies() throws -> [PageCookie] {
    (try send("Network.getCookies")["cookies"] as? [[String: Any]] ?? []).map { cookie in
      PageCookie(
        name: cookie["name"] as? String ?? "", domain: cookie["domain"] as? String ?? "",
        path: cookie["path"] as? String ?? "/", secure: cookie["secure"] as? Bool == true)
    }
  }

  func delete(_ cookie: PageCookie) throws {
    try send("Network.deleteCookies", ["name": cookie.name, "domain": cookie.domain, "path": cookie.path])
  }

  /// A kept profile's cookie outlives the browser: one without an end goes when it quits.
  var lasting = false

  func setCookie(name: String, value: String, host: String, httpOnly: Bool, secure: Bool) throws {
    var cookie: [String: Any] = [
      "name": name, "value": value, "domain": host, "path": "/", "httpOnly": httpOnly, "secure": secure,
      "sameSite": "Lax",
    ]
    if lasting { cookie["expires"] = Date().addingTimeInterval(365 * 86400).timeIntervalSince1970 }
    let reply = try send("Network.setCookie", cookie)
    if reply["success"] as? Bool == false { throw SimdeckError("the browser refused the cookie \(name)") }
  }

  func snapshot() throws -> Data {
    let reply = try send("Page.captureScreenshot", ["format": "png"], timeout: 30)
    guard let png = (reply["data"] as? String).flatMap({ Data(base64Encoded: $0) }) else {
      throw SimdeckError("the browser returned no picture")
    }
    return png
  }

  /// The viewport made the size asked for: `--window-size` is the window's, and a shown
  /// window's bars — a headless one's too, on some versions — come out of it.
  func fit(_ window: Chromium.Window) throws {
    guard let inner = try evaluate("({ width: innerWidth, height: innerHeight })") as? [String: Any],
      let width = (inner["width"] as? NSNumber)?.intValue, let height = (inner["height"] as? NSNumber)?.intValue,
      width != window.width || height != window.height
    else { return }
    let found = try send("Browser.getWindowForTarget")
    guard let id = found["windowId"], let bounds = found["bounds"] as? [String: Any],
      let outerWidth = (bounds["width"] as? NSNumber)?.intValue, let outerHeight = (bounds["height"] as? NSNumber)?.intValue
    else { return }
    try send(
      "Browser.setWindowBounds",
      [
        "windowId": id,
        "bounds": ["width": outerWidth + window.width - width, "height": outerHeight + window.height - height],
      ])
  }

  // MARK: - Tabs

  func tabs() throws -> [Chromium.Tab] {
    (try send("Target.getTargets")["targetInfos"] as? [[String: Any]] ?? []).compactMap { info in
      guard info["type"] as? String == "page", let id = info["targetId"] as? String else { return nil }
      return Chromium.Tab(
        id: id, url: info["url"] as? String ?? "", title: info["title"] as? String ?? "",
        opener: (info["openerId"] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }
  }

  /// In front: a tab behind another is hidden, its frames paused.
  func activate(_ tab: String) throws { try send("Target.activateTarget", ["targetId": tab]) }

  func close(_ tab: String) throws { try send("Target.closeTarget", ["targetId": tab]) }

  // MARK: - The mouse

  func move(to point: CGPoint) throws {
    try send("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": point.x, "y": point.y])
  }

  func click(at point: CGPoint, modifiers: Int = 0, count: Int = 1) throws {
    try move(to: point)
    for press in 1...max(count, 1) {
      for (type, buttons) in [("mousePressed", 1), ("mouseReleased", 0)] {
        try send(
          "Input.dispatchMouseEvent",
          [
            "type": type, "x": point.x, "y": point.y, "button": "left", "buttons": buttons, "clickCount": press,
            "modifiers": modifiers,
          ])
      }
    }
  }
}
