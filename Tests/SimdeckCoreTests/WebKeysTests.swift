import Testing

@testable import SimdeckCore

@Suite struct WebKeysTests {
  @Test func namedKeysCarryTheirCodeAndTheMacCommand() throws {
    let enter = try WebKey.named("enter")
    #expect(enter.key == "Enter" && enter.virtualKey == 13 && enter.text == "\r")
    #expect(enter.commands == ["insertNewline"])
    // `simdeck key`'s names: delete is ⌫.
    #expect(try WebKey.named("delete").key == "Backspace")
    #expect(try WebKey.named("delete").commands == ["deleteBackward"])
    #expect(try WebKey.named("forwarddelete").key == "Delete")
  }

  @Test func modifiersAreHeldAndChangeTheCommand() throws {
    let down = try WebKey.named("shift+down")
    #expect(down.modifiers == WebKey.shift && down.commands == ["moveDownAndModifySelection"])
    let all = try WebKey.named("cmd+a")
    #expect(all.modifiers == WebKey.meta && all.text == nil && all.commands == ["selectAll"])
    #expect(try WebKey.named("Cmd+Shift+z").modifiers == WebKey.meta | WebKey.shift)
    #expect(throws: SimdeckError.self) { try WebKey.named("hyper+a") }
    #expect(throws: SimdeckError.self) { try WebKey.named("nokey") }
  }

  @Test func aCharacterIsItsKey() throws {
    #expect(WebKey.character("a") == WebKey(key: "a", code: "KeyA", virtualKey: 65, text: "a"))
    #expect(WebKey.character("A").modifiers == WebKey.shift)
    #expect(WebKey.character("5").code == "Digit5")
    #expect(WebKey.character("Ж") == WebKey(key: "Ж", text: "Ж"))
    #expect(try WebKey.named("+").key == "+")
    #expect(try WebKey.named("shift++").modifiers == WebKey.shift)
  }
}
