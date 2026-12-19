//
//  CSEditorTests.swift
//  LispKitCSTests
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation
import Testing
@testable import LispKitCS

/// Analyzes the program `text`.
private func analyze(_ text: String, options: CSOptions = .program) -> CSSourceAnalysis {
  return CSSourceAnalysis(program: text, options: options, in: translationContext)
}

/// Analyzes the formula `text`.
private func analyze(formula text: String,
                     options: CSOptions = .formula) -> CSSourceAnalysis {
  return CSSourceAnalysis(formula: text, options: options, in: translationContext)
}

/// The highlighted ranges of `analysis` as `text:class` strings
private func highlights(_ analysis: CSSourceAnalysis) -> [String] {
  let text = analysis.source.text
  return analysis.highlights.map {
    "\(text[$0.range.range(in: text)]):\($0.syntaxClass.rawValue)"
  }
}

/// The text of `range`
private func text(_ analysis: CSSourceAnalysis, _ range: CSRange?) -> String? {
  guard let range = range else {
    return nil
  }
  return String(analysis.source.text[range.range(in: analysis.source.text)])
}

@Suite struct CSEditorTests {

  // MARK: - Source map

  @Test func sourceMapOffsets() {
    let map = CSSourceMap("a😀b\r\ncd\re\nf")
    #expect(map.lineCount == 4)
    #expect(map.utf16Length == 12)
    // `b` is the third scalar of line 1, after a surrogate pair
    #expect(map.utf16Offset(of: CSPosition(line: 1, column: 3)) == 3)
    #expect(map.position(atUTF16Offset: 3) == CSPosition(line: 1, column: 3))
    // An offset within the surrogate pair maps to the emoji
    #expect(map.position(atUTF16Offset: 2) == CSPosition(line: 1, column: 2))
    #expect(map.utf16Offset(of: CSPosition(line: 2, column: 1)) == 6)
    #expect(map.utf16Offset(of: CSPosition(line: 3, column: 1)) == 9)
    #expect(map.utf16Offset(of: CSPosition(line: 4, column: 1)) == 11)
    #expect(map.utf16Range(ofLine: 1) == 0..<4)
    #expect(map.utf16Range(ofLine: 2) == 6..<8)
    // Columns beyond the end of a line are clamped to the end of the line
    #expect(map.utf16Offset(of: CSPosition(line: 2, column: 9)) == 8)
    let range = map.range(from: CSPosition(line: 1, column: 2),
                          to: CSPosition(line: 2, column: 2))
    #expect(range.nsRange == NSRange(location: 1, length: 6))
    #expect(String(map.text[range.range(in: map.text)]) == "😀b\r\nc")
  }

  @Test func positionsMatchTheScanner() {
    let text = "x := \"ä😀\" // ü\n  /* 😀\n */ y := [1, 2]\r\nz"
    let analysis = analyze(text)
    for token in analysis.tokens {
      let range = analysis.source.range(from: token.pos, to: token.end)
      #expect(String(text[range.range(in: text)]) == token.lexeme)
    }
  }

  // MARK: - Highlighting

