import Foundation
import Testing

@testable import SimdeckCore

@Suite struct SystemTests {
  @Test func coordinates() throws {
    #expect(try Simulator.Coordinate("-33.8,151.2").text == "-33.8,151.2")
    for bad in ["55", "91,0", "0,181", "a,b", "1,2,3", "1,", ""] {
      #expect(throws: SimdeckError.self) { try Simulator.Coordinate(bad) }
    }
  }

  @Test func logPredicates() {
    let all = Simulator.LogFilter(all: true).predicate(process: "Pro\"be")
    #expect(all == "process == \"Pro\\\"be\" AND eventType == logEvent")
    #expect(Simulator.LogFilter(errors: true).predicate(process: "P").hasSuffix("(messageType == error OR messageType == fault)"))
  }

  @Test func pushPayload() throws {
    let data = try Simulator.pushPayload(title: "Hi", body: nil)
    #expect(String(decoding: data, as: UTF8.self) == #"{"aps":{"alert":{"title":"Hi"}}}"#)
  }
}

@Suite struct WebAppTests {
  @Test func pidOfALaunch() {
    #expect(WebInspector.App.parsePid("dev.simdeck.probe: 78852\n") == 78852)
    #expect(WebInspector.App.parsePid("") == nil)
  }
}
