import CoreGraphics
import Foundation

/// A simulator as CoreSimulator knows it.
public final class Simulator {
  let device: NSObject
  public let udid: String
  public let name: String
  public let state: String
  public let runtime: String
  /// The screen in points, upright.
  public let screen: CGSize
  public let scale: Double

  init(device: NSObject) {
    self.device = device
    udid = (device.value(forKey: "UDID") as? NSUUID)?.uuidString ?? ""
    name = device.value(forKey: "name") as? String ?? ""
    state = device.value(forKey: "stateString") as? String ?? ""
    runtime = (device.value(forKey: "runtime") as? NSObject)?.value(forKey: "name") as? String ?? ""
    let type = device.value(forKey: "deviceType") as? NSObject
    let pixels = (type?.value(forKey: "mainScreenSize") as? NSValue)?.sizeValue ?? .zero
    scale = (type?.value(forKey: "mainScreenScale") as? NSNumber)?.doubleValue ?? 1
    screen = CGSize(width: pixels.width / scale, height: pixels.height / scale)
  }

  public var isBooted: Bool { state == "Booted" }

  public static func all() throws -> [Simulator] {
    Frameworks.load()
    guard let contextClass = NSClassFromString("SimServiceContext") as? NSObject.Type,
      let context = contextClass.perform(
        NSSelectorFromString("sharedServiceContextForDeveloperDir:error:"),
        with: Frameworks.developerDir, with: nil)?.takeUnretainedValue() as? NSObject,
      let set = context.perform(NSSelectorFromString("defaultDeviceSetWithError:"), with: nil)?
        .takeUnretainedValue() as? NSObject,
      let devices = set.value(forKey: "devices") as? [NSObject]
    else { throw SimdeckError("CoreSimulator's device set is out of reach — is Xcode installed?") }
    return devices.map(Simulator.init(device:))
  }

  /// By UDID or name; with none given, the only booted simulator.
  public static func find(_ query: String?) throws -> Simulator {
    let all = try all()
    if let query, !query.isEmpty {
      // The UDID or the whole name first, else a part of the name among the booted
      // (`ipad`, `iphone 17` beside a 17e).
      let exact = all.filter {
        $0.udid.caseInsensitiveCompare(query) == .orderedSame
          || $0.name.caseInsensitiveCompare(query) == .orderedSame
      }
      if let found = exact.first(where: \.isBooted) ?? exact.first { return found }
      let partial = all.filter { $0.isBooted && $0.name.localizedCaseInsensitiveContains(query) }
      if partial.count == 1 { return partial[0] }
      if partial.count > 1 {
        throw SimdeckError(
          "\(query) names several booted simulators: \(partial.map(\.name).joined(separator: ", "))")
      }
      throw SimdeckError("no booted simulator \(query)")
    }
    let booted = all.filter(\.isBooted)
    switch booted.count {
    case 1: return booted[0]
    case 0: throw SimdeckError("no simulator is booted")
    default:
      let names = booted.map { "\($0.name) (\($0.udid))" }.joined(separator: ", ")
      throw SimdeckError("several simulators are booted, pick one with --device: \(names)")
    }
  }

  /// A Mach service in the simulator's bootstrap namespace.
  func lookup(_ service: String) throws -> mach_port_t {
    typealias Lookup = @convention(c) (
      AnyObject, Selector, NSString, AutoreleasingUnsafeMutablePointer<NSError?>
    ) -> mach_port_t
    guard let (lookup, selector) = ObjC.method(device, "lookup:error:", as: Lookup.self) else {
      throw SimdeckError("SimDevice has no lookup:error:")
    }
    var error: NSError?
    let port = lookup(device, selector, service as NSString, &error)
    if port == 0 {
      throw SimdeckError("\(service) is not vended: \(error?.localizedDescription ?? "is the simulator booted?")")
    }
    return port
  }
}
