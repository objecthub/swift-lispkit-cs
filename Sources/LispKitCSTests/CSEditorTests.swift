//
//  CSEditorTests.swift
//  LispKitCSTests
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation
import LispKit
import Testing
@testable import LispKitCS

/// Analyzes the program `text`.
private func analyze(_ text: String,
                     options: CSOptions = .program,
                     in cs: CSContext = translationContext) -> CSSourceAnalysis {
  return CSSourceAnalysis(program: text, options: options, in: cs)
}

/// Analyzes the formula `text`.
private func analyze(formula text: String,
                     options: CSOptions = .formula,
                     in cs: CSContext = translationContext) -> CSSourceAnalysis {
  return CSSourceAnalysis(formula: text, options: options, in: cs)
}

/// A CS context of its own and an environment with the default libraries; tests that
/// evaluate code cannot share a context, since they run in parallel
private func makeEnvironment() throws -> (CSContext, Env) {
  let cs = try CSContext.shared(in: makeTestContext().0)
  return (cs, try cs.makeEnvironment())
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
      "// Greeting:comment", "greet:definition", "(:punctuation", "name:parameter",
      ",:punctuation", "n:parameter", "=:operator", "1:number", "):punctuation",
      ":=:operator", "/* body */:comment", "{:punctuation", "for:keyword", "i:definition",
      "from:contextualKeyword", "1:number", "to:contextualKeyword", "n:parameter",
      "do:keyword", "{:punctuation", "display:identifier", "(:punctuation", "\"Hi \":string",
      "&:operator", "name:parameter", ",:punctuation", "#\\a:character", ",:punctuation",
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
    #expect(hs.contains("from:definition"))
    #expect(hs.contains("as:contextualKeyword"))
    #expect(hs.contains("mutable:contextualKeyword"))
    #expect(hs.contains("record:keyword"))
  }

  @Test func highlightsQuotedData() {
    let analysis = analyze("x := ['red, '[a, [b, 1]], c]")
    #expect(highlights(analysis) == [
      "x:definition", ":=:operator", "[:punctuation", "':symbol", "red:symbol",
      ",:punctuation", "':symbol", "[:punctuation", "a:symbol", ",:punctuation",
      "[:punctuation", "b:symbol", ",:punctuation", "1:number", "]:punctuation",
      "]:punctuation", ",:punctuation", "c:identifier", "]:punctuation"
    ])
  }

  @Test func highlightsSchemeIslands() {
    let analysis = analyze("x := @(let ((y 2)) (* y \"s\")) + '(a #t 1)")
    #expect(highlights(analysis) == [
      "x:definition", ":=:operator", "@:punctuation", "(:punctuation", "let:keyword",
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
    #expect(analysis.syntaxClass(atUTF16Offset: 0) == .definition)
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

  // MARK: - Names

  /// The UTF-16 offset of the `n`th occurrence of `pattern` in the text of `analysis`, plus
  /// `delta`
  private func offset(_ analysis: CSSourceAnalysis,
                      _ pattern: String,
                      _ n: Int = 1,
                      _ delta: Int = 0) -> Int {
    var range = analysis.source.text.startIndex..<analysis.source.text.endIndex
    var found = analysis.source.text.startIndex
    for _ in 0..<n {
      guard let match = analysis.source.text.range(of: pattern, range: range) else {
        Issue.record("`\(pattern)` not found")
        return 0
      }
      found = match.lowerBound
      range = analysis.source.text.index(after: found)..<analysis.source.text.endIndex
    }
    return analysis.source.text.utf16.distance(from: analysis.source.text.startIndex,
                                               to: found) + delta
  }

  private func names(_ bindings: [CSSourceAnalysis.Binding]) -> [String] {
    return bindings.map { $0.name }
  }

  private static let sample = """
    greet(name, n = 1 + 2) := {
      total := n * 2
      for i from 1 to total do display(name & i)
    }
    record Point(x, y)
    datatype Tree { case Leaf(); case Node(l, v, r) where l != r }
    size(t) := match t { case Leaf(): 0; case Node(l, _, r) as whole: size(l) + 1 + size(r) }
    sq := (z) => z * z
    """

  @Test func collectsBindings() {
    let analysis = analyze(CSEditorTests.sample)
    #expect(analysis.diagnostics.isEmpty)
    #expect(analysis.topLevelBindings.map { "\($0.signature ?? $0.name):\($0.kind)" } == [
      "greet(name, n = 1 + 2):function", "Point(x, y):constructor", "<Point>:type",
      "Point?(x):function", "<Tree>:type", "Tree?(x):function", "Leaf():constructor",
      "Node(l, v, r):constructor", "size(t):function", "sq(z):function"
    ])
    #expect(analysis.bindings.filter { !$0.isTopLevel }.map { "\($0.name):\($0.kind)" } == [
      "name:parameter", "n:parameter", "total:variable", "i:variable", "l:parameter",
      "v:parameter", "r:parameter", "t:parameter", "l:variable", "r:variable",
      "whole:variable", "z:parameter"
    ])
    #expect(text(analysis, analysis.topLevelBindings[0].range) == "greet")
  }

  @Test func highlightsNames() {
    let analysis = analyze(CSEditorTests.sample)
    let classes: Set<CSSourceAnalysis.SyntaxClass> = [.definition, .parameter, .constructor]
    #expect(analysis.highlights.filter { classes.contains($0.syntaxClass) }.map {
      "\(text(analysis, $0.range)!):\($0.syntaxClass.rawValue)"
    } == [
      "greet:definition", "name:parameter", "n:parameter", "total:definition", "n:parameter",
      "i:definition", "name:parameter", "Point:definition", "Tree:definition",
      "Leaf:definition", "Node:definition", "l:parameter", "v:parameter", "r:parameter",
      "l:parameter", "r:parameter", "size:definition", "t:parameter", "t:parameter",
      "Leaf:constructor", "Node:constructor", "l:definition", "r:definition",
      "whole:definition", "sq:definition", "z:parameter", "z:parameter", "z:parameter"
    ])
  }

  @Test func findsDefinitions() {
    let analysis = analyze("""
      x := 1
      f(x) := x + 1
      g() := x * f(x)
      h := [x for x in [1, 2]]
      """)
    // The parameter `x` shadows the global `x`
    #expect(analysis.definition(atUTF16Offset: offset(analysis, "x + 1"))?.start ==
            CSPosition(line: 2, column: 3))
    #expect(analysis.definition(atUTF16Offset: offset(analysis, "x * f"))?.start ==
            CSPosition(line: 1, column: 1))
    // At the end of a name
    #expect(analysis.definition(atUTF16Offset: offset(analysis, "f(x)\nh", 1, 1))?.start ==
            CSPosition(line: 2, column: 1))
    #expect(analysis.binding(atUTF16Offset: offset(analysis, "x for"))?.kind == .variable)
    #expect(analysis.definition(atUTF16Offset: offset(analysis, "x for"))?.start ==
            CSPosition(line: 4, column: 13))
    #expect(analysis.definition(atUTF16Offset: offset(analysis, "[1, 2]")) == nil)
    let global = analysis.occurrences(atUTF16Offset: 0).map { $0.start }
    #expect(global == [CSPosition(line: 1, column: 1), CSPosition(line: 3, column: 8),
                       CSPosition(line: 3, column: 14)])
    let param = analysis.occurrences(atUTF16Offset: offset(analysis, "x) :=")).map { $0.start }
    #expect(param == [CSPosition(line: 2, column: 3), CSPosition(line: 2, column: 9)])
  }

  @Test func occurrencesOfLibraryNames() {
    let analysis = analyze("display(1)\nf(display) := display(2)\ndisplay('display)")
    let occurrences = analysis.occurrences(atUTF16Offset: 0).map { $0.start }
    #expect(occurrences == [CSPosition(line: 1, column: 1), CSPosition(line: 3, column: 1)])
  }

  @Test func scopesOfBodies() {
    let analysis = analyze("""
      f(p) := {
        a := 1
        print(a)
        b := a
        b
      }
      after := 2
      """)
    // `b` is defined after an expression: it is visible from its definition on
    #expect(names(analysis.visibleBindings(atUTF16Offset: offset(analysis, "print"))) ==
            ["a", "p", "f", "after"])
    #expect(names(analysis.visibleBindings(atUTF16Offset: offset(analysis, "b\n}"))) ==
            ["b", "a", "p", "f", "after"])
    #expect(names(analysis.visibleBindings(atUTF16Offset: offset(analysis, "}"))) ==
            ["b", "a", "p", "f", "after"])
    #expect(names(analysis.visibleBindings(atUTF16Offset: offset(analysis, "}", 1, 1))) ==
            ["f", "after"])
  }

  @Test func scopesOfLoopsAndMatches() {
    let analysis = analyze("""
      xs := [y * 2 for y in [1, 2] if y > 0]
      m := match xs { case [a, b]: a + b; case _: 0 }
      w := try 1 / 0 catch e => e
      """)
    #expect(names(analysis.visibleBindings(atUTF16Offset: offset(analysis, "y * 2"))) ==
            ["y", "xs", "m", "w"])
    #expect(names(analysis.visibleBindings(atUTF16Offset: offset(analysis, "a + b"))) ==
            ["a", "b", "xs", "m", "w"])
    #expect(names(analysis.visibleBindings(atUTF16Offset: offset(analysis, "0 }"))) ==
            ["xs", "m", "w"])
    #expect(names(analysis.visibleBindings(atUTF16Offset: offset(analysis, "e => e", 1, 5))) ==
            ["e", "xs", "m", "w"])
  }

  @Test func scopesOfIncompleteCode() {
    let analysis = analyze("f(x) := {\n  y := x\n  ")
    #expect(names(analysis.visibleBindings(atUTF16Offset: analysis.source.utf16Length)) ==
            ["y", "x", "f"])
    let formula = analyze(formula: "let a := 1 in a + ")
    #expect(names(formula.visibleBindings(atUTF16Offset: formula.source.utf16Length)) ==
            ["a"])
  }

  // MARK: - Completion

  private func completions(_ analysis: CSSourceAnalysis,
                           at offset: Int,
                           in env: Env? = nil) -> [String] {
    return analysis.completions(atUTF16Offset: offset, in: env).items.map { $0.insertText }
  }

  @Test func completesNames() throws {
    let (cs, env) = try makeEnvironment()
    let analysis = analyze("""
      total := 1
      f(tally, t = 2) := {
        tea := ta
      }
      """, in: cs)
    let c = analysis.completions(atUTF16Offset: offset(analysis, "ta\n", 1, 2), in: env)
    #expect(c.prefix == "ta")
    #expect(text(analysis, c.range) == "ta")
    // Locals first; the name being defined is left out
    #expect(c.items.first.map { "\($0.insertText):\($0.kind)" } == "tally:parameter")
    #expect(!c.items.contains { $0.name == "tea" })
    #expect(c.items.contains { $0.name == "table-ref" && $0.kind == .function })
    #expect(c.items.allSatisfy { $0.name.lowercased().hasPrefix("ta") })
    // Everything after `:=`, with keywords
    let all = completions(analysis, at: offset(analysis, "ta\n"), in: env)
    #expect(Array(all.prefix(5)) == ["tea", "tally", "t", "total", "f"])
    #expect(all.contains("cs-append"))
    #expect(all.contains("if"))
    #expect(!all.contains("`if`"))
    #expect(Set(all).count == all.count)
    // Signatures
    let fc = analysis.completions(atUTF16Offset: offset(analysis, "ta\n"), in: env)
    #expect(fc.items.first { $0.name == "f" }?.detail == "f(tally, t = 2)")
  }

  @Test func completesEnvironmentNames() throws {
    let (cs, env) = try makeEnvironment()
    let analysis = analyze("x := list-t", in: cs)
    let items = analysis.completions(atUTF16Offset: 11, in: env).items
    #expect(items.map { $0.name }.contains("list-tail"))
    #expect(items.allSatisfy { $0.name.hasPrefix("list-t") })
    #expect(items.first { $0.name == "list-tail" }?.kind == .function)
    // Names that are no words are completed with backquotes
    let ops = analyze("y := `+", in: cs)
    let plus = ops.completions(atUTF16Offset: 7, in: env)
    #expect(plus.prefix == "`+")
    #expect(plus.items.map { $0.insertText }.contains("`+`"))
    let syntax = analyze("z := def", in: cs)
    #expect(syntax.completions(atUTF16Offset: 8, in: env).items
              .first { $0.name == "define" }?.kind == .syntax)
  }

  @Test func completesNothingInLiterals() {
    for text in ["s := \"ab", "// ab", "/* ab */", "x := 12", "q := 'ab", "q := '[a, b"] {
      let analysis = analyze(text)
      let offset = text == "/* ab */" ? 5 : analysis.source.utf16Length
      #expect(analysis.completions(atUTF16Offset: offset).items.isEmpty, "\(text)")
    }
  }

  @Test func completesNoMembers() throws {
    let (cs, env) = try makeEnvironment()
    let member = analyze("p := q.x", in: cs)
    #expect(member.completions(atUTF16Offset: 8, in: env).items.isEmpty)
  }

  @Test func completesLibraries() {
    let analysis = analyze("import lispkit.da")
    let c = analysis.completions(atUTF16Offset: 17)
    #expect(c.prefix == "lispkit.da")
    #expect(c.items.map { $0.name }.contains("lispkit.datatype"))
    #expect(c.items.allSatisfy { $0.kind == .library })
    let sets = analyze("import (srfi.1 only fold), (lispkit.gv")
    #expect(completions(sets, at: sets.source.utf16Length) == ["lispkit.gvector"])
    let names = analyze("import (srfi.1 only fo")
    #expect(!completions(names, at: names.source.utf16Length).contains("srfi.1"))
    let second = analyze("import lispkit.json,\n  srfi.")
    #expect(completions(second, at: second.source.utf16Length).contains("srfi.1"))
  }

  private final class TestSheet: CSSheet {
    override var name: String {
      return "Data"
    }
    override var tableNames: [String] {
      return ["Sales", "Stock"]
    }
  }

  @Test func completesTables() throws {
    let (cs, env) = try makeEnvironment()
    try cs.bind(sheet: TestSheet(), in: env)
    let analysis = analyze(formula: "sum(Data.Sa", in: cs)
    #expect(completions(analysis, at: 11, in: env) == ["Sales"])
    #expect(completions(analysis, at: 9, in: env) == ["Sales", "Stock"])
    let sheets = analyze(formula: "Dat", in: cs)
    #expect(sheets.completions(atUTF16Offset: 3, in: env).items
              .first { $0.name == "Data" }?.kind == .sheet)
    let lispkit = analyze(formula: "(sum Data.St", options: .lispkitFormula, in: cs)
    #expect(completions(lispkit, at: 12, in: env) == ["Data.Stock"])
  }

  @Test func completesLispKitSyntax() throws {
    let (cs, env) = try makeEnvironment()
    let analysis = analyze(formula: "(+ (list-t", options: .lispkitFormula, in: cs)
    let c = analysis.completions(atUTF16Offset: 10, in: env)
    #expect(c.prefix == "list-t")
    #expect(c.items.map { $0.insertText }.contains("list-tail"))
    let string = analyze(formula: "(f \"list-t", options: .lispkitFormula, in: cs)
    #expect(string.completions(atUTF16Offset: 10, in: env).items.isEmpty)
  }
}
