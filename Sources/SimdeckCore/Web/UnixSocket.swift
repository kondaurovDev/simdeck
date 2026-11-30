import Darwin
import Foundation

/// A stream socket to a path, framed as webinspectord frames it: a 4-byte big-endian
/// length, then the body.
final class UnixSocket {
  private var fd: Int32
  private var buffer = Data()

  var isOpen: Bool { fd >= 0 }

  init(path: String) throws {
    fd = socket(AF_UNIX, SOCK_STREAM, 0)
    if fd < 0 { throw SimdeckError("no socket: \(String(cString: strerror(errno)))") }
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8) + [0]
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
      throw SimdeckError("socket path too long: \(path)")
    }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    let connected = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    if connected != 0 {
      let reason = String(cString: strerror(errno))
      Darwin.close(fd)
      fd = -1
      throw SimdeckError(
        "cannot reach the simulator's Web Inspector at \(path) (\(reason)) — a sandboxed call cannot")
    }
  }

  deinit { close() }

  func close() {
    if fd >= 0 { Darwin.close(fd) }
    fd = -1
  }

  func write(_ data: Data) throws {
    guard fd >= 0 else { throw SimdeckError("Web Inspector socket closed") }
    try data.withUnsafeBytes { raw in
      var offset = 0
      while offset < raw.count {
        let written = Darwin.write(fd, raw.baseAddress! + offset, raw.count - offset)
        if written < 0 {
          if errno == EINTR { continue }
          throw SimdeckError("Web Inspector socket: \(String(cString: strerror(errno)))")
        }
        offset += written
      }
    }
  }

  /// The next whole frame's body; nil once `deadline` passes without one.
  func readFrame(until deadline: Date) throws -> Data? {
    while true {
      if buffer.count >= 4 {
        let size = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        if buffer.count >= 4 + size {
          let body = Data(buffer.dropFirst(4).prefix(size))
          buffer = Data(buffer.dropFirst(4 + size))
          return body
        }
      }
      let remaining = deadline.timeIntervalSinceNow
      if remaining <= 0 { return nil }
      guard fd >= 0 else { throw SimdeckError("Web Inspector socket closed") }
      var poller = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
      let ready = poll(&poller, 1, Int32(min(remaining, 1) * 1000))
      if ready < 0, errno != EINTR {
        throw SimdeckError("Web Inspector socket: \(String(cString: strerror(errno)))")
      }
      if ready <= 0 { continue }
      var chunk = [UInt8](repeating: 0, count: 65_536)
      let count = Darwin.read(fd, &chunk, chunk.count)
      if count == 0 { throw SimdeckError("Web Inspector socket closed") }
      if count < 0 {
        if errno == EINTR || errno == EAGAIN { continue }
        throw SimdeckError("Web Inspector socket: \(String(cString: strerror(errno)))")
      }
      buffer.append(contentsOf: chunk[0..<count])
    }
  }
}

enum Shell {
  @discardableResult
  static func run(_ executable: String, _ arguments: [String], input: Data? = nil) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let output = Pipe()
    let errors = Pipe()
    process.standardOutput = output
    process.standardError = errors
    let stdin = input.map { _ in Pipe() }
    if let stdin { process.standardInput = stdin }
    try process.run()
    if let input, let stdin {
      stdin.fileHandleForWriting.write(input)
      try? stdin.fileHandleForWriting.close()
    }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    let failure = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    if process.terminationStatus != 0 {
      let reason = String(decoding: failure, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
      throw SimdeckError("\(([executable] + arguments).joined(separator: " ")): \(reason.split(separator: "\n").last ?? "")")
    }
    return String(decoding: data, as: UTF8.self)
  }
}
