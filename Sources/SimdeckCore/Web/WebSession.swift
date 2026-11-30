import Darwin
import Foundation

/// A Safari tab in a simulator (or an app's web view), driven through its DOM across many CLI calls: the session's
/// device and tab live in a state file per owner (`SIMDECK_OWNER`, else the Claude Code
/// session, else "local"), so two agents drive two simulators and never one tab.
public final class WebSession {
  public static let keys = ["Enter", "Escape", "Tab"]

  // A session file's mtime is its last command; one left this long was forgotten (an
  // agent that ended without `stop`) and gives its simulator up to whoever starts next.
  static let idle: TimeInterval = 15 * 60

  struct State: Codable {
    var udid: String
    var page: Int
    var holder: Int32?
    /// The app whose web view it is; nil for Safari.
    var app: WebInspector.App?
  }

  static var owner: String {
    let environment = ProcessInfo.processInfo.environment
    return environment["SIMDECK_OWNER"] ?? environment["CLAUDE_CODE_SESSION_ID"] ?? "local"
  }

  static var directory: URL {
    if let custom = ProcessInfo.processInfo.environment["SIMDECK_STATE_DIR"] {
      return URL(fileURLWithPath: custom)
    }
    return FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Caches/simdeck/web")
  }

  static let prefix = "session-"
  static var stateFile: URL { directory.appendingPathComponent("\(prefix)\(owner).json") }

  static func readState(_ file: URL = stateFile) -> State? {
    guard let data = try? Data(contentsOf: file) else { return nil }
    return try? JSONDecoder().decode(State.self, from: data)
  }

