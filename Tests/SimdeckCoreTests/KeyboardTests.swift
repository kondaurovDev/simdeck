import Testing

@testable import SimdeckCore

@Suite struct KeyboardTests {
  @Test func lettersDigitsAndShiftedSymbols() throws {
    #expect(try Keyboard.strokes(for: "a") == [KeyStroke(4)])
    #expect(try Keyboard.strokes(for: "A") == [KeyStroke(4, [225])])
    #expect(try Keyboard.strokes(for: "0") == [KeyStroke(39)])
    #expect(try Keyboard.strokes(for: "@") == [KeyStroke(31, [225])])
    #expect(try Keyboard.strokes(for: "\n") == [KeyStroke(40)])
  }

  @Test func refusesWhatAUSKeyboardCannotPress() {
    #expect(throws: SimdeckError.self) { try Keyboard.strokes(for: "Ж") }
  }

  @Test func namedKeysAndCombos() throws {
    #expect(try Keyboard.stroke(named: "enter") == KeyStroke(40))
    #expect(try Keyboard.stroke(named: "cmd+a") == KeyStroke(4, [227]))
    #expect(try Keyboard.stroke(named: "shift+tab") == KeyStroke(43, [225]))
    #expect(try Keyboard.stroke(named: "42") == KeyStroke(42))
  }
}
