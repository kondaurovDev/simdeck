import Foundation

/// A command line as every command reads it: words, `--name value` options and `--flag`s in
/// any order, so `--device X tap 1 2` and `tap 1 2 --device X` are the same command.
public struct Arguments {
  public var positional: [String] = []
  public var options: [String: String] = [:]
  public var flags: Set<String> = []

  static let valued: Set<String> = [
    "--device", "--nth", "--hold", "--duration", "--timeout", "--max", "--crop", "--edge", "--as", "--into", "--app",
    "--title", "--body", "--last", "--time", "--speed", "--browser", "--window", "--profile", "--dialog", "--holding", "--while", "--name",
  ]

  public init(_ raw: [String]) throws {
    var rest = raw[...]
    while let argument = rest.popFirst() {
      // What follows a lone `--` is words as they stand: a text to type may begin with dashes.
      if argument == "--" {
        positional += rest
        return
      }
      if Arguments.valued.contains(argument) {
        guard let value = rest.popFirst() else { throw SimdeckError("\(argument) needs a value") }
        options[argument] = value
      } else if argument.hasPrefix("--"), argument.count > 2 {
        flags.insert(argument)
      } else {
        positional.append(argument)
      }
    }
  }

  /// The first word that is neither an option, an option's value nor a flag.
  public var command: String? { positional.first }

  public func number(_ name: String, default fallback: Double) throws -> Double {
    guard let raw = options[name] else { return fallback }
    guard let value = Double(raw) else { throw SimdeckError("\(name) takes a number") }
    return value
  }
}

/// The commands the background process (`simdeck serve`) runs, on its one connection per
/// simulator; the rest run in the calling process.
public enum DaemonCommands {
  // One at a time there, so only quick ones: a `wait` or a web check would stall another
  // agent's or device's commands. Every command that touches the HID service is among them.
  public static let quick: Set<String> = [
    "tree", "at", "tap", "swipe", "scroll", "back", "key", "button", "keyboard", "type", "alert", "screen",
    "orientation", "page-point",
  ]

  // By the command, never the first word: `--device X tap` went around the daemon, a new
  // dtuhidd connection a command, each left behind there (docs/architecture.md, «Input»).
  public static func runs(_ raw: [String]) -> Bool {
    guard let command = (try? Arguments(raw))?.command else { return false }
    return quick.contains(command)
  }
}
