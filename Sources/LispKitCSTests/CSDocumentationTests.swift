//
//  CSDocumentationTests.swift
//  LispKitCSTests
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation
import Testing
import LispKit
@testable import LispKitCS

/// Runs the code examples of the documents in `Documentation`.
///
/// Code blocks tagged `lcs` are examples; other code blocks are not checked. The examples
/// of a document run in order, in one environment that imports `CSContext.defaultLibraries`,
/// like a REPL session. Every top-level statement must evaluate without an error, unless a
/// comment `// ⇒ error: <text>` says that it raises an error whose message contains
/// `<text>`. A comment `// ⇒ <value>` says that the CS printer writes the value of the
/// statement as `<value>`. The comment may follow the statement on a line of its own.
@Suite struct CSDocumentationTests {

  /// The `Documentation` directory of the repository
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Documentation")

  /// The opening line of a code block with examples
  static let fence = "```lcs"

  /// The marker of an expected value
  static let marker = "// ⇒ "

  /// The names of the documents with examples
  static let documents: [String] = {
    let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    return files.filter { name in
      guard name.hasSuffix(".md"),
            let text = try? String(contentsOf: directory.appendingPathComponent(name),
                                   encoding: .utf8) else {
        return false
      }
      return text.contains(fence)
    }.sorted()
  }()

  /// A code block with examples: its lines and the line of the document where it starts
  struct Block {
    let lines: [String]
    let line: Int
  }

  /// Returns the code blocks with examples of `text`.
  static func blocks(of text: String) -> [Block] {
    var blocks: [Block] = []
    var current: [String]? = nil
    var start = 0
    for (index, line) in text.components(separatedBy: "\n").enumerated() {
      if current == nil {
        if line.trimmingCharacters(in: .whitespaces) == fence {
          current = []
          start = index + 2
        }
      } else if line.trimmingCharacters(in: .whitespaces) == "```" {
        blocks.append(Block(lines: current!, line: start))
        current = nil
      } else {
        current!.append(line)
      }
    }
    return blocks
  }

  @Test func documentsExist() {
    #expect(CSDocumentationTests.documents.contains("Language.md"))
  }

  @Test(arguments: CSDocumentationTests.documents)
  func examples(_ name: String) throws {
    let text = try String(contentsOf: CSDocumentationTests.directory.appendingPathComponent(name),
                          encoding: .utf8)
    let (context, _) = makeTestContext()
    let cs = try CSContext.shared(in: context)
    let env = try hostEnvironment(of: cs)
    var checked = 0
    for block in CSDocumentationTests.blocks(of: text) {
      // Split the block into its top-level statements. A block with a syntax error is
      // evaluated as a whole.
      let parsed = cs.parse(program: block.lines.joined(separator: "\n"))
      var starts = [0]
      if !parsed.diagnostics.contains(where: { $0.isError }) {
        for statement in parsed.statements {
          let line = Int(statement.pos.line) - 1
          if line > starts.last! {
            starts.append(line)
          }
        }
      }
      for (i, start) in starts.enumerated() {
        let end = i + 1 < starts.count ? starts[i + 1] : block.lines.count
        let lines = Array(block.lines[start..<end])
        let location = "\(name):\(block.line + start)"
        let expectations = lines.compactMap { line -> String? in
          guard let range = line.range(of: CSDocumentationTests.marker) else {
            return nil
          }
          return String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        guard expectations.count <= 1 else {
          Issue.record("\(location): a statement has \(expectations.count) expected values")
          continue
        }
        let expected = expectations.first
        let expectedError = expected.flatMap { $0.hasPrefix("error: ") ? String($0.dropFirst(7))
                                                                       : nil }
        do {
          let result = try cs.eval(program: lines.joined(separator: "\n"), in: env)
          if let message = expectedError {
            let value = cs.write(result)
            Issue.record("\(location): expected the error \"\(message)\", but the value is \(value)")
          } else if let expected = expected {
            #expect(cs.write(result) == expected, "\(location)")
          }
        } catch let error as RuntimeError {
          let description = cs.printableDescription(of: error)
          if let message = expectedError {
            #expect(description.contains(message), "\(location): \(description)")
          } else {
            Issue.record("\(location): unexpected error: \(description)")
          }
        }
        checked += 1
      }
    }
    #expect(checked > 0, "\(name) has no examples")
  }
}
