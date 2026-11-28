import Foundation

public struct SimdeckError: Error, CustomStringConvertible {
  public let description: String
  public init(_ description: String) { self.description = description }
}

// Apple's private frameworks are opened, never linked: they move between Xcodes
// (SimulatorKit went from Developer/Library to SharedFrameworks in Xcode 27).
enum Frameworks {
  static let developerDir: String = {
    let pipe = Pipe()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
    process.arguments = ["-p"]
    process.standardOutput = pipe
    try? process.run()
    process.waitUntilExit()
    return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }()

  private static let loaded: Void = {
    for path in [
      "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator",
      "\(developerDir)/Library/PrivateFrameworks/SimulatorKit.framework/SimulatorKit",
      "\(developerDir)/../SharedFrameworks/SimulatorKit.framework/SimulatorKit",
      "/System/Library/PrivateFrameworks/AccessibilityPlatformTranslation.framework/AccessibilityPlatformTranslation",
    ] {
      _ = dlopen(path, RTLD_NOW)
    }
  }()

  static func load() { _ = loaded }
}

// Messaging classes known only at run time: the method is looked up by name and
// called through its implementation, cast to the C signature it has.
enum ObjC {
  static func get(_ target: AnyObject, _ name: String) -> AnyObject? {
    guard let (getter, selector) = method(target, name, as: Getter.self) else { return nil }
    return getter(target, selector)
  }

  typealias Getter = @convention(c) (AnyObject, Selector) -> AnyObject?

  static func method<T>(_ target: AnyObject, _ name: String, as type: T.Type) -> (T, Selector)? {
    let selector = NSSelectorFromString(name)
    guard let object = target as? NSObject, object.responds(to: selector),
      let implementation = class_getMethodImplementation(object_getClass(target), selector)
    else { return nil }
    return (unsafeBitCast(implementation, to: type), selector)
  }

  static func symbol<T>(_ name: String, as type: T.Type) -> T? {
    guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
    return unsafeBitCast(pointer, to: type)
  }
}
