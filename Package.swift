// swift-tools-version:5.9
//
//  Package.swift
//  LispKitCS
//
//  Build the library and the REPL with the Swift Package Manager:
//  swift build
//
//  Run the REPL:
//  swift run lispkit-cs
//
//  A release can be built like this:
//  swift build -c release
//
//  `swift build -c release --show-bin-path` prints the folder that contains the binary
//  `lispkit-cs` and the resource bundles it needs.
//
//  This is how to run the tests:
//  swift test
//
//  With the Swift Package Manager, LispKit does not bundle its Scheme libraries. The REPL
//  and the tests find them in the checkout of LispKit (in .build/checkouts/swift-lispkit),
//  or in a directory given with `-r <LispKit>/Sources/LispKit/Resources`.
//
//  Created by Matthias Zenger on 18/12/2026.
//

import PackageDescription

let package = Package(
  name: "LispKitCS",
  platforms: [
    .macOS(.v14),
    .iOS(.v17)
  ],
  products: [
    .library(name: "LispKitCS", targets: ["LispKitCS"]),
    .executable(name: "lispkit-cs", targets: ["LispKitCSRepl"])
  ],
  dependencies: [
    .package(url: "https://github.com/objecthub/swift-lispkit.git", branch: "master"),
    .package(url: "https://github.com/objecthub/swift-commandlinekit.git", from: "1.1.4")
  ],
  targets: [
    .target(name: "LispKitCS",
            dependencies: [
              .product(name: "LispKit", package: "swift-lispkit")
            ],
            path: "Sources/LispKitCS",
            exclude: [
              "Grammar.bnf"
            ],
            resources: [
              .copy("Resources/cs.sld")
            ]),
    .executableTarget(name: "LispKitCSRepl",
                      dependencies: [
                        .target(name: "LispKitCS"),
                        .product(name: "LispKit", package: "swift-lispkit"),
                        .product(name: "LispKitTools", package: "swift-lispkit"),
                        .product(name: "CommandLineKit", package: "swift-commandlinekit")
                      ],
                      path: "Sources/LispKitCSRepl"),
    .testTarget(name: "LispKitCSTests",
                dependencies: [
                  .target(name: "LispKitCS"),
                  .product(name: "LispKit", package: "swift-lispkit")
                ],
                path: "Sources/LispKitCSTests")
  ],
  swiftLanguageVersions: [.v5]
)
