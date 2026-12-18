import Testing

@testable import SimdeckCore

@Suite struct TreeTests {
  private func app(_ label: String) -> Element {
    Element(
      role: "Application", label: label, value: nil, identifier: nil,
      frame: .init(x: 0, y: 0, width: 440, height: 956), children: [])
  }

  // 2026-12-18: Safari's tree showed its toolbar alone, and the page was taken for missing.
  @Test func safarisTreeSaysWhereItsPageIsRead() {
    #expect(app("Safari").notingThePage().note?.contains("simdeck web tree") == true)
  }

  @Test func anAppsTreeCarriesNoNote() {
    #expect(app("Settings").notingThePage().note == nil)
  }
}
