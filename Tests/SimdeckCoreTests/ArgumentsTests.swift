import Testing

@testable import SimdeckCore

@Suite struct ArgumentsTests {
  @Test func wordsAfterTwoDashesStandAsTheyAre() throws {
    let arguments = try Arguments(["type", "--device", "iPhone", "--", "--json", "--device"])
    #expect(arguments.positional == ["type", "--json", "--device"])
    #expect(arguments.options == ["--device": "iPhone"] && arguments.flags.isEmpty)
  }

  @Test func theCommandIsFoundPastOptionsAndFlags() throws {
    #expect(try Arguments(["--device", "iPhone 18 Pro Max", "tap", "220", "20"]).command == "tap")
    #expect(try Arguments(["--json", "tree"]).command == "tree")
    #expect(try Arguments(["tap", "#fab", "--device", "iPad", "--hold", "0.3"]).command == "tap")
  }

  @Test func anOptionsValueIsNeverTheCommand() throws {
    let arguments = try Arguments(["--device", "tap", "swipe", "1", "2", "3", "4"])
    #expect(arguments.options["--device"] == "tap")
    #expect(arguments.command == "swipe")
  }

  @Test func anOptionWithoutItsValueIsRefused() {
    #expect(throws: SimdeckError.self) { try Arguments(["tap", "1", "2", "--hold"]) }
  }
}

@Suite struct DaemonCommandsTests {
  // 2026-12-03: `simdeck --device X tap` ran in a process of its own, a dtuhidd connection
  // each; the service kept a subscriber for every one, and after six days short taps were lost.
  @Test func aDeviceNamedFirstStillGoesToTheDaemon() {
    #expect(DaemonCommands.runs(["--device", "iPhone 18 Pro Max", "tap", "220", "20"]))
    #expect(DaemonCommands.runs(["tap", "220", "20", "--device", "iPhone 18 Pro Max"]))
    #expect(DaemonCommands.runs(["--device", "iPad", "type", "Привет", "--into", "#email"]))
  }

  @Test func everyCommandThatTouchesTheHIDServiceGoesThere() {
    for command in ["tap", "swipe", "scroll", "back", "key", "button", "keyboard", "type", "alert"] {
      #expect(DaemonCommands.quick.contains(command), "\(command)")
    }
  }

  @Test func whatWaitsStaysInTheCallingProcess() {
    #expect(!DaemonCommands.runs(["wait", "Welcome", "--timeout", "10"]))
    #expect(!DaemonCommands.runs(["--device", "iPad", "web", "tap", "#submit"]))
    #expect(!DaemonCommands.runs(["--device", "iPhone 18 Pro Max"]))
    #expect(!DaemonCommands.runs(["tap", "1", "2", "--hold"]))
  }
}
