import Foundation

/// A WebSocket read like the Unix socket beside it: a command sends, then waits for its
/// answer up to a deadline. Foundation's client answers on its own queue; the messages wait
/// here for the caller.
final class WebSocket {
  private let session: URLSession
  private let task: URLSessionWebSocketTask
  private let arrived = NSCondition()
  private var inbox: [String] = []
  private var failure: String?

  init(_ url: URL) {
    let configuration = URLSessionConfiguration.ephemeral
    // A local browser, never through the Mac's proxy.
    configuration.connectionProxyDictionary = [:]
    session = URLSession(configuration: configuration)
    task = session.webSocketTask(with: url)
    // A screenshot is one message, base64 in JSON; the default limit is 1 MB.
    task.maximumMessageSize = 512 << 20
    task.resume()
    listen()
  }

  deinit { close() }

  private func listen() {
    task.receive { [weak self] result in
      guard let self else { return }
      self.arrived.lock()
      switch result {
      case .success(.string(let text)): self.inbox.append(text)
      case .success(.data(let data)): self.inbox.append(String(decoding: data, as: UTF8.self))
      case .success: break
      case .failure(let error): self.failure = error.localizedDescription
      }
      self.arrived.signal()
      self.arrived.unlock()
      if case .success = result { self.listen() }
    }
  }

  func send(_ text: String) throws {
    let sent = DispatchSemaphore(value: 0)
    var failed: Error?
    task.send(.string(text)) { error in
      failed = error
      sent.signal()
    }
    sent.wait()
    if let failed { throw SimdeckError("the browser's socket: \(failed.localizedDescription)") }
  }

  /// The next message; nil when none came by `deadline`.
  func read(until deadline: Date) throws -> String? {
    arrived.lock()
    defer { arrived.unlock() }
    while inbox.isEmpty {
      if let failure { throw SimdeckError("the browser's socket: \(failure)") }
      if !arrived.wait(until: deadline) { return nil }
    }
    return inbox.removeFirst()
  }

  func close() {
    task.cancel(with: .goingAway, reason: nil)
    session.invalidateAndCancel()
  }
}
