import Foundation

/// One key as a desktop browser takes it over its protocol (`Input.dispatchKeyEvent`).
public struct WebKey: Equatable {
  public var key: String
  public var code: String?
  public var virtualKey: Int?
  /// What the press inserts; nil for a key that types nothing.
  public var text: String?
  /// Alt 1, Ctrl 2, Meta 4, Shift 8.
  public var modifiers = 0
  /// macOS turns an editing key into a command (`deleteBackward`) before the page's field
  /// sees it, and the protocol does not: without it Backspace is an event that deletes nothing.
  public var commands: [String] = []

  static let alt = 1, ctrl = 2, meta = 4, shift = 8

  static let modifierKeys: [(bit: Int, key: String, code: String, virtualKey: Int)] = [
    (alt, "Alt", "AltLeft", 18), (ctrl, "Control", "ControlLeft", 17), (meta, "Meta", "MetaLeft", 91),
    (shift, "Shift", "ShiftLeft", 16),
  ]

  static let modifierNames: [String: Int] = [
    "alt": alt, "option": alt, "ctrl": ctrl, "control": ctrl, "cmd": meta, "command": meta, "meta": meta,
    "shift": shift,
  ]

  // The names are `simdeck key`'s: delete is the Mac's ⌫, forwarddelete its ⌦.
  static let named: [String: (key: String, code: String, virtualKey: Int, text: String?)] = [
    "enter": ("Enter", "Enter", 13, "\r"), "return": ("Enter", "Enter", 13, "\r"),
    "escape": ("Escape", "Escape", 27, nil), "esc": ("Escape", "Escape", 27, nil),
    "backspace": ("Backspace", "Backspace", 8, nil), "delete": ("Backspace", "Backspace", 8, nil),
    "forwarddelete": ("Delete", "Delete", 46, nil), "tab": ("Tab", "Tab", 9, nil),
    "space": (" ", "Space", 32, " "), "left": ("ArrowLeft", "ArrowLeft", 37, nil),
    "up": ("ArrowUp", "ArrowUp", 38, nil), "right": ("ArrowRight", "ArrowRight", 39, nil),
    "down": ("ArrowDown", "ArrowDown", 40, nil), "home": ("Home", "Home", 36, nil),
    "end": ("End", "End", 35, nil), "pageup": ("PageUp", "PageUp", 33, nil),
    "pagedown": ("PageDown", "PageDown", 34, nil),
  ]

  // AppKit's key bindings, as far as a field and a sheet are driven by them.
  static let editing: [String: String] = [
    "Backspace": "deleteBackward", "Delete": "deleteForward", "Enter": "insertNewline", "Tab": "insertTab",
    "Escape": "cancelOperation", "ArrowLeft": "moveLeft", "ArrowRight": "moveRight", "ArrowUp": "moveUp",
    "ArrowDown": "moveDown", "Home": "scrollToBeginningOfDocument", "End": "scrollToEndOfDocument",
    "PageUp": "scrollPageUp", "PageDown": "scrollPageDown",
    "shift+Tab": "insertBacktab", "shift+ArrowLeft": "moveLeftAndModifySelection",
    "shift+ArrowRight": "moveRightAndModifySelection", "shift+ArrowUp": "moveUpAndModifySelection",
    "shift+ArrowDown": "moveDownAndModifySelection", "alt+ArrowLeft": "moveWordLeft",
    "alt+ArrowRight": "moveWordRight", "alt+Backspace": "deleteWordBackward",
    "meta+ArrowLeft": "moveToLeftEndOfLine", "meta+ArrowRight": "moveToRightEndOfLine",
    "meta+ArrowUp": "moveToBeginningOfDocument", "meta+ArrowDown": "moveToEndOfDocument",
    "meta+Backspace": "deleteToBeginningOfLine", "meta+a": "selectAll",
  ]

  /// A character as its key: letters and digits with their code, anything else by its text alone.
  public static func character(_ character: Character) -> WebKey {
    let text = String(character)
    let lower = text.lowercased()
    if let ascii = lower.unicodeScalars.first, lower.unicodeScalars.count == 1, ascii.isASCII {
      if ("a"..."z").contains(lower) {
        let upper = text != lower
        return WebKey(
          key: text, code: "Key\(lower.uppercased())", virtualKey: Int(ascii.value) - 32, text: text,
          modifiers: upper ? shift : 0)
      }
      if ("0"..."9").contains(lower) {
        return WebKey(key: text, code: "Digit\(text)", virtualKey: Int(ascii.value), text: text)
      }
    }
    if text == "\n" { return WebKey(key: "Enter", code: "Enter", virtualKey: 13, text: "\r", commands: ["insertNewline"]) }
    if text == "\t" { return WebKey(key: "Tab", code: "Tab", virtualKey: 9, commands: ["insertTab"]) }
    if text == " " { return WebKey(key: " ", code: "Space", virtualKey: 32, text: " ") }
    return WebKey(key: text, text: text)
  }

