import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// What a screenshot wrote: its size in pixels, and how many screen points one pixel is —
/// what turns a point read off the picture into one `tap` takes.
public struct Shot: Codable {
  public let path: String
  public let width: Int
  public let height: Int
  public let pointsPerPixel: Double
}

public enum Screenshot {
  /// The screen as it stands, cropped to `frame` in points when given, scaled down to
  /// `maxPixels` on its longer side when given.
  public static func take(
    _ simulator: Simulator, to path: String, crop frame: CGRect? = nil, maxPixels: Int? = nil
  ) throws -> Shot {
    let file = URL(fileURLWithPath: path).standardizedFileURL
    let raw = FileManager.default.temporaryDirectory.appendingPathComponent("simdeck-\(UUID().uuidString).png")
    defer { try? FileManager.default.removeItem(at: raw) }
    // Taken once the picture holds still: two captures 150 ms apart that match, within a
    // second — a transition or a theme change is waited out.
    func capture() throws -> Data {
      try Shell.run("/usr/bin/xcrun", ["simctl", "io", simulator.udid, "screenshot", "--type=png", raw.path])
      return try Data(contentsOf: raw)
    }
    var previous = try capture()
    let settle = Date().addingTimeInterval(1)
    while Date() < settle {
      Thread.sleep(forTimeInterval: 0.15)
      let next = try capture()
      if next == previous { break }
      previous = next
    }
    guard let source = CGImageSourceCreateWithURL(raw as CFURL, nil),
      var image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { throw SimdeckError("the screenshot could not be read") }

    // Pixels per point, from the picture itself, which comes turned as the screen stands.
    let scale = Double(image.width) / (try simulator.uprightScreen()).width
    if let frame {
      let pixels = CGRect(
        x: frame.origin.x * scale, y: frame.origin.y * scale,
        width: frame.width * scale, height: frame.height * scale
      ).integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
      guard !pixels.isEmpty, let cropped = image.cropping(to: pixels) else {
        throw SimdeckError("the crop is off the screen")
      }
      image = cropped
    }
    var pixelsPerPoint = scale
    if let maxPixels, max(image.width, image.height) > maxPixels {
      let factor = Double(maxPixels) / Double(max(image.width, image.height))
      image = try resized(image, factor: factor)
      pixelsPerPoint *= factor
    }
    guard let destination = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw SimdeckError("cannot write \(file.path)") }
    CGImageDestinationAddImage(destination, image, nil)
    if !CGImageDestinationFinalize(destination) { throw SimdeckError("cannot write \(file.path)") }
    return Shot(path: file.path, width: image.width, height: image.height, pointsPerPixel: 1 / pixelsPerPoint)
  }

  private static func resized(_ image: CGImage, factor: Double) throws -> CGImage {
    let width = max(1, Int(Double(image.width) * factor))
    let height = max(1, Int(Double(image.height) * factor))
    guard
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { throw SimdeckError("cannot scale the screenshot") }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    guard let scaled = context.makeImage() else { throw SimdeckError("cannot scale the screenshot") }
    return scaled
  }
}
