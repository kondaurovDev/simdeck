import Darwin
import Foundation
import SimdeckCore

/// Where a command's output goes: the terminal, or a buffer the daemon sends back.
enum Output {
  static var capturing = false
  static var out = ""
  static var err = ""
}

func emit(_ items: Any..., separator: String = " ", terminator: String = "\n") {
  let text = items.map { "\($0)" }.joined(separator: separator) + terminator
  if Output.capturing { Output.out += text } else { FileHandle.standardOutput.write(Data(text.utf8)) }
}

func emitError(_ text: String) {
  if Output.capturing { Output.err += text } else { FileHandle.standardError.write(Data(text.utf8)) }
}

/// `simdeck serve`: one long-lived process that keeps the simulators' connections warm — the
/// HID service, the accessibility translator, CoreSimulator's device set — so a command
/// answers in tens of milliseconds instead of connecting anew. The CLI sends it the quick
/// commands (`DaemonCommands`), starts it on first use, restarts it when the binary changed,
/// and runs a command itself when it cannot reach it. It ends after `idle` without a command.
enum Daemon {
  static let idle: TimeInterval = 10 * 60

  static let forwardedEnvironment = ["SIMDECK_OWNER", "CLAUDE_CODE_SESSION_ID", "SIMDECK_STATE_DIR"]

  static var directory: URL {
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/simdeck")
  }
  // A build from the checkout keeps a daemon of its own: beside an installed simdeck each
  // would end the other's on every call, a new dtuhidd connection a time (architecture.md).
  static let name = simdeckVersion == "0.0.0-dev" ? "daemon-dev" : "daemon"
  static var socketPath: String { directory.appendingPathComponent("\(name).sock").path }
  static var infoPath: URL { directory.appendingPathComponent("\(name).json") }

  struct Info: Codable {
    let pid: Int32
    let binary: Double
  }

  struct Request: Codable {
    let arguments: [String]
    let environment: [String: String]
    let directory: String
  }

  struct Reply: Codable {
    let out: String
    let err: String
    let code: Int32
  }

  /// What a daemon must share with its caller: a release's version — Homebrew's copy and an
  /// npm package's are one simdeck, and by their files' times each ended the other's daemon
  /// on every call — and a checkout's build by its modification time.
  static var binaryStamp: Double {
    let parts = simdeckVersion.split(separator: ".").compactMap { Double($0) }
    if parts.count == 3 { return parts[0] * 1_000_000 + parts[1] * 1_000 + parts[2] }
    // Through a symlink (~/.local/bin/simdeck) the build it points at is the one that counts.
    guard let path = Bundle.main.executablePath.map({ URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }),
      let date = try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
    else { return 0 }
    return date.timeIntervalSince1970
  }

  static func readInfo() -> Info? {
    guard let data = try? Data(contentsOf: infoPath) else { return nil }
    return try? JSONDecoder().decode(Info.self, from: data)
  }

  static func alive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

  // MARK: - The client

  /// The command's exit code once the daemon ran it; nil when it could not, and the caller
  /// runs it itself.
  static func forward(_ arguments: [String]) -> Int32? {
    guard let reply = ask(arguments) else { return nil }
    FileHandle.standardOutput.write(Data(reply.out.utf8))
    FileHandle.standardError.write(Data(reply.err.utf8))
    return reply.code
  }

