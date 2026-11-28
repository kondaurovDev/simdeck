/// One key press: a USB HID keyboard usage and the modifiers held around it.
public struct KeyStroke: Equatable {
  public let usage: UInt64
  public let modifiers: [UInt64]

  public init(_ usage: UInt64, _ modifiers: [UInt64] = []) {
    self.usage = usage
    self.modifiers = modifiers
  }
}

/// The US layout: what a hardware keyboard sends for each character.
public enum Keyboard {
  static let shift: UInt64 = 225
  static let modifiers: [String: UInt64] = [
    "ctrl": 224, "control": 224, "shift": 225, "alt": 226, "option": 226, "cmd": 227, "command": 227,
  ]
  static let named: [String: UInt64] = [
    "enter": 40, "return": 40, "escape": 41, "esc": 41, "backspace": 42, "delete": 42, "tab": 43,
    "space": 44, "right": 79, "left": 80, "down": 81, "up": 82, "home": 74, "end": 77,
    "pageup": 75, "pagedown": 78, "forwarddelete": 76,
  ]
  private static let plain: [Character: UInt64] = {
    var map: [Character: UInt64] = [
      "\n": 40, "\t": 43, " ": 44, "-": 45, "=": 46, "[": 47, "]": 48, "\\": 49, ";": 51,
      "'": 52, "`": 53, ",": 54, ".": 55, "/": 56, "0": 39,
    ]
    for (offset, letter) in "abcdefghijklmnopqrstuvwxyz".enumerated() { map[letter] = 4 + UInt64(offset) }
    for (offset, digit) in "123456789".enumerated() { map[digit] = 30 + UInt64(offset) }
    return map
  }()
  private static let shifted: [Character: Character] = [
    "!": "1", "@": "2", "#": "3", "$": "4", "%": "5", "^": "6", "&": "7", "*": "8", "(": "9",
    ")": "0", "_": "-", "+": "=", "{": "[", "}": "]", "|": "\\", ":": ";", "\"": "'", "~": "`",
    "<": ",", ">": ".", "?": "/",
  ]

  public static func strokes(for text: String) throws -> [KeyStroke] {
    try text.map { character in
      if let usage = plain[character] { return KeyStroke(usage) }
      if let base = shifted[character], let usage = plain[base] { return KeyStroke(usage, [shift]) }
      let lower = Character(character.lowercased())
      if character.isUppercase, let usage = plain[lower] { return KeyStroke(usage, [shift]) }
      throw SimdeckError("no key types \(String(character).debugDescription) on a US keyboard")
    }
  }

  /// `enter`, `cmd+a`, `shift+tab`, a single character, or a raw usage number.
  public static func stroke(named name: String) throws -> KeyStroke {
    let parts = name.lowercased().split(separator: "+").map(String.init)
    guard let last = parts.last else { throw SimdeckError("an empty key") }
    var held: [UInt64] = []
    for part in parts.dropLast() {
      guard let modifier = modifiers[part] else { throw SimdeckError("no modifier \(part)") }
      held.append(modifier)
    }
    if let usage = named[last] ?? UInt64(last).flatMap({ last.count > 1 ? $0 : nil }) {
      return KeyStroke(usage, held)
    }
    let original = String(name.split(separator: "+").last ?? "")
    guard original.count == 1, let stroke = try strokes(for: original).first else {
      throw SimdeckError("no key \(last)")
    }
    return KeyStroke(stroke.usage, held + stroke.modifiers)
  }
}
