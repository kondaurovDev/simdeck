import Foundation

struct PageCookie: Equatable {
  let name: String
  let domain: String
  let path: String
  let secure: Bool
}

/// What a session asks of a browser's page, whichever protocol reaches it: the rest —
/// finding, tapping, typing, reading — is JavaScript the page runs (`PageScripts`).
protocol PageChannel: AnyObject {
  /// An expression's value in the page; a promise is awaited.
  func evaluate(_ expression: String) throws -> Any?
  /// The cookies the page's address is sent.
  func cookies() throws -> [PageCookie]
  func delete(_ cookie: PageCookie) throws
  /// A session cookie for `host`.
  func setCookie(name: String, value: String, host: String, httpOnly: Bool, secure: Bool) throws
  /// The viewport as the browser renders it, a PNG.
  func snapshot() throws -> Data
}

extension WebInspector: PageChannel {
  func evaluate(_ expression: String) throws -> Any? {
    let reply = try send("Runtime.evaluate", ["expression": expression, "emulateUserGesture": true])
    let result = reply["result"] as? [String: Any]
    if reply["wasThrown"] as? Bool == true { throw SimdeckError("in the page: \(describe(result))") }
    guard let result else { return nil }
    if let objectId = result["objectId"] {
      if result["className"] as? String == "Promise" {
        let settled = try send(
          "Runtime.awaitPromise", ["promiseObjectId": objectId, "returnByValue": true], timeout: 30)
        if settled["wasThrown"] as? Bool == true {
          throw SimdeckError("in the page: \(describe(settled["result"] as? [String: Any]))")
        }
        return (settled["result"] as? [String: Any])?["value"]
      }
      let plain = try send(
        "Runtime.callFunctionOn",
        ["objectId": objectId, "functionDeclaration": "function () { return this }", "returnByValue": true])
      return (plain["result"] as? [String: Any])?["value"]
    }
    return result["value"]
  }

  private func describe(_ result: [String: Any]?) -> String {
    (result?["description"] as? String) ?? (result?["value"]).map { "\($0)" } ?? "an error"
  }

  func cookies() throws -> [PageCookie] {
    (try send("Page.getCookies")["cookies"] as? [[String: Any]] ?? []).map { cookie in
      PageCookie(
        name: cookie["name"] as? String ?? "", domain: cookie["domain"] as? String ?? "",
        path: cookie["path"] as? String ?? "/", secure: cookie["secure"] as? Bool == true)
    }
  }

  func delete(_ cookie: PageCookie) throws {
    let domain = cookie.domain.replacingOccurrences(of: "^\\.", with: "", options: .regularExpression)
    let url = "\(cookie.secure ? "https" : "http")://\(domain)\(cookie.path)"
    _ = try send("Page.deleteCookie", ["cookieName": cookie.name, "url": url])
  }

  func setCookie(name: String, value: String, host: String, httpOnly: Bool, secure: Bool) throws {
    _ = try send(
      "Page.setCookie",
      [
        "cookie": [
          "name": name, "value": value, "domain": host, "path": "/", "expires": 0, "session": true,
          "httpOnly": httpOnly, "secure": secure, "sameSite": "Lax",
        ]
      ])
  }

  /// The layout viewport: with the keyboard up, its lower part is what is under the keyboard.
  func snapshot() throws -> Data {
    let size = try evaluate("({ width: innerWidth, height: innerHeight })") as? [String: Any] ?? [:]
    let reply = try send(
      "Page.snapshotRect",
      [
        "x": 0, "y": 0, "width": size["width"] ?? 0, "height": size["height"] ?? 0,
        "coordinateSystem": "Viewport",
      ])
    let dataURL = reply["dataURL"] as? String ?? ""
    guard let comma = dataURL.firstIndex(of: ","),
      let png = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]))
    else { throw SimdeckError("WebKit returned no picture") }
    return png
  }
}