  /// `enter`, `shift+down`, `cmd+a`, a single character.
  public static func named(_ name: String) throws -> WebKey {
    let parts = name.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
    // «+» alone, or `shift++`, is the plus key.
    let last = parts.last.flatMap { $0.isEmpty ? "+" : $0 } ?? ""
    let held = parts.count > 1 && parts.last == "" ? parts.dropLast(2) : parts.dropLast()
    guard !last.isEmpty else { throw SimdeckError("an empty key") }
    var modifiers = 0
    for part in held {
      guard let bit = modifierNames[part.lowercased()] else { throw SimdeckError("no modifier \(part)") }
      modifiers |= bit
    }
    var key: WebKey
    if let known = Self.named[last.lowercased()] {
      key = WebKey(key: known.key, code: known.code, virtualKey: known.virtualKey, text: known.text)
    } else if last.count == 1, let character = last.first {
      key = Self.character(character)
    } else {
      throw SimdeckError("no key \(last) — \(Self.named.keys.sorted().joined(separator: ", ")), or a character")
    }
    key.modifiers |= modifiers
    // With ⌘ or Ctrl held a key is a shortcut and types nothing.
    if key.modifiers & (meta | ctrl) != 0 { key.text = nil }
    let prefix = modifierKeys.filter { key.modifiers & $0.bit != 0 }.map { $0.key.lowercased() }
    let binding = (prefix + [key.key.count == 1 ? key.key.lowercased() : key.key]).joined(separator: "+")
    if let command = editing[binding] { key.commands = [command] }
    return key
  }
}

extension ChromiumPage {
  private func keyEvent(_ type: String, _ key: WebKey, modifiers: Int) throws {
    var params: [String: Any] = ["type": type, "key": key.key, "modifiers": modifiers]
    if let code = key.code { params["code"] = code }
    if let virtualKey = key.virtualKey {
      params["windowsVirtualKeyCode"] = virtualKey
      params["nativeVirtualKeyCode"] = virtualKey
    }
    if type != "keyUp" {
      if let text = key.text {
        params["text"] = text
        params["unmodifiedText"] = text
      }
      if !key.commands.isEmpty { params["commands"] = key.commands }
    }
    try send("Input.dispatchKeyEvent", params)
  }

  /// The key pressed and let go, its modifiers held around it — to whatever has the focus.
  func press(_ key: WebKey) throws {
    let held = WebKey.modifierKeys.filter { key.modifiers & $0.bit != 0 }
    var down = 0
    for modifier in held {
      down |= modifier.bit
      try keyEvent(
        "rawKeyDown", WebKey(key: modifier.key, code: modifier.code, virtualKey: modifier.virtualKey),
        modifiers: down)
    }
    try keyEvent(key.text == nil ? "rawKeyDown" : "keyDown", key, modifiers: key.modifiers)
    try keyEvent("keyUp", key, modifiers: key.modifiers)
    for modifier in held.reversed() {
      down &= ~modifier.bit
      try keyEvent(
        "keyUp", WebKey(key: modifier.key, code: modifier.code, virtualKey: modifier.virtualKey), modifiers: down)
    }
  }

  /// Each character as a key press, into whatever has the focus.
  func type(_ text: String) throws {
    for character in text { try press(WebKey.character(character)) }
  }

  /// The button pressed on one point, carried to another and let go there.
  func drag(from start: CGPoint, to end: CGPoint, steps: Int = 12) throws {
    try move(to: start)
    try send(
      "Input.dispatchMouseEvent",
      ["type": "mousePressed", "x": start.x, "y": start.y, "button": "left", "buttons": 1, "clickCount": 1])
    for step in 1...max(steps, 1) {
      let part = CGFloat(step) / CGFloat(max(steps, 1))
      try send(
        "Input.dispatchMouseEvent",
        [
          "type": "mouseMoved", "x": start.x + (end.x - start.x) * part, "y": start.y + (end.y - start.y) * part,
          "button": "left", "buttons": 1,
        ])
      Thread.sleep(forTimeInterval: 0.015)
    }
    try send(
      "Input.dispatchMouseEvent",
      ["type": "mouseReleased", "x": end.x, "y": end.y, "button": "left", "buttons": 0, "clickCount": 1])
  }
}
