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

  /// The names of all example programs, without the `.lcs` extension
  static let examples: [String] = {
    let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    let suffix = "." + CSContext.fileExtension
    return files.filter { $0.hasSuffix(suffix) }.map { String($0.dropLast(suffix.count)) }
                .sorted()
  }()

  @Test func examplesExist() {
    #expect(CSExamplesTests.examples.count >= 10)
  }

  /// Every example gets its own context, so the examples can run in parallel. An example
  /// with a CSV file of the same name runs like `lispkit-cs --sheet <name>.csv <name>.lcs`:
  /// the file is loaded as the current sheet, with the files `<name>.<table>.csv` as its
  /// named tables, and references are enabled.
  @Test(arguments: CSExamplesTests.examples)
  func example(_ name: String) throws {
    let file = CSExamplesTests.directory
      .appendingPathComponent(name)
      .appendingPathExtension(CSContext.fileExtension)
    let source = try String(contentsOf: file, encoding: .utf8)
    let expected = try String(
      contentsOf: CSExamplesTests.directory.appendingPathComponent("Output/" + name + ".txt"),
      encoding: .utf8)
    let (context, delegate) = makeTestContext()
    let cs = try CSContext.shared(in: context)
    let env = try hostEnvironment(of: cs)
    let csv = CSExamplesTests.directory.appendingPathComponent(name).appendingPathExtension("csv")
    var options = CSOptions.program
    if FileManager.default.fileExists(atPath: csv.path) {
      let workbook = try CSWorkbook(cs: cs, env: env)
      cs.defaultSheet = try workbook.addSheet(contentsOf: csv)
      options = .formula
    }
    _ = try cs.eval(program: source, options: options, in: env)
    #expect(delegate.output == expected)
  }
}