  @Test func highlightsProgram() {
    let analysis = analyze("""
      // Greeting
      greet(name, n = 1) := /* body */ {
        for i from 1 to n do {
          display("Hi " & name, #\\a, true)
        }
      }
      """)
    #expect(analysis.diagnostics.isEmpty)
    #expect(highlights(analysis) == [
      "// Greeting:comment", "greet:identifier", "(:punctuation", "name:identifier",
      ",:punctuation", "n:identifier", "=:operator", "1:number", "):punctuation",
      ":=:operator", "/* body */:comment", "{:punctuation", "for:keyword", "i:identifier",
      "from:contextualKeyword", "1:number", "to:contextualKeyword", "n:identifier",
      "do:keyword", "{:punctuation", "display:identifier", "(:punctuation", "\"Hi \":string",
      "&:operator", "name:identifier", ",:punctuation", "#\\a:character", ",:punctuation",
      "true:boolean", "):punctuation", "}:punctuation", "}:punctuation"
    ])
  }

  @Test func contextualKeywordsOnlyWhereTheParserUsesThem() {
    let analysis = analyze("""
      from := 1
      match x { case [a, _] as p: a }
      record Point(mutable x, y)
      """)
    let hs = highlights(analysis)
    #expect(hs.contains("from:identifier"))
    #expect(hs.contains("as:contextualKeyword"))
    #expect(hs.contains("mutable:contextualKeyword"))
    #expect(hs.contains("record:keyword"))
  }

  @Test func highlightsQuotedData() {
    let analysis = analyze("x := ['red, '[a, [b, 1]], c]")
    #expect(highlights(analysis) == [
      "x:identifier", ":=:operator", "[:punctuation", "':symbol", "red:symbol",
      ",:punctuation", "':symbol", "[:punctuation", "a:symbol", ",:punctuation",
      "[:punctuation", "b:symbol", ",:punctuation", "1:number", "]:punctuation",
      "]:punctuation", ",:punctuation", "c:identifier", "]:punctuation"
    ])
  }

  @Test func highlightsSchemeIslands() {
    let analysis = analyze("x := @(let ((y 2)) (* y \"s\")) + '(a #t 1)")
    #expect(highlights(analysis) == [
      "x:identifier", ":=:operator", "@:punctuation", "(:punctuation", "let:keyword",
      "(:punctuation", "(:punctuation", "y:identifier", "2:number", "):punctuation",
      "):punctuation", "(:punctuation", "*:identifier", "y:identifier", "\"s\":string",
      "):punctuation", "):punctuation", "+:operator", "':symbol", "(:punctuation",
      "a:symbol", "#t:boolean", "1:number", "):punctuation"
    ])
    #expect(analysis.bracketPairs.count == 5)
  }

  @Test func highlightsFormulaReferences() {
    let analysis = analyze(formula: "sum(B2:C9) * Data.A1 + date-time(#date[2026-12-19])")
    let hs = highlights(analysis)
    #expect(hs.contains("B2:C9:reference"))
    #expect(hs.contains("Data.A1:reference"))
    #expect(!hs.contains("Data:identifier"))
    #expect(hs.contains("#date[2026-12-19]:date"))
    #expect(analysis.diagnostics.isEmpty)
  }

  @Test func highlightsLispKitSyntax() {
    let analysis = analyze(formula: "(if (> A1 0) ; positive\n  (sqrt A1) 'none) #| x |#",
                           options: .lispkitFormula)
    #expect(highlights(analysis) == [
      "(:punctuation", "if:keyword", "(:punctuation", ">:identifier", "A1:reference",
      "0:number", "):punctuation", "; positive:comment", "(:punctuation",
      "sqrt:identifier", "A1:reference", "):punctuation", "':symbol", "none:symbol",
      "):punctuation", "#| x |#:comment"
    ])
    #expect(analysis.isComplete)
    #expect(analysis.diagnostics.isEmpty)
  }

  @Test func lispKitSyntaxErrors() {
    let incomplete = analyze(formula: "(+ 1 (* 2", options: .lispkitFormula)
    #expect(!incomplete.isComplete)
    #expect(incomplete.hasErrors)
    #expect(incomplete.unmatchedBrackets.count == 2)
    let unterminated = analyze(formula: "(string-length \"abc", options: .lispkitFormula)
    #expect(!unterminated.isComplete)
  }

  @Test func highlightsAreOrderedAndDisjoint() throws {
    let folder = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Examples")
    let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
      .filter { $0.hasSuffix(".lcs") }
    #expect(!files.isEmpty)
    for file in files {
      let text = try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
      let analysis = analyze(text, options: CSOptions(referencesEnabled: true))
      #expect(!analysis.hasErrors, "\(file): \(analysis.diagnostics)")
      #expect(analysis.unmatchedBrackets.isEmpty, "\(file)")
      var last = 0
      for h in analysis.highlights {
        #expect(h.range.utf16.lowerBound >= last, "\(file): \(h)")
        #expect(!h.range.isEmpty, "\(file): \(h)")
        last = h.range.utf16.upperBound
      }
      // Everything but whitespace is highlighted
      let covered = analysis.highlights.reduce(0) { $0 + $1.range.utf16.count }
      let nonSpace = text.utf16.count - text.unicodeScalars.filter {
        CSScanner.isWhitespace($0)
      }.reduce(0) { $0 + $1.utf16.count }
      #expect(covered >= nonSpace, "\(file)")
    }
  }

  @Test func syntaxClassAtOffset() {
    let analysis = analyze("x := 42 // c")
    #expect(analysis.syntaxClass(atUTF16Offset: 0) == .identifier)
    #expect(analysis.syntaxClass(atUTF16Offset: 1) == nil)
    #expect(analysis.syntaxClass(atUTF16Offset: 6) == .number)
    #expect(analysis.syntaxClass(atUTF16Offset: 10) == .comment)
  }

  // MARK: - Diagnostics

  @Test func diagnosticsHaveRanges() {
    let analysis = analyze("x := 1 +* 2\ny := 2x\nz := f(1, 2) := 3")
    #expect(analysis.hasErrors)
    for diagnostic in analysis.diagnostics {
      #expect(!diagnostic.range.isEmpty, "\(diagnostic)")
    }
    #expect(analysis.diagnostics.contains { text(analysis, $0.range) == "2x" })
  }

  @Test func translationErrorsAreReported() {
    let analysis = analyze("f() := { a := 1\n a := 2\n a }")
    #expect(analysis.diagnostics.contains { $0.isError && $0.message.contains("a") })
  }

  @Test func incompleteInput() {
    #expect(analyze("x := 1").isComplete)
    #expect(!analyze("x := (1 +").isComplete)
    #expect(!analyze("f(x) := {\n  x * 2").isComplete)
    #expect(!analyze("s := \"abc").isComplete)
    #expect(!analyze("/* comment").isComplete)
    #expect(!analyze(formula: "1 +").isComplete)
    let analysis = analyze("x := (1 +")
    let diagnostic = analysis.diagnostics.first { $0.atEndOfInput }
    #expect(diagnostic?.range.utf16.lowerBound == 9)
  }

  // MARK: - Brackets

  @Test func matchesBrackets() {
    let analysis = analyze("f(x) := #[x, {y: [1, (2)]}]")
    #expect(analysis.unmatchedBrackets.isEmpty)
    // `(` at offset 1 matches `)` at offset 3, from either side of the bracket
    #expect(analysis.matchingBracket(atUTF16Offset: 1)?.utf16 == 3..<4)
    #expect(analysis.matchingBracket(atUTF16Offset: 3)?.utf16 == 1..<2)
    #expect(analysis.matchingBracket(atUTF16Offset: 4)?.utf16 == 1..<2)
    // `#[` is one bracket
    #expect(text(analysis, analysis.matchingBracket(atUTF16Offset: 8)) == "]")
    #expect(analysis.matchingBracket(atUTF16Offset: 26)?.utf16 == 8..<10)
    #expect(analysis.matchingBracket(atUTF16Offset: 5) == nil)
  }

  @Test func reportsUnmatchedBrackets() {
    let analysis = analyze("x := [1, (2]\ny := 3)")
    let unmatched = analysis.unmatchedBrackets.map { text(analysis, $0)! }
    #expect(unmatched == ["(", ")"])
    #expect(text(analysis, analysis.bracketPairs.first?.close) == "]")
  }

  // MARK: - Indentation

  @Test func indentsLines() {
    let analysis = analyze("""
      f(x) := {
      y := [1,
      2]
      if x > 0 then
      y
      else
      w
      z := x +
      1
      }
      g := 1
      """)
    #expect(analysis.diagnostics.isEmpty)
    let levels = (1...analysis.source.lineCount).map { analysis.indentationLevel(ofLine: $0) }
    #expect(levels == [0, 1, 2, 1, 2, 1, 2, 1, 2, 0, 0])
  }

  @Test func indentsAfterIncompleteInput() {
    let analysis = analyze("f(x) := {\n  g(x,\n")
    #expect(analysis.indentationLevel(ofLine: 2) == 1)
    #expect(analysis.indentationLevel(ofLine: 3) == 2)
  }
}
