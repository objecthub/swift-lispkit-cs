//
//  CSRobustnessTests.swift
//  LispKitCSTests
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Testing
import LispKit
@testable import LispKitCS

/// Robustness of the scanner, parser and translator: truncated and randomly mutated
/// programs must not crash, must terminate, and must report diagnostics at positions
/// within the source.
@Suite(.serialized) struct CSRobustnessTests {
  /// Contexts of this suite; suites run in parallel and LispKit contexts are not
  /// thread-safe, so the contexts shared by other suites are not used here.
  let cs: CSContext
  let referenceCS: CSContext

  init() throws {
    let (context, delegate) = makeTestContext()
    let (referenceContext, referenceDelegate) = makeTestContext()
    retain(delegate, referenceDelegate)
    self.cs = try CSContext(context: context)
    self.referenceCS = try CSContext(context: referenceContext,
                                     options: CSOptions(referencesEnabled: true))
  }

  /// Snippets with constructs the tour does not cover
  static let snippets = [
    "x := '(a \"b)\" #\\( |c d| #| ) |# ; )\n e)",
    "f(xs...) := [x for x in xs if x > 0]",
    "#u8[b for b in bs while b != 0]",
    "m := [:]\nm[\"k\"] = #[1, 2]\nm.k",
    "for p = a then n(p) until d?(p) unless stop do { f(p); g() }",
    "try { f() } catch e if s?(e) => 1 catch e => 2 finally done()",
    "pattern Single(x) := Node(Empty(), x, Empty())",
    "record Circle(center, mutable radius) extends <Shape>",
    "match x { case [a, b, rest...] as l if a < b: l; case 'sym: 0; case (k): 1 }",
    "xs.filter(odd?)\n  .map(x => x * x)",
    "x := `odd name`; `a\\x41;b` := 1",
    "/* nested /* comment */ */ y := 1.5e3 + #x1F - 1/3 + 2.0 + 3.0i",
    "d := #date[2024-01-15T10:30:05.25Z]\ne := #date[2024-01-15 Europe/Zurich]",
    "t := #table[name, age: integer; \"Alice\", 34; \"Bob\", {}]",
    "s := @(let ((x 1)) (+ x 1))",
    "a < b <= c == true && not d || e ∧ ¬f",
    "(q, r) := floor/(17, 5); (a, b) = (b, a)",
  ]

  /// Spreadsheet formulas (parsed with references enabled)
  static let formulas = [
    "sum(A1:A10) / count(Data.B2:B20)",
    "sum(Self.Sales.amount) - sum(Budget.Costs.amount)",
    "average(C*) + max(*3) + $A$1",
    "[v * 2 for (id, v) in $A$1:$A$5 if !void?(v) && v > 0]",
  ]

  /// Token fragments used by the mutations
  static let fragments = [
    "(", ")", "[", "]", "{", "}", "#[", "#u8[", "#table[", "'(", "@(", "'", ",", ";", "\n",
    ":=", "=", "=>", "...", ".", ":", "::", "+", "-", " - ", "*", "^", "&", "<", "==", "!",
    "if", "then", "else", "for", "in", "do", "from", "to", "while", "until", "unless",
    "match", "case", "default", "switch", "try", "catch", "finally", "throw", "let",
    "record", "datatype", "pattern", "where", "extends", "import", "as", "only", "mutable",
    "x", "f(", "1", "2.5", "\"s", "\"str\"", "#\\a", "`", "#date[", "2024-01-15]", "/*",
    "*/", "//", "A1", "$B$2", ":C3", "Self", "true", "_", "−", "¬", "≤", "\u{0}", "é",
  ]