  static func writeState(_ state: State) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try JSONEncoder().encode(state).write(to: stateFile)
  }

  // MARK: - Devices

  /// The devices other owners hold: their session was used within `idle`.
  static func heldByOthers() -> [String: String] {
    var held: [String: String] = [:]
    let manager = FileManager.default
    guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { return held }
    for name in names where name.hasPrefix(prefix) && name != stateFile.lastPathComponent {
      let file = directory.appendingPathComponent(name)
      let modified = (try? manager.attributesOfItem(atPath: file.path)[.modificationDate] as? Date) ?? .distantPast
      guard let state = readState(file), Date().timeIntervalSince(modified) < idle else {
        try? manager.removeItem(at: file)
        continue
      }
      held[state.udid] = String(name.dropFirst(prefix.count).dropLast(".json".count))
    }
    return held
  }

  /// A booted simulator nobody else drives — the one this owner already holds first.
  static func freeDevice(_ pick: String?) throws -> Simulator {
    let all = try Simulator.all()
    let booted = all.filter { simulator in
      simulator.isBooted
        && (pick.map {
          simulator.udid.caseInsensitiveCompare($0) == .orderedSame
            || simulator.name.localizedCaseInsensitiveContains($0)
        } ?? true)
    }
    if booted.isEmpty { throw SimdeckError("no booted simulator\(pick.map { " like \($0)" } ?? "")") }
    let held = heldByOthers()
    let own = readState()?.udid
    let free = booted.filter { held[$0.udid] == nil }
    guard let device = free.first(where: { $0.udid == own }) ?? free.first else {
      let spare = all.first { !$0.isBooted && $0.runtime.hasPrefix("iOS") }
      let hint = spare.map { " — boot another: xcrun simctl boot \($0.udid)  # \($0.name)" } ?? ""
      throw SimdeckError(
        "every booted simulator is driven by another session (\(held.values.joined(separator: ", ")))\(hint)")
    }
    return device
  }

  // MARK: - The holder

  // A webinspectord left without a client stops, and launchd starts it again 10 s after its
  // last start at the soonest: a session keeps one connection open in a process of its own.
  static func spawnHolder(_ udid: String) throws -> Int32 {
    guard let executable = Bundle.main.executablePath else { throw SimdeckError("no path to simdeck") }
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
    let arguments = [executable, "web", "hold", udid, stateFile.path, String(Int(idle))]
    var argv: [UnsafeMutablePointer<CChar>?] = arguments.map { (text: String) in strdup(text) } + [nil]
    defer { argv.forEach { free($0) } }
    var pid: pid_t = 0
    let result = posix_spawn(&pid, executable, &actions, &attributes, &argv, environ)
    if result != 0 { throw SimdeckError("the session's holder did not start (\(result))") }
    return pid
  }

  static func alive(_ pid: Int32?) -> Bool { pid.map { kill($0, 0) == 0 } ?? false }

  static func release(_ pid: Int32?) { if let pid, alive(pid) { kill(pid, SIGTERM) } }

  /// The holder itself: one connection, kept while the session file names this process
  /// and is in use; `start` writes the file once it has its tab.
  public static func hold(udid: String, stateFile: String, idle: TimeInterval) -> Never {
    let started = Date()
    let pid = getpid()
    func wanted() -> Bool {
      let file = URL(fileURLWithPath: stateFile)
      guard let state = readState(file) else { return Date().timeIntervalSince(started) < 60 }
      let modified =
        (try? FileManager.default.attributesOfItem(atPath: stateFile)[.modificationDate] as? Date)
        ?? .distantPast
      return state.holder == pid && Date().timeIntervalSince(modified) < idle
    }
    do {
      let socket = try UnixSocket(path: WebInspector.socketPath(udid))
      try socket.write(
        WebInspector.frame("_rpc_reportIdentifier:", ["WIRConnectionIdentifierKey": UUID().uuidString]))
      while wanted() {
        _ = try socket.readFrame(until: Date().addingTimeInterval(2))
      }
    } catch {}
    exit(0)
  }

  // MARK: - Starting and ending

  let inspector: WebInspector
  let udid: String

  init(inspector: WebInspector, udid: String) {
    self.inspector = inspector
    self.udid = udid
  }

  /// A tab to drive, always the one on screen: whichever Safari shows, sent to `url`; a
  /// tab is opened only when none is shown — a tab cannot be closed from the inspector, so
  /// one per check would pile up. `fresh` clears cookies and the origin's storage.
  ///
  /// With `app`, the web view that app shows: one it has or shows within a few seconds.
  public static func start(url: String?, device pick: String?, fresh: Bool, app bundle: String? = nil) throws -> (
    reused: Bool, udid: String
  ) {
    let udid = try freeDevice(pick).udid
    let app = try bundle.map { try WebInspector.App.launch($0, on: udid) }
    release(readState()?.holder)
    try? FileManager.default.removeItem(at: stateFile)
    let holder = try spawnHolder(udid)
    var kept = false
    defer { if !kept { release(holder) } }
    let inspector = try WebInspector.connect(udid, app: app)
    let tabs = try inspector.pages()
    if app == nil { _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "launch", udid, WebInspector.safariBundle]) }
    var page = try app == nil ? tabInFront(inspector, tabs) : webViewInFront(inspector)
    let reused = page != nil
    if page == nil {
      if let app {
        throw SimdeckError("\(app.bundle) shows no inspectable web view (isInspectable = true, on screen)")
      }
      guard let url else { throw SimdeckError("no Safari tab is on screen — start with a URL") }
      let before = Set(tabs.map(\.id))
      try Shell.run("/usr/bin/xcrun", ["simctl", "openurl", udid, url])
      let opened = try openedTab(inspector, before: before, url: url)
      try inspector.attach(opened)
      page = opened
    }
    try writeState(State(udid: udid, page: page!, holder: holder, app: app))
    kept = true
    let session = WebSession(inspector: inspector, udid: udid)
    if reused, let url {
      try session.navigate("location.assign(\(jsonString(url)))", url: url)
    } else {
      try session.navigated(blank: app != nil)
    }
    if !session.inFront(within: 3) {
      throw SimdeckError(app == nil
          ? "the session's tab is not on screen (Safari in the background, another tab in front?)"
          : "the session's web view is not on screen (the app in the background?)")
    }
    if fresh { try session.clearProfile() }
    return (reused, udid)
  }

  /// The session's tab, attached; the holder brought back if it ended.
  public static func current() throws -> WebSession {
    guard var state = readState() else {
      throw SimdeckError(
        "no web session — none started, or given up after \(Int(idle / 60)) min idle: simdeck web start <url>")
    }
    if !alive(state.holder) {
      state.holder = try spawnHolder(state.udid)
      try writeState(state)
    }
    try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: stateFile.path)
    let inspector = try WebInspector.connect(state.udid, app: state.app)
    try inspector.attach(state.page)
    return WebSession(inspector: inspector, udid: state.udid)
  }

  /// Only this owner's session: another's check goes on.
  public static func stop() {
    release(readState()?.holder)
    try? FileManager.default.removeItem(at: stateFile)
  }

  // Safari just launched comes to the front a moment later, every tab hidden until then.
  private static func tabInFront(_ inspector: WebInspector, _ tabs: [WebPage], within seconds: TimeInterval = 3) -> Int? {
    let deadline = Date().addingTimeInterval(seconds)
    repeat {
      for tab in tabs.sorted(by: { $0.id > $1.id }) {
        guard (try? inspector.attach(tab.id)) != nil else { continue }
        if WebSession(inspector: inspector, udid: "").inFront() { return tab.id }
      }
      Thread.sleep(forTimeInterval: 0.3)
    } while Date() < deadline
    return nil
  }

  // An app's screen with the web view may come a moment after its launch.
  private static func webViewInFront(_ inspector: WebInspector) throws -> Int? {
    let deadline = Date().addingTimeInterval(8)
    repeat {
      if let page = tabInFront(inspector, try inspector.pages(), within: 0) { return page }
      Thread.sleep(forTimeInterval: 0.3)
    } while Date() < deadline
    return nil
  }

  /// The tab a `simctl openurl` opened: a new one, else the newest on that origin.
  private static func openedTab(_ inspector: WebInspector, before: Set<Int>, url: String) throws -> Int {
    var latest: [WebPage] = []
    for _ in 0..<60 {
      latest = try inspector.pages()
      if let fresh = latest.first(where: { !before.contains($0.id) }) { return fresh.id }
      Thread.sleep(forTimeInterval: 0.25)
    }
    let origin = URL(string: url).flatMap { u in u.host.map { "\(u.scheme ?? "http")://\($0)" } } ?? url
    guard let same = latest.filter({ $0.url.hasPrefix(origin) }).max(by: { $0.id < $1.id }) else {
      throw SimdeckError("Safari opened no tab for \(url)")
    }
    return same.id
  }

  // MARK: - The page

  /// An expression's value in the page; a promise is awaited.
  public func evaluate(_ expression: String) throws -> Any? {
    let reply = try inspector.send("Runtime.evaluate", ["expression": expression, "emulateUserGesture": true])
    let result = reply["result"] as? [String: Any]
    if reply["wasThrown"] as? Bool == true { throw SimdeckError("in the page: \(describe(result))") }
    guard let result else { return nil }
    if let objectId = result["objectId"] {
      if result["className"] as? String == "Promise" {
        let settled = try inspector.send(
          "Runtime.awaitPromise", ["promiseObjectId": objectId, "returnByValue": true], timeout: 30)
        if settled["wasThrown"] as? Bool == true {
          throw SimdeckError("in the page: \(describe(settled["result"] as? [String: Any]))")
        }
        return (settled["result"] as? [String: Any])?["value"]
      }
      let plain = try inspector.send(
        "Runtime.callFunctionOn",
        ["objectId": objectId, "functionDeclaration": "function () { return this }", "returnByValue": true])
      return (plain["result"] as? [String: Any])?["value"]
    }
    return result["value"]
  }

  private func describe(_ result: [String: Any]?) -> String {
    (result?["description"] as? String) ?? (result?["value"]).map { "\($0)" } ?? "an error"
  }

  /// A function body over the prelude, called with `arguments`.
  func script(_ body: String, _ arguments: [Any] = []) throws -> Any? {
    let list = String(decoding: try JSONSerialization.data(withJSONObject: arguments), as: UTF8.self)
    return try evaluate("(function () { \(PageScripts.prelude)\n\(body)\n}).apply(null, \(list))")
  }

  // A navigation is done when the document that marked itself is gone and the new one has
  // loaded; a same-document one (a hash) keeps the mark and is done once the address is
  // the one asked for.
  static let mark = "__simdeckNavigating"

  func navigated(url: String? = nil, blank: Bool = false, seconds: TimeInterval = 30) throws {
    let started = Date()
    while Date().timeIntervalSince(started) < seconds {
      Thread.sleep(forTimeInterval: 0.15)
      guard
        let now = (try? evaluate(
          "({ marked: window.\(WebSession.mark) === true, ready: document.readyState, href: location.href })"))
          as? [String: Any],
        now["ready"] as? String == "complete"
      else { continue }
      // A tab `simctl openurl` just made is a complete about:blank for a moment; a web view
      // given its HTML as a string stays one.
      if !blank, now["href"] as? String == "about:blank" { continue }
      if now["marked"] as? Bool != true { return }
      if let url, now["href"] as? String == url, Date().timeIntervalSince(started) > 1.5 { return }
    }
    throw SimdeckError("the page did not finish loading in \(Int(seconds)) s")
  }

  // Through the page, after the evaluation has answered: an iOS tab's target has no
  // Page.navigate, and a document that unloads mid-evaluation never replies.
  func navigate(_ action: String, url: String? = nil) throws {
    _ = try evaluate("window.\(WebSession.mark) = true; setTimeout(() => { \(action) }, 0)")
    try navigated(url: url)
  }

  /// Only the tab on screen runs: a background one is `hidden`, its animation frames paused.
  func inFront() -> Bool { (try? evaluate("document.visibilityState")) as? String == "visible" }

  func inFront(within seconds: TimeInterval) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while !inFront() {
      if Date() > deadline { return false }
      Thread.sleep(forTimeInterval: 0.2)
    }
    return true
  }

  func clearProfile() throws {
    let cookies = try inspector.send("Page.getCookies")["cookies"] as? [[String: Any]] ?? []
    for cookie in cookies {
      let domain = (cookie["domain"] as? String ?? "").replacingOccurrences(
        of: "^\\.", with: "", options: .regularExpression)
      let scheme = cookie["secure"] as? Bool == true ? "https" : "http"
      let url = "\(scheme)://\(domain)\(cookie["path"] as? String ?? "/")"
      _ = try inspector.send("Page.deleteCookie", ["cookieName": cookie["name"] ?? "", "url": url])
    }
    _ = try evaluate(PageScripts.clear)
    try navigate("location.reload()")
  }

  public func url() throws -> String { "\(try script("return location.href") ?? "")" }

  /// A URL, or a path on the session's current origin.
  public func open(_ target: String) throws -> String {
    let url = target.hasPrefix("/") ? URL(string: target, relativeTo: URL(string: try url()))?.absoluteString ?? target : target
    try navigate("location.assign(\(WebSession.jsonString(url)))", url: url)
    return url
  }

  private func still(_ seconds: TimeInterval = 2) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline, (try? script("return \(PageScripts.moving)")) as? Bool == true {
      Thread.sleep(forTimeInterval: 0.05)
    }
  }

  private func missing(_ target: String) -> SimdeckError {
    SimdeckError("no visible element \(target.debugDescription)\(inFront() ? "" : " — the tab is in the background (paused): start again")")
  }

  /// Scrolled into view and clicked — what a tap fires, through the DOM.
  public func tap(_ target: String, nth: Int = 0) throws {
    still()
    if try script(PageScripts.tap, [target, nth]) as? Bool != true { throw missing(target) }
  }

  /// A real touch on the element, not its `click()`: what covers it, its size under a
  /// finger and the keyboard over it count as they do for a person. The page's coordinates
  /// become the screen's through a layer laid over the viewport for a moment, whose frame
  /// the accessibility hit test reports in screen points.
  public func touch(_ target: String, nth: Int = 0, hold: TimeInterval = 0.05) throws -> CGPoint {
    still()
    let probe = "simdeck-probe-\(UUID().uuidString)"
    guard let page = try script(PageScripts.touchProbe, [target, nth, probe]) as? [String: Any],
      let x = (page["x"] as? NSNumber)?.doubleValue, let y = (page["y"] as? NSNumber)?.doubleValue,
      let width = (page["width"] as? NSNumber)?.doubleValue, width > 0
    else { throw missing(target) }
    defer { _ = try? script(PageScripts.removeProbe, [probe]) }
    let simulator = try Simulator.find(udid)
    let screen = try simulator.uprightScreen()
    var layer: Element?
    for point in [
      CGPoint(x: screen.width / 2, y: screen.height / 2),
      CGPoint(x: screen.width / 2, y: screen.height / 3),
      CGPoint(x: screen.width / 2, y: screen.height * 2 / 3),
    ] {
      if let hit = try? Accessibility.element(at: point, in: simulator), hit.label == probe {
        layer = hit
        break
      }
    }
    guard let layer else { throw SimdeckError("the page's viewport was not found on screen") }
    _ = try? script(PageScripts.removeProbe, [probe])
    let scale = layer.frame.width / width
    let point = CGPoint(x: layer.frame.x + x * scale, y: layer.frame.y + y * scale)
    try Input.for(simulator).tap(point, hold: hold)
    return point
  }

  /// Typed after what the field holds; the value read back.
  public func type(_ target: String, _ text: String) throws -> String {
    still()
    guard let value = try script(PageScripts.type, [target, text]) as? String else { throw missing(target) }
    return value
  }

  /// keydown then keyup on the focused element.
  public func key(_ name: String) throws {
    guard let known = WebSession.keys.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
      throw SimdeckError("key \(WebSession.keys.joined(separator: "|"))")
    }
    _ = try script(PageScripts.key, [known])
  }

  public func text(_ target: String, nth: Int = 0) throws -> String {
    guard let value = try script(PageScripts.text, [target, nth]) as? String else { throw missing(target) }
    return value
  }

  public func texts(_ target: String) throws -> [String] {
    (try script(PageScripts.texts, [target]) as? [Any] ?? []).map { "\($0)" }
  }

  public struct Node: Codable {
    public let depth: Int
    public let role: String
    public let target: String?
    public let nth: Int
    public let text: String
    public let value: String?
    public let states: [String]
  }

  /// What a person could reach on the page: controls, headings, images, test ids and texts.
  public func tree() throws -> [Node] {
    still()
    let value = try script(PageScripts.tree) ?? []
    return try JSONDecoder().decode([Node].self, from: JSONSerialization.data(withJSONObject: value))
  }

  public func count(_ target: String) throws -> Int {
    (try script(PageScripts.count, [target]) as? NSNumber)?.intValue ?? 0
  }

  // A poll survives a navigation in the middle: the page answers again once the new
  // document is up.
  public func wait(_ target: String, seconds: TimeInterval = 10) throws {
    let deadline = Date().addingTimeInterval(seconds)
    while ((try? count(target)) ?? 0) == 0 {
      if Date() > deadline {
        throw SimdeckError("no visible \(target.debugDescription) after \(Int(seconds)) s\(inFront() ? "" : " — the tab is in the background (paused)")")
      }
      Thread.sleep(forTimeInterval: 0.25)
    }
  }

  public func gone(_ target: String, seconds: TimeInterval = 10) throws {
    let deadline = Date().addingTimeInterval(seconds)
    while (try? count(target)) != 0 {
      if Date() > deadline {
        throw SimdeckError("\(target.debugDescription) still visible after \(Int(seconds)) s")
      }
      Thread.sleep(forTimeInterval: 0.25)
    }
  }

  /// A cookie for the page's host, then a reload — a session cookie put in place of a
  /// sign-in.
  public func setCookie(name: String, value: String, httpOnly: Bool, secure: Bool) throws {
    guard let host = URL(string: try url())?.host else { throw SimdeckError("the page has no host") }
    _ = try inspector.send(
      "Page.setCookie",
      [
        "cookie": [
          "name": name, "value": value, "domain": host, "path": "/", "expires": 0, "session": true,
          "httpOnly": httpOnly, "secure": secure, "sameSite": "Lax",
        ]
      ])
    try navigate("location.reload()")
  }

  /// The tab's viewport as WebKit renders it — the layout viewport: with the keyboard up,
  /// its lower part is what is under the keyboard.
  public func shot(to path: String, maxPixels: Int?) throws -> String {
    let size = try evaluate("({ width: innerWidth, height: innerHeight })") as? [String: Any] ?? [:]
    let reply = try inspector.send(
      "Page.snapshotRect",
      [
        "x": 0, "y": 0, "width": size["width"] ?? 0, "height": size["height"] ?? 0,
        "coordinateSystem": "Viewport",
      ])
    let dataURL = reply["dataURL"] as? String ?? ""
    guard let comma = dataURL.firstIndex(of: ","), let png = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]))
    else { throw SimdeckError("WebKit returned no picture") }
    let file = URL(fileURLWithPath: path).standardizedFileURL
    try png.write(to: file)
    if let maxPixels {
      try Shell.run("/usr/bin/sips", ["-Z", String(maxPixels), file.path, "--out", file.path])
    }
    return file.path
  }

  static func jsonString(_ text: String) -> String {
    String(decoding: (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8), as: UTF8.self)
      .dropFirst().dropLast().description
  }
}
