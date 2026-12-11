// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "swift-typography",
  platforms: [
    .iOS(.v17),
    .macOS(.v14),
    .tvOS(.v17),
    .visionOS(.v1),
  ],
  products: [
    .library(name: "Typography", targets: ["Typography"]),
    .library(name: "TypographyCore", targets: ["TypographyCore"]),
  ],
  targets: [
    .target(name: "TypographyCore"),
    .target(name: "Typography", dependencies: ["TypographyCore"]),
    .testTarget(
      name: "TypographyCoreTests",
      dependencies: ["TypographyCore"],
      resources: [.copy("Fixtures")]
    ),
    .testTarget(name: "TypographyTests", dependencies: ["Typography"]),
  ]
)
