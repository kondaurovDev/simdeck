import Foundation
import Testing

@testable import SimdeckCore

@Suite struct ChromiumTests {
  @Test func windows() throws {
    #expect(try Chromium.Window("1920x869") == Chromium.Window(width: 1920, height: 869, scale: 1))
    #expect(try Chromium.Window("1440X900@2") == Chromium.Window(width: 1440, height: 900, scale: 2))
    for bad in ["", "1920", "1920x", "x869", "0x10", "10x10@", "10x10@0", "10x10@2@2", "10x10x10"] {
      #expect(throws: SimdeckError.self) { try Chromium.Window(bad) }
    }
  }

  @Test func debuggingPort() {
    let found = Chromium.parsePort("64037\n/devtools/browser/6f1c-4a\n")
    #expect(found?.port == 64037)
    #expect(found?.path == "/devtools/browser/6f1c-4a")
    // The browser writes the file in two steps.
    #expect(Chromium.parsePort("64037\n") == nil)
    #expect(Chromium.parsePort("") == nil)
  }

  @Test func headlessUnlessShown() {
    let hidden = Chromium.arguments(profile: "/p", window: .standard, shown: false)
    #expect(hidden.contains("--headless=new"))
    #expect(hidden.contains("--user-data-dir=/p"))
    #expect(hidden.contains("--window-size=1440,900"))
    #expect(!Chromium.arguments(profile: "/p", window: .standard, shown: true).contains("--headless=new"))
  }

  @Test func theBrowserOnDisk() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("simdeck-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let app = folder.appendingPathComponent("Chromium.app")
    let binary = app.appendingPathComponent("Contents/MacOS/Chromium")
    try FileManager.default.createDirectory(at: binary.deletingLastPathComponent(), withIntermediateDirectories: true)
    try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": "Chromium"], format: .xml, options: 0)
      .write(to: app.appendingPathComponent("Contents/Info.plist"))
    try Data("#!/bin/sh\n".utf8).write(to: binary)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

    #expect(try Chromium.executable("chromium", in: [folder]) == binary.path)
    #expect(try Chromium.executable(app.path, in: []) == binary.path)
    #expect(try Chromium.executable(binary.path, in: []) == binary.path)
    // Named but not installed, an unknown name, a folder that is no app.
    #expect(throws: SimdeckError.self) { try Chromium.executable("brave", in: [folder]) }
    #expect(throws: SimdeckError.self) { try Chromium.executable("netscape", in: [folder]) }
    #expect(throws: SimdeckError.self) { try Chromium.executable(folder.path, in: []) }
  }

  @Test func downloadsStayInTheProfile() throws {
    let profile = FileManager.default.temporaryDirectory.appendingPathComponent("simdeck-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: profile) }
    try Chromium.writePreferences(in: profile)
    let written = try JSONSerialization.jsonObject(
      with: Data(contentsOf: profile.appendingPathComponent("Default/Preferences"))) as? [String: [String: Any]]
    #expect(written?["download"]?["default_directory"] as? String == profile.appendingPathComponent("Downloads").path)
  }

  @Test func whatAnEvaluationAnswered() throws {
    #expect(try ChromiumPage.value(of: ["result": ["type": "number", "value": 3]]) as? Int == 3)
    #expect(try ChromiumPage.value(of: ["result": ["type": "undefined"]]) == nil)
    #expect(try ChromiumPage.value(of: ["result": ["type": "number", "unserializableValue": "NaN"]]) as? String == "NaN")
    let thrown: [String: Any] = [
      "result": ["type": "object"],
      "exceptionDetails": ["text": "Uncaught", "exception": ["description": "Error: boom"]],
    ]
    #expect(throws: SimdeckError.self) { try ChromiumPage.value(of: thrown) }
  }
}

@Suite struct WebSessionStateTests {
  @Test func bothKindsOfSession() throws {
    let running = Chromium.Running(
      pid: 7, port: 9222, target: "T", profile: "/p", executable: "/Applications/Chromium.app/Contents/MacOS/Chromium",
      window: .standard, shown: false)
    let browser = WebSession.State(browser: .chromium(running: running), holder: 8)
    let simulator = WebSession.State(browser: .simulator(udid: "U", page: 3, app: nil), holder: nil)
    for state in [browser, simulator] {
      let back = try JSONDecoder().decode(WebSession.State.self, from: JSONEncoder().encode(state))
      #expect(back.udid == state.udid)
      #expect(back.holder == state.holder)
    }
    #expect(simulator.udid == "U")
    #expect(browser.udid == nil)
    #expect(running.name == "Chromium")
  }

  // A session file of simdeck 0.3 and older is no session: its simulator is free.
  @Test func anOlderFile() {
    let old = Data(#"{"udid":"U","page":3,"holder":9}"#.utf8)
    #expect((try? JSONDecoder().decode(WebSession.State.self, from: old)) == nil)
  }
}
