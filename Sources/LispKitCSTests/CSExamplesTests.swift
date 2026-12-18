//
//  CSExamplesTests.swift
//  LispKitCSTests
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import Testing
import LispKit
@testable import LispKitCS

/// Runs the example programs in `Examples` and compares their output with the expected
/// output in `Examples/Output`.
@Suite struct CSExamplesTests {

  /// The `Examples` directory of the repository
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Examples")

  /// The names of all example programs, without the `.cs` extension
  static let examples: [String] = {
    let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    return files.filter { $0.hasSuffix(".cs") }.map { String($0.dropLast(3)) }.sorted()
  }()

  @Test func examplesExist() {
    #expect(CSExamplesTests.examples.count >= 10)
  }

  /// Every example gets its own context, so the examples can run in parallel.
  @Test(arguments: CSExamplesTests.examples)
  func example(_ name: String) throws {
    let source = try String(
      contentsOf: CSExamplesTests.directory.appendingPathComponent(name + ".cs"),
      encoding: .utf8)
    let expected = try String(
      contentsOf: CSExamplesTests.directory.appendingPathComponent("Output/" + name + ".txt"),
      encoding: .utf8)
    let (context, delegate) = makeTestContext()
    let cs = try CSContext.shared(in: context)
    let env = try hostEnvironment(of: cs)
    _ = try cs.eval(program: source, in: env)
    #expect(delegate.output == expected)
  }
}