  /// What a quick command printed, run by the daemon — here when it cannot be reached.
  static func answer(_ arguments: [String]) throws -> String {
    var reply = ask(arguments)
    if reply == nil {
      Input.permitted = true
      Output.capturing = true
      Output.out = ""
      Output.err = ""
      let code = execute(arguments)
      Output.capturing = false
      reply = Reply(out: Output.out, err: Output.err, code: code)
    }
    guard let reply, reply.code == 0 else {
      let said = (reply?.err ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      throw SimdeckError(said.replacingOccurrences(of: "^simdeck: ", with: "", options: .regularExpression))
    }
    return reply.out.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func ask(_ arguments: [String]) -> Reply? {
    let environment = ProcessInfo.processInfo.environment
    if environment["SIMDECK_NO_DAEMON"] != nil { return nil }
    guard DaemonCommands.runs(arguments) else { return nil }
    guard ensureRunning() else { return nil }
    let request = Request(
      arguments: arguments,
      environment: environment.filter { forwardedEnvironment.contains($0.key) },
      directory: FileManager.default.currentDirectoryPath)
    guard let body = try? JSONEncoder().encode(request), let socket = try? connect() else { return nil }
    defer { close(socket) }
    guard write(socket, body + Data("\n".utf8)), let line = readLine(socket),
      let reply = try? JSONDecoder().decode(Reply.self, from: line)
    else { return nil }
    return reply
  }

  private static func ensureRunning() -> Bool {
    if let info = readInfo(), alive(info.pid) {
      if info.binary == binaryStamp, FileManager.default.fileExists(atPath: socketPath) { return true }
      kill(info.pid, SIGTERM)
      Thread.sleep(forTimeInterval: 0.2)
    }
    guard (try? spawnServe()) != nil else { return false }
    let deadline = Date().addingTimeInterval(5)
    while Date() < deadline {
      if let info = readInfo(), alive(info.pid), info.binary == binaryStamp, let socket = try? connect() {
        close(socket)
        return true
      }
      Thread.sleep(forTimeInterval: 0.05)
    }
    return false
  }

  private static func spawnServe() throws {
    guard let executable = Bundle.main.executablePath else { throw SimdeckError("no path to simdeck") }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID))
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    let log = directory.appendingPathComponent("daemon.log").path
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_addopen(&actions, 1, log, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    posix_spawn_file_actions_addopen(&actions, 2, log, O_WRONLY | O_CREAT | O_APPEND, 0o644)
    var argv: [UnsafeMutablePointer<CChar>?] = [executable, "serve"].map { (text: String) in strdup(text) } + [nil]
    defer { argv.forEach { free($0) } }
    var pid: pid_t = 0
    if posix_spawn(&pid, executable, &actions, &attributes, &argv, environ) != 0 {
      throw SimdeckError("the daemon did not start")
    }
  }

  // MARK: - The server

  static func serve(_ execute: ([String]) -> Int32) throws -> Never {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    unlink(socketPath)
    let listener = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = try unixAddress(socketPath)
    let bound = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    if bound != 0 || listen(listener, 16) != 0 {
      throw SimdeckError("cannot listen on \(socketPath): \(String(cString: strerror(errno)))")
    }
    try JSONEncoder().encode(Info(pid: getpid(), binary: binaryStamp)).write(to: infoPath)
    signal(SIGPIPE, SIG_IGN)
    Input.permitted = true
    let home = FileManager.default.currentDirectoryPath
    while true {
      var poller = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
      if poll(&poller, 1, Int32(idle * 1000)) == 0 { break }
      let client = accept(listener, nil, nil)
      if client < 0 { continue }
      defer { close(client) }
      guard let line = readLine(client), let request = try? JSONDecoder().decode(Request.self, from: line)
      else { continue }
      for name in forwardedEnvironment {
        if let value = request.environment[name] { setenv(name, value, 1) } else { unsetenv(name) }
      }
      FileManager.default.changeCurrentDirectoryPath(request.directory)
      AutomationSession.newCommand()
      Output.capturing = true
      Output.out = ""
      Output.err = ""
      let code = execute(request.arguments)
      Output.capturing = false
      FileManager.default.changeCurrentDirectoryPath(home)
      if let body = try? JSONEncoder().encode(Reply(out: Output.out, err: Output.err, code: code)) {
        _ = write(client, body + Data("\n".utf8))
      }
    }
    unlink(socketPath)
    try? FileManager.default.removeItem(at: infoPath)
    exit(0)
  }

  static func stop() -> Bool {
    guard let info = readInfo(), alive(info.pid) else { return false }
    kill(info.pid, SIGTERM)
    unlink(socketPath)
    try? FileManager.default.removeItem(at: infoPath)
    return true
  }

  // MARK: - Socket plumbing

  private static func unixAddress(_ path: String) throws -> sockaddr_un {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8) + [0]
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
      throw SimdeckError("socket path too long: \(path)")
    }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    return address
  }

  private static func connect() throws -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = try unixAddress(socketPath)
    let connected = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    if connected != 0 {
      close(fd)
      throw SimdeckError("no daemon")
    }
    return fd
  }

  private static func write(_ fd: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { raw in
      var offset = 0
      while offset < raw.count {
        let written = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
        if written <= 0 { return false }
        offset += written
      }
      return true
    }
  }

  private static func readLine(_ fd: Int32) -> Data? {
    var data = Data()
    var chunk = [UInt8](repeating: 0, count: 65_536)
    while true {
      let count = read(fd, &chunk, chunk.count)
      if count <= 0 { return data.isEmpty ? nil : data }
      data.append(contentsOf: chunk[0..<count])
      if let newline = data.firstIndex(of: 10) { return data.prefix(upTo: newline) }
    }
  }
}
