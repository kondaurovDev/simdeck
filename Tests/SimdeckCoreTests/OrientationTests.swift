import CoreGraphics
import Testing

@testable import SimdeckCore

// The iPhone 18 Pro Max: 440×956 points upright.
@Suite struct OrientationTests {
  let portrait = CGSize(width: 440, height: 956)

  // Measured 2026-11-28: Safari's Tabs button at (862, 32) turned right is the digitizer's (32, 94).
  @Test func rightTurnsIntoThePortraitFrame() {
    #expect(Orientation.right.portraitPoint(CGPoint(x: 862, y: 32), portrait: portrait) == CGPoint(x: 32, y: 94))
  }

  @Test func leftAndUpsideDownUndoEachOther() {
    let point = CGPoint(x: 100, y: 50)
    let left = Orientation.left.portraitPoint(point, portrait: portrait)
    #expect(left == CGPoint(x: 390, y: 100))
    #expect(Orientation.upsideDown.portraitPoint(CGPoint(x: 10, y: 20), portrait: portrait) == CGPoint(x: 430, y: 936))
    #expect(Orientation.portrait.portraitPoint(point, portrait: portrait) == point)
  }

  @Test func edgesFollowTheTurn() {
    #expect(Orientation.portrait.portraitEdge(.bottom) == .bottom)
    #expect(Orientation.right.portraitEdge(.left) == .bottom)
    #expect(Orientation.left.portraitEdge(.left) == .top)
    #expect(Orientation.upsideDown.portraitEdge(.top) == .bottom)
    #expect(Orientation.right.portraitEdge(.none) == .none)
  }
}
