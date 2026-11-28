// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "simdeck",
  platforms: [.macOS(.v15)],
  products: [
    .executable(name: "simdeck", targets: ["simdeck"]),
    .library(name: "SimdeckCore", targets: ["SimdeckCore"]),
  ],
  targets: [
    .target(name: "SimdeckCore", swiftSettings: [.swiftLanguageMode(.v5)]),
    .executableTarget(
      name: "simdeck", dependencies: ["SimdeckCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(name: "SimdeckCoreTests", dependencies: ["SimdeckCore"]),
  ]
)