  /// The diagnostics of `source` must lie within the source and be limited in number.
  private func checkDiagnostics(_ diagnostics: [CSDiagnostic],
                                of source: String,
                                sourceLocation: SourceLocation = #_sourceLocation) {
    let lines = self.lineLengths(source)
    for diagnostic in diagnostics {
      for pos in [diagnostic.pos, diagnostic.end] {
        let valid = pos.line >= 1 && pos.line <= lines.count &&
                    pos.column >= 1 && pos.column <= lines[pos.line - 1] + 1
        #expect(valid, "\(diagnostic) at \(pos) is outside of \(lines) in \(source.debugDescription)",
                sourceLocation: sourceLocation)
        if !valid {
          return
        }
      }
      #expect(diagnostic.pos <= diagnostic.end, "\(diagnostic) ends before it starts",
              sourceLocation: sourceLocation)
      #expect(!diagnostic.message.isEmpty, sourceLocation: sourceLocation)
    }
    #expect(diagnostics.filter { $0.isError }.count <= 100, sourceLocation: sourceLocation)
  }

  /// The lengths of the lines of `source` in Unicode scalars, splitting lines like the
  /// scanner does (`\n`, `\r\n` and `\r`).
  private func lineLengths(_ source: String) -> [Int] {
    var lengths = [0]
    let chars = Array(source.unicodeScalars)
    var i = 0
    while i < chars.count {
      let ch = chars[i]
      if ch == "\n" || (ch == "\r" && (i + 1 == chars.count || chars[i + 1] != "\n")) {
        lengths.append(0)
      } else if ch != "\r" {
        lengths[lengths.count - 1] += 1
      }
      i += 1
    }
    return lengths
  }

  /// Parses and translates `source` as a program and checks the diagnostics.
  private func check(program source: String,
                     references: Bool = false,
                     sourceLocation: SourceLocation = #_sourceLocation) {
    let cs = references ? self.referenceCS : self.cs
    let result = cs.parse(program: source)
    let (_, diagnostics) = cs.translate(result)
    self.checkDiagnostics(result.diagnostics, of: source, sourceLocation: sourceLocation)
    self.checkDiagnostics(diagnostics, of: source, sourceLocation: sourceLocation)
  }

  /// Parses `source` as a formula and checks the diagnostics.
  private func check(formula source: String, sourceLocation: SourceLocation = #_sourceLocation) {
    let parser = CSParser(source: source, symbols: self.referenceCS.context.symbols,
                          referencesEnabled: true)
    let (_, diagnostics) = parser.parseFormula()
    self.checkDiagnostics(diagnostics, of: source, sourceLocation: sourceLocation)
  }

  private var corpus: [String] {
    return [CSParserTests.tour] + CSRobustnessTests.snippets
  }

  @Test func corpusIsValid() {
    for source in CSRobustnessTests.snippets {
      let (_, diagnostics) = self.cs.translate(self.cs.parse(program: source))
      #expect(!diagnostics.contains { $0.isError }, "\(source): \(diagnostics)")
    }
    for formula in CSRobustnessTests.formulas {
      let parser = CSParser(source: formula, symbols: self.referenceCS.context.symbols,
                            referencesEnabled: true)
      #expect(parser.parseFormula().1.isEmpty, "\(formula)")
    }
  }

  @Test func truncatedPrograms() {
    for source in self.corpus {
      let scalars = Array(source.unicodeScalars)
      for n in 0..<scalars.count {
        var prefix = String.UnicodeScalarView()
        prefix.append(contentsOf: scalars[..<n])
        self.check(program: String(prefix))
      }
    }
  }

  @Test func truncatedFormulas() {
    for source in CSRobustnessTests.formulas {
      let scalars = Array(source.unicodeScalars)
      for n in 0..<scalars.count {
        var prefix = String.UnicodeScalarView()
        prefix.append(contentsOf: scalars[..<n])
        self.check(formula: String(prefix))
        self.check(program: String(prefix), references: true)
      }
    }
  }

  @Test func mutatedPrograms() {
    var rng = SplitMix64(seed: 0x5EED_C0DE)
    let corpus = self.corpus + CSRobustnessTests.formulas
    for round in 0..<4000 {
      let source = corpus[round % corpus.count]
      let mutant = self.mutate(source, using: &rng)
      self.check(program: mutant, references: round % 2 == 0)
      if round % 4 == 1 {
        self.check(formula: mutant)
      }
    }
  }

  @Test func randomTokenSoup() {
    var rng = SplitMix64(seed: 42)
    let fragments = CSRobustnessTests.fragments
    for round in 0..<2000 {
      var source = ""
      for _ in 0..<Int.random(in: 1...40, using: &rng) {
        source += fragments.randomElement(using: &rng)!
        if Bool.random(using: &rng) {
          source += " "
        }
      }
      self.check(program: source, references: round % 2 == 0)
    }
  }

  /// Applies one to three random edits to `source`.
  private func mutate(_ source: String, using rng: inout SplitMix64) -> String {
    var chars = Array(source.unicodeScalars)
    for _ in 0..<Int.random(in: 1...3, using: &rng) {
      let i = chars.isEmpty ? 0 : Int.random(in: 0..<chars.count, using: &rng)
      switch Int.random(in: 0..<5, using: &rng) {
        case 0:   // delete a range
          let n = min(Int.random(in: 1...8, using: &rng), chars.count - i)
          chars.removeSubrange(i..<(i + n))
        case 1:   // insert a fragment
          let fragment = CSRobustnessTests.fragments.randomElement(using: &rng)!
          chars.insert(contentsOf: fragment.unicodeScalars, at: i)
        case 2:   // replace a character
          if i < chars.count {
            chars[i] = CSRobustnessTests.fragments.randomElement(using: &rng)!
                         .unicodeScalars.first!
          }
        case 3:   // duplicate a range
          let n = min(Int.random(in: 1...20, using: &rng), chars.count - i)
          chars.insert(contentsOf: chars[i..<(i + n)], at: i)
        default:  // swap two characters
          let j = chars.isEmpty ? 0 : Int.random(in: 0..<chars.count, using: &rng)
          if i < chars.count && j < chars.count {
            chars.swapAt(i, j)
          }
      }
    }
    var result = String.UnicodeScalarView()
    result.append(contentsOf: chars)
    return String(result)
  }

  /// The tour, fed to the REPL line by line, needs no explicit continuation: every
  /// incomplete line is detected as such.
  @Test func tourInRepl() throws {
    let (context, delegate) = makeTestContext()
    retain(delegate)
    let cs = try CSContext(context: context)
    let env = try cs.makeEnvironment()
    let repl = CSRepl(cs: cs, env: env)
    let prelude = """
      import (srfi.1 only fold)
      xs := [1, -2, 3]
      ys := [1, 2]
      names := ["Ann", "Bob"]
      sum(zs) := fold((z, acc) => z + acc, 0, zs)
      age(name) := 42
      """
    // Tables are not supported yet
    let tour = CSParserTests.tour.replacingOccurrences(
      of: "people := #table[name, age: integer; \"Alice\", 34; \"Bob\", {}]", with: "")
    for line in (prelude + "\n" + tour).split(separator: "\n",
                                                            omittingEmptySubsequences: false) {
      if case .error(let message) = repl.evaluate(line: String(line)) {
        Issue.record("line \(line.debugDescription): \(message)")
      }
    }
    #expect(!repl.isContinuing)
    #expect(repl.evaluate(line: "insert(Empty(), 1).element") == .value("1"))
  }
}

/// A small deterministic random number generator, so failures are reproducible
struct SplitMix64: RandomNumberGenerator {
  var state: UInt64

  init(seed: UInt64) {
    self.state = seed
  }

  mutating func next() -> UInt64 {
    self.state &+= 0x9E3779B97F4A7C15
    var z = self.state
    z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
    z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
    return z ^ (z >> 31)
  }
}
