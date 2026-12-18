// swift-tools-version:6.2

import PackageDescription

// The generator and the reader of the spec tests, as a package of its own: it is tooling of this
// repository and no part of the SDK. The spec test sync of supabase/sdk runs both as programs,
// see spec-tests.yaml and README.md.
let package = Package(
  name: "spec-tests",
  platforms: [.macOS(.v13)],
  products: [
    .executable(name: "generate-spec-tests", targets: ["GenerateSpecTests"]),
    .executable(name: "read-spec-tests", targets: ["ReadSpecTests"]),
  ],
  dependencies: [
    .package(url: "https://github.com/swiftlang/swift-syntax", "604.0.0"..<"605.0.0")
  ],
  targets: [
    .target(
      name: "SpecTestGenerator",
      dependencies: [
        .product(name: "SwiftDiagnostics", package: "swift-syntax"),
        .product(name: "SwiftParser", package: "swift-syntax"),
        .product(name: "SwiftParserDiagnostics", package: "swift-syntax"),
        .product(name: "SwiftSyntax", package: "swift-syntax"),
      ]
    ),
    .executableTarget(
      name: "GenerateSpecTests",
      dependencies: ["SpecTestGenerator"]
    ),
    .target(
      name: "SpecTestReader",
      dependencies: [
        .product(name: "SwiftDiagnostics", package: "swift-syntax"),
        .product(name: "SwiftParser", package: "swift-syntax"),
        .product(name: "SwiftParserDiagnostics", package: "swift-syntax"),
        .product(name: "SwiftSyntax", package: "swift-syntax"),
      ]
    ),
    .executableTarget(
      name: "ReadSpecTests",
      dependencies: ["SpecTestReader"]
    ),
    .testTarget(
      name: "SpecTestGeneratorTests",
      dependencies: ["SpecTestGenerator", "SpecTestReader"]
    ),
    .testTarget(
      name: "SpecTestReaderTests",
      dependencies: ["SpecTestReader"]
    ),
  ]
)

for target in package.targets {
  target.swiftSettings = [
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("ImmutableWeakCaptures"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
  ]
}
