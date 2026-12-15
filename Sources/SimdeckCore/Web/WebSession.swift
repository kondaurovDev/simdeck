import Darwin
import Foundation
import ImageIO

/// A page driven through its DOM across many CLI calls — a Safari tab in a simulator, an
/// app's web view there, or a tab of a desktop Chromium browser: where it is lives in a state
/// file per owner (`SIMDECK_OWNER`, else the Claude Code session, else "local"), so two agents
/// drive two simulators, or two browsers, and never one tab.
public final class WebSession {
  public static let keys = ["Enter", "Escape", "Tab"]

  // A session file's mtime is its last command; one left this long was forgotten (an
  // agent that ended without `stop`) and gives its simulator up to whoever starts next.
  static let idle: TimeInterval = 15 * 60

  struct State: Codable {
    enum Browser: Codable {
      /// A tab of the simulator's Safari, or a web view of `app`.
      case simulator(udid: String, page: Int, app: WebInspector.App?)
      case chromium(running: Chromium.Running)
    }

    var browser: Browser
    /// The process that keeps the session: a simulator's inspector connection, a browser's
    /// idle watch.
    var holder: Int32?
    /// The process the session was started for (`--while`): the session ends with it.
    var tenant: Int32?

    func abandoned(since modified: Date) -> Bool {
      if let tenant, !WebSession.alive(tenant) { return true }
      return Date().timeIntervalSince(modified) >= WebSession.idle
    }

    var udid: String? {
      if case .simulator(let udid, _, _) = browser { return udid }
      return nil
    }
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
  static var profile: URL { directory.appendingPathComponent("chromium-\(owner)") }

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
      // A browser's file is its watch's to remove, with the browser.
      guard let state = readState(file), let udid = state.udid else { continue }
      if state.abandoned(since: modified) {
        try? manager.removeItem(at: file)
        continue
      }
      held[udid] = String(name.dropFirst(prefix.count).dropLast(".json".count))
    }
    return held
  }

  /// One start picks its simulator at a time: two at once would find the same one free.
  static func oneAtATime<Result>(_ body: () throws -> Result) throws -> Result {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let lock = Darwin.open(directory.appendingPathComponent("start.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard lock >= 0, flock(lock, LOCK_EX) == 0 else { throw SimdeckError("cannot lock \(directory.path)") }
    defer { close(lock) }
    return try body()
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
    try spawnSelf(["web", "hold", udid, stateFile.path, String(Int(idle))])
  }

  private static func spawnSelf(_ arguments: [String]) throws -> Int32 {
    guard let executable = Bundle.main.executablePath else { throw SimdeckError("no path to simdeck") }
    return try Detached.spawn([executable] + arguments)
  }

  static func alive(_ pid: Int32?) -> Bool { pid.map { kill($0, 0) == 0 } ?? false }

  static func release(_ pid: Int32?) { if let pid, alive(pid) { kill(pid, SIGTERM) } }

  /// The holder itself: one connection, kept while the session file names this process
  /// and is in use; `start` writes the file once it has its tab.
  public static func hold(udid: String, stateFile: String, idle: TimeInterval) -> Never {
    let started = Date()
    let pid = getpid()
    let file = URL(fileURLWithPath: stateFile)
    var abandoned = false
    // A lost connection ends the holder alone: the session's next command starts another.
    // A session left by its script or idle too long ends with it, its file too.
    func wanted() -> Bool {
      guard let state = readState(file) else { return Date().timeIntervalSince(started) < 60 }
      let modified =
        (try? FileManager.default.attributesOfItem(atPath: stateFile)[.modificationDate] as? Date)
        ?? .distantPast
      guard state.holder == pid else { return false }
      abandoned = state.abandoned(since: modified)
      return !abandoned
    }
    do {
      let socket = try UnixSocket(path: WebInspector.socketPath(udid))
      try socket.write(
        WebInspector.frame("_rpc_reportIdentifier:", ["WIRConnectionIdentifierKey": UUID().uuidString]))
      while wanted() {
        _ = try socket.readFrame(until: Date().addingTimeInterval(2))
      }
    } catch {}
    if abandoned { try? FileManager.default.removeItem(at: file) }
    exit(0)
  }

  /// A browser's idle watch: the browser and its profile go once the session is left `idle`
  /// long, or the browser has quit. A session stopped or started anew is cleaned by that call.
  public static func watch(stateFile: String, idle: TimeInterval) -> Never {
    let pid = getpid()
    let file = URL(fileURLWithPath: stateFile)
    while true {
      Thread.sleep(forTimeInterval: 2)
      guard let state = readState(file), state.holder == pid, case .chromium(let running) = state.browser else {
        exit(0)
      }
      let modified =
        (try? FileManager.default.attributesOfItem(atPath: stateFile)[.modificationDate] as? Date)
        ?? .distantPast
      if Chromium.alive(running.pid), !state.abandoned(since: modified) { continue }
      Chromium.end(running)
      try? FileManager.default.removeItem(at: file)
      exit(0)
    }
  }

  // MARK: - Starting and ending

  let page: PageChannel
  /// The simulator the page is in; nil in a desktop browser.
  let udid: String?

  init(page: PageChannel, udid: String?) {
    self.page = page
    self.udid = udid
  }

  /// A tab to drive, always the one on screen: whichever Safari shows, sent to `url`; a
  /// tab is opened only when none is shown — a tab cannot be closed from the inspector, so
  /// one per check would pile up. `fresh` clears cookies and the origin's storage.
  ///
  /// With `app`, the web view that app shows: one it has or shows within a few seconds.
  public static func start(url: String?, device pick: String?, fresh: Bool, app bundle: String? = nil, tenant: Int32? = nil)
    throws -> (reused: Bool, udid: String)
  {
    let (udid, app, inspector, reused) = try oneAtATime { () -> (String, WebInspector.App?, WebInspector, Bool) in
      let udid = try freeDevice(pick).udid
      let app = try bundle.map { try WebInspector.App.launch($0, on: udid) }
      stop()
      // Safari up before the inspector is asked for it: on a simulator just booted its first
      // launch outlasted the wait, and each failed try restarts webinspectord (2026-12-15).
      if app == nil { _ = try? Shell.run("/usr/bin/xcrun", ["simctl", "launch", udid, WebInspector.safariBundle]) }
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
      try writeState(State(browser: .simulator(udid: udid, page: page!, app: app), holder: holder, tenant: tenant))
      kept = true
      return (udid, app, inspector, reused)
    }
    let session = WebSession(page: inspector, udid: udid)
    if reused, let url {
      try session.go(url)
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

  /// How a desktop browser is asked for: nil keeps what the running one has.
  public struct BrowserOptions {
    public var window: Chromium.Window?
    public var shown = false
    public var dark = false
    /// A profile kept between sessions, by name; nil is an empty one of the session's own.
    public var profile: String?

    public init(window: Chromium.Window? = nil, shown: Bool = false, dark: Bool = false, profile: String? = nil) {
      self.window = window
      self.shown = shown
      self.dark = dark
      self.profile = profile
    }
  }

  /// The other owners' live browser on a kept profile: two browsers cannot share one.
  static func holder(ofProfile name: String) -> String? {
    let manager = FileManager.default
    for file in (try? manager.contentsOfDirectory(atPath: directory.path)) ?? []
    where file.hasPrefix(prefix) && file != stateFile.lastPathComponent {
      guard case .chromium(let running) = readState(directory.appendingPathComponent(file))?.browser,
        running.kept == name, Chromium.alive(running.pid)
      else { continue }
      return String(file.dropFirst(prefix.count).dropLast(".json".count))
    }
    return nil
  }

  /// A kept profile's folder removed; not one a browser has open.
  public static func removeProfile(_ name: String) throws {
    let folder = try Chromium.keptProfile(name)
    guard FileManager.default.fileExists(atPath: folder.path) else { throw SimdeckError("no profile \(name)") }
    if case .chromium(let running) = readState()?.browser, running.kept == name, Chromium.alive(running.pid) {
      throw SimdeckError("the profile \(name) is open in this session — simdeck web stop first")
    }
    if let other = holder(ofProfile: name) { throw SimdeckError("the profile \(name) is open in the session \(other)") }
    try FileManager.default.removeItem(at: folder)
  }

  /// A desktop Chromium browser of this owner's own — no window unless shown — sent to
  /// `url`. The one the owner already runs is kept when it is the same browser, window,
  /// colours and profile, its cookies with it; a new one starts with an empty profile, or
  /// with the kept one named.
  public static func start(url: String?, browser pick: String, options: BrowserOptions, fresh: Bool, tenant: Int32? = nil)
    throws -> (reused: Bool, browser: String, window: Chromium.Window)
  {
    let executable = try Chromium.executable(pick)
    let running: Chromium.Running
    var watcher: Int32?
    var reused = false
    if let state = readState(), case .chromium(let kept) = state.browser, Chromium.alive(kept.pid),
      kept.executable == executable, kept.shown == options.shown, options.window == nil || options.window == kept.window,
      (kept.dark ?? false) == options.dark, kept.kept == options.profile
    {
      running = kept
      watcher = alive(state.holder) ? state.holder : nil
      reused = true
    } else {
      guard url != nil else { throw SimdeckError("a browser starts at a URL: simdeck web start <url> --browser \(pick)") }
      let folder = try options.profile.map(Chromium.keptProfile) ?? profile
      if let name = options.profile, let other = holder(ofProfile: name) {
        throw SimdeckError("the profile \(name) is open in the session \(other): one browser a profile")
      }
      stop()
      running = try Chromium.launch(
        executable: executable, profile: folder, window: options.window ?? .standard, shown: options.shown,
        dark: options.dark, kept: options.profile)
    }
    do {
      if watcher == nil { watcher = try spawnSelf(["web", "watch", stateFile.path, String(Int(idle))]) }
      try writeState(State(browser: .chromium(running: running), holder: watcher, tenant: tenant))
      let page = try ChromiumPage(running)
      if !reused { try page.fit(running.window) }
      let session = WebSession(page: page, udid: nil)
      if let url { try session.go(url) }
      // A browser just started on a profile of its own has nothing to clear.
      if fresh, reused || running.kept != nil { try session.clearProfile() }
    } catch {
      if !reused {
        release(watcher)
        Chromium.end(running)
        try? FileManager.default.removeItem(at: stateFile)
      }
      throw error
    }
    return (reused, running.name, running.window)
  }

  /// The session's page, attached; the process that keeps it brought back if it ended.
  public static func current() throws -> WebSession {
    guard var state = readState() else {
      throw SimdeckError(
        "no web session — none started, or given up after \(Int(idle / 60)) min idle: simdeck web start <url>")
    }
    switch state.browser {
    case .simulator(let udid, let page, let app):
      if !alive(state.holder) {
        state.holder = try spawnHolder(udid)
        try writeState(state)
      }
      try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: stateFile.path)
      let inspector = try WebInspector.connect(udid, app: app)
      try inspector.attach(page)
      return WebSession(page: inspector, udid: udid)
    case .chromium(let running):
      guard Chromium.alive(running.pid) else {
        stop()
        throw SimdeckError("\(running.name) has quit — simdeck web start <url> --browser …")
      }
      if !alive(state.holder) {
        state.holder = try spawnSelf(["web", "watch", stateFile.path, String(Int(idle))])
        try writeState(state)
      }
      try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: stateFile.path)
      return WebSession(page: try ChromiumPage(running), udid: nil)
    }
  }

  /// Only this owner's session: another's check goes on. A desktop browser quits, its
  /// profile removed.
  public static func stop() {
    let state = readState()
    release(state?.holder)
    if case .chromium(let running) = state?.browser { Chromium.end(running) }
    try? FileManager.default.removeItem(at: stateFile)
  }

  // Safari just launched comes to the front a moment later, every tab hidden until then.
  private static func tabInFront(_ inspector: WebInspector, _ tabs: [WebPage], within seconds: TimeInterval = 3) -> Int? {
    let deadline = Date().addingTimeInterval(seconds)
    repeat {
      for tab in tabs.sorted(by: { $0.id > $1.id }) {
        guard (try? inspector.attach(tab.id)) != nil else { continue }
        if WebSession(page: inspector, udid: nil).inFront() { return tab.id }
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
  public func evaluate(_ expression: String) throws -> Any? { try page.evaluate(expression) }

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
    // Chromium's own page for an address that did not answer.
    if let url, (try? self.url())?.hasPrefix("chrome-error://") == true { throw SimdeckError("\(url) did not load") }
  }

  /// To an address — by the protocol in a desktop browser, where a blank page may not send
  /// itself to a file and a refused address is named; through `location` in the simulator.
  func go(_ url: String) throws {
    guard let browser = page as? ChromiumPage else {
      return try navigate("location.assign(\(WebSession.jsonString(url)))", url: url)
    }
    // A page held by a dialog takes no script, and still goes where it is sent.
    _ = try? evaluate("window.\(WebSession.mark) = true")
    try browser.navigate(to: url)
    try navigated(url: url)
  }

  // MARK: - A desktop browser's tabs and dialogs

  private func browser(_ what: String) throws -> ChromiumPage {
    guard let browser = page as? ChromiumPage else {
      throw SimdeckError("\(what) a desktop browser's (simdeck web start <url> --browser chrome)")
    }
    return browser
  }

  /// How the dialogs a command raises are answered: `accept` unless told, `dismiss`, or
  /// the text a `prompt` is given. In the simulator a dialog is Safari's own.
  public func answerDialogs(_ word: String?) throws {
    guard let word else { return }
    try browser("--dialog is").answer = ChromiumPage.Answer(word)
  }

  /// The dialogs this command's page raised, each with its answer.
  public var dialogs: [String] { (page as? ChromiumPage)?.dialogs ?? [] }

  /// The browser's tabs in the order the session met them, and which one it drives.
  public func tabs() throws -> (all: [Chromium.Tab], current: String) {
    let listed = try browser("tabs are").tabs()
    guard var state = WebSession.readState(), case .chromium(var running) = state.browser else {
      throw SimdeckError("no web session")
    }
    let all = Chromium.ordered(listed, known: running.tabs ?? [running.target])
    if running.tabs != all.map(\.id) {
      running.tabs = all.map(\.id)
      state.browser = .chromium(running: running)
      try WebSession.writeState(state)
    }
    return (all, running.target)
  }

  /// The session moved to another tab — by its number in `tabs`, or a part of its address
  /// or title — and that tab brought to the front.
  public func switchTab(_ pick: String) throws -> Chromium.Tab {
    let (all, _) = try tabs()
    let tab: Chromium.Tab
    if let number = Int(pick) {
      guard all.indices.contains(number - 1) else { throw SimdeckError("no tab \(number) — simdeck web tabs") }
      tab = all[number - 1]
    } else {
      let found = all.filter { $0.url.localizedCaseInsensitiveContains(pick) || $0.title.localizedCaseInsensitiveContains(pick) }
      guard let only = found.first, found.count == 1 else {
        throw SimdeckError("\(found.isEmpty ? "no tab" : "\(found.count) tabs") like \(pick.debugDescription) — simdeck web tabs")
      }
      tab = only
    }
    try move(to: tab.id)
    return tab
  }

  /// The session's tab closed, and the session back on the tab that opened it — else the
  /// oldest left.
  public func closeTab() throws -> Chromium.Tab {
    let (all, current) = try tabs()
    let rest = all.filter { $0.id != current }
    let opener = all.first { $0.id == current }?.opener
    guard let next = rest.first(where: { $0.id == opener }) ?? rest.first else {
      throw SimdeckError("the session's tab is the browser's only one — simdeck web stop ends it")
    }
    try move(to: next.id)
    try browser("tabs are").close(current)
    return next
  }

  private func move(to tab: String) throws {
    guard var state = WebSession.readState(), case .chromium(var running) = state.browser else {
      throw SimdeckError("no web session")
    }
    try browser("tabs are").activate(tab)
    running.target = tab
    state.browser = .chromium(running: running)
    try WebSession.writeState(state)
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
    for cookie in try page.cookies() { try page.delete(cookie) }
    _ = try evaluate(PageScripts.clear)
    try navigate("location.reload()")
  }

  public func url() throws -> String { "\(try script("return location.href") ?? "")" }

  /// A URL, or a path on the session's current origin.
  public func open(_ target: String) throws -> String {
    let url = target.hasPrefix("/") ? URL(string: target, relativeTo: URL(string: try url()))?.absoluteString ?? target : target
    try go(url)
    return url
  }

  private func still(_ seconds: TimeInterval = 2) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline, (try? script("return \(PageScripts.moving)")) as? Bool == true {
      Thread.sleep(forTimeInterval: 0.05)
    }
  }

  private var behind: String {
    page is ChromiumPage
      ? " — the session's tab is behind another (paused): simdeck web tabs"
      : " — the tab is in the background (paused): start again"
  }

  private func missing(_ target: String) -> SimdeckError {
    SimdeckError("no visible element \(target.debugDescription)\(inFront() ? "" : behind)")
  }

  /// Scrolled into view and clicked — what a tap fires, through the DOM.
  public func tap(_ target: String, nth: Int = 0) throws {
    still()
    if try script(PageScripts.tap, [target, nth]) as? Bool != true { throw missing(target) }
  }

  /// Where a real touch on the element lands, for the simulator's touch — not the element's
  /// `click()`: what covers it, its size under a finger and the keyboard over it count as
  /// they do for a person. The page's coordinates become the screen's through a layer laid
  /// over the viewport, which stays until `removeProbe`: the accessibility hit test reports
  /// its frame in screen points.
  public struct Probe {
    public let udid: String
    public let label: String
    /// The element's centre and the viewport's width, in the page's pixels.
    public let x, y, width: Double

    public init(udid: String, label: String, x: Double, y: Double, width: Double) {
      self.udid = udid
      self.label = label
      self.x = x
      self.y = y
      self.width = width
    }
  }

  public func probe(_ target: String, nth: Int = 0) throws -> Probe {
    guard let udid else {
      throw SimdeckError("a touch needs the simulator — a desktop browser takes the mouse: simdeck web click <target>")
    }
    still()
    let label = "simdeck-probe-\(UUID().uuidString)"
    guard let page = try script(PageScripts.touchProbe, [target, nth, label]) as? [String: Any],
      let x = (page["x"] as? NSNumber)?.doubleValue, let y = (page["y"] as? NSNumber)?.doubleValue,
      let width = (page["width"] as? NSNumber)?.doubleValue, width > 0
    else { throw missing(target) }
    return Probe(udid: udid, label: label, x: x, y: y, width: width)
  }

  public func removeProbe(_ probe: Probe) { _ = try? script(PageScripts.removeProbe, [probe.label]) }

  /// The screen point of a page point, by the probe's layer on screen.
  public static func screenPoint(of probe: Probe, on simulator: Simulator) throws -> CGPoint {
    let screen = try simulator.uprightScreen()
    for point in [
      CGPoint(x: screen.width / 2, y: screen.height / 2),
      CGPoint(x: screen.width / 2, y: screen.height / 3),
      CGPoint(x: screen.width / 2, y: screen.height * 2 / 3),
    ] {
      if let layer = try? Accessibility.element(at: point, in: simulator), layer.label == probe.label {
        let scale = layer.frame.width / probe.width
        return CGPoint(x: layer.frame.x + probe.x * scale, y: layer.frame.y + probe.y * scale)
      }
    }
    throw SimdeckError("the page's viewport was not found on screen")
  }

  private func mouse(over target: String, nth: Int) throws -> (browser: ChromiumPage, point: CGPoint) {
    guard let browser = page as? ChromiumPage else {
      throw SimdeckError(
        "the mouse needs a desktop browser (simdeck web start <url> --browser chrome) — in the simulator: web tap --touch")
    }
    still()
    guard let centre = try script(PageScripts.centre, [target, nth]) as? [String: Any],
      let x = (centre["x"] as? NSNumber)?.doubleValue, let y = (centre["y"] as? NSNumber)?.doubleValue
    else { throw missing(target) }
    return (browser, CGPoint(x: x, y: y))
  }

  /// The mouse moved onto the element, where it stays: what shows on hover shows until the
  /// mouse moves again.
  public func hover(_ target: String, nth: Int = 0) throws -> CGPoint {
    let (browser, point) = try mouse(over: target, nth: nth)
    try browser.move(to: point)
    return point
  }

  /// A real click at the element's centre, not its `click()`: whatever covers it takes the
  /// click. `holding` is the modifiers held meanwhile (`shift`, `cmd+shift`).
  public func click(_ target: String, nth: Int = 0, holding: String? = nil, double: Bool = false) throws -> CGPoint {
    let modifiers = try holding.map { try WebSession.modifiers($0) } ?? 0
    let (browser, point) = try mouse(over: target, nth: nth)
    try browser.click(at: point, modifiers: modifiers, count: double ? 2 : 1)
    return point
  }

  static func modifiers(_ names: String) throws -> Int {
    try names.split(separator: "+").reduce(0) { bits, name in
      guard let bit = WebKey.modifierNames[name.lowercased()] else { throw SimdeckError("no modifier \(name)") }
      return bits | bit
    }
  }

  /// The mouse pressed at one element's centre, carried to another's and let go there.
  public func drag(_ from: String, to: String, nth: Int = 0) throws -> (from: CGPoint, to: CGPoint) {
    let (browser, start) = try mouse(over: from, nth: nth)
    guard let centre = try script(PageScripts.centre, [to, 0]) as? [String: Any],
      let x = (centre["x"] as? NSNumber)?.doubleValue, let y = (centre["y"] as? NSNumber)?.doubleValue
    else { throw missing(to) }
    let end = CGPoint(x: x, y: y)
    try browser.drag(from: start, to: end)
    return (start, end)
  }

  /// Typed after what the field holds; the value read back. In a desktop browser the field
  /// is given the focus with the caret at its end and the text goes in as key presses.
  public func type(_ target: String, _ text: String) throws -> String {
    still()
    if let browser = page as? ChromiumPage {
      guard try script(PageScripts.focusAtEnd, [target]) as? Bool == true else { throw missing(target) }
      try browser.type(text)
      return (try script(PageScripts.value, [target]) as? String) ?? ""
    }
    guard let value = try script(PageScripts.type, [target, text]) as? String else { throw missing(target) }
    return value
  }

  /// Key presses into whatever has the focus (a desktop browser).
  public func type(_ text: String) throws {
    guard let browser = page as? ChromiumPage else {
      throw SimdeckError("typing into the focus needs a desktop browser — in the simulator: web type <target> <text>")
    }
    try browser.type(text)
  }

  /// A desktop browser presses the key, modifiers and all; in the simulator it is keydown
  /// then keyup handed to the focused element, of Enter, Escape and Tab.
  public func key(_ name: String) throws {
    if let browser = page as? ChromiumPage { return try browser.press(try WebKey.named(name)) }
    guard let known = WebSession.keys.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
      throw SimdeckError("key \(WebSession.keys.joined(separator: "|")) — more of them in a desktop browser")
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
        throw SimdeckError("no visible \(target.debugDescription) after \(Int(seconds)) s\(inFront() ? "" : behind)")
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
    try page.setCookie(name: name, value: value, host: host, httpOnly: httpOnly, secure: secure)
    try navigate("location.reload()")
  }

  /// The page's viewport as its browser renders it.
  /// The viewport as its browser renders it; a point is a CSS pixel.
  public func shot(to path: String?, name: String?, maxPixels: Int?) throws -> Shot {
    let png = try page.snapshot()
    guard let source = CGImageSourceCreateWithData(png as CFData, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { throw SimdeckError("the page's picture could not be read") }
    let viewport = (try page.evaluate("innerWidth") as? NSNumber)?.doubleValue ?? Double(image.width)
    return try Screenshot.save(
      image, to: path, name: name, maxPixels: maxPixels, pixelsPerPoint: Double(image.width) / max(viewport, 1))
  }

  static func jsonString(_ text: String) -> String {
    String(decoding: (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8), as: UTF8.self)
      .dropFirst().dropLast().description
  }
}
