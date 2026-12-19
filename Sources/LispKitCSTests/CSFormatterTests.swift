//
//  CSFormatterTests.swift
//  LispKitCSTests
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation
import Testing
import LispKit
@testable import LispKitCS

/// Formats `source` as a program; returns the formatted text or the errors.
func formatted(_ source: String, references: Bool = false, width: Int = 92) -> String {
  let result = translationContext.format(program: source,
                                         options: CSOptions(referencesEnabled: references),
                                         format: CSFormatOptions(lineWidth: width))
  return result.text ?? "errors: " + result.diagnostics.filter { $0.isError }
                                       .map { $0.message }.joined(separator: "; ")
}

/// Formats `source` as a formula.
func formattedFormula(_ source: String, width: Int = 92) -> String {
  let result = translationContext.format(formula: source,
                                         format: CSFormatOptions(lineWidth: width))
  return result.text ?? "errors"
}

/// Tests of the formatter. The examples are formatted and must keep their meaning: the
/// formatted program translates to the same LispKit expressions.
@Suite(.serialized) struct CSFormatterTests {

  /// Checks that formatting keeps the meaning of `source` and is idempotent.
  static func checkFormatting(_ source: String, references: Bool = false,
                              width: Int = 92) -> String {
    let text = formatted(source, references: references, width: width)
    #expect(!text.hasPrefix("errors:"), "\(text)")
    #expect(translation(text, references: references) ==
            translation(source, references: references))
    #expect(formatted(text, references: references, width: width) == text)
    return text
  }

  @Test(arguments: CSExamplesTests.examples)
  func examples(_ name: String) throws {
    let file = CSExamplesTests.directory
      .appendingPathComponent(name)
      .appendingPathExtension(CSContext.fileExtension)
    let source = try String(contentsOf: file, encoding: .utf8)
    let references = FileManager.default.fileExists(
      atPath: CSExamplesTests.directory.appendingPathComponent(name + ".csv").path)
    let text = CSFormatterTests.checkFormatting(source, references: references)
    // Comments are kept
    #expect(text.components(separatedBy: "//").count ==
            source.components(separatedBy: "//").count)
    if let dir = ProcessInfo.processInfo.environment["CS_FORMAT_OUTPUT"] {
      try? text.write(toFile: dir + "/" + name + ".lcs", atomically: true, encoding: .utf8)
    }
  }

  @Test func spacingAndSemicolons() {
    #expect(CSFormatterTests.checkFormatting("x := 1 + 2 * 3;y := f( x ,2 );\n") ==
            "x := 1 + 2 * 3\ny := f(x, 2)\n")
    #expect(CSFormatterTests.checkFormatting("a := 1\n\n\n\nb := 2") == "a := 1\n\nb := 2\n")
    // A statement starting with a sign needs a separator
    #expect(CSFormatterTests.checkFormatting("x := 1; -x") == "x := 1;\n-x\n")
    // Operator spellings and literals are kept
    #expect(CSFormatterTests.checkFormatting("p := a and not b or #t\nq := #x1F + 1e3\n") ==
            "p := a and not b or #t\nq := #x1F + 1e3\n")
  }

  @Test func blocks() {
    #expect(CSFormatterTests.checkFormatting("f(x) := { y := x; y * y }") ==
            "f(x) := { y := x; y * y }\n")
    #expect(CSFormatterTests.checkFormatting("f(x) := {\ny := x; y * y }") ==
            "f(x) := {\n  y := x\n  y * y\n}\n")
    #expect(CSFormatterTests.checkFormatting("while i < 10 do {i = i + 1}") ==
            "while i < 10 do { i = i + 1 }\n")
  }

  @Test func comments() {
    #expect(CSFormatterTests.checkFormatting("""
      // leading
      x := 1   // trailing
      /* block */ y := f(1, // inside
                         2)
      """) == """
      // leading
      x := 1   // trailing
      /* block */
      // inside
      y := f(1, 2)

      """)
    #expect(CSFormatterTests.checkFormatting("f() := {\n  x\n  // last\n}\n") ==
            "f() := {\n  x\n  // last\n}\n")
  }

  @Test func longLines() {
    let source = "result := compute(alpha, beta, gamma) + compute(delta, epsilon, zeta)"
    #expect(CSFormatterTests.checkFormatting(source, width: 40) == """
      result := compute(alpha, beta, gamma) +
                compute(delta, epsilon, zeta)

      """)
    #expect(CSFormatterTests.checkFormatting(
      "v := if a > b then something(a) else if a < b then other(b) else none()",
      width: 40) == """
      v :=
        if a > b then something(a)
        else if a < b then other(b)
        else none()

      """)
    #expect(CSFormatterTests.checkFormatting("xs := [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]",
                                             width: 24) == """
      xs := [1, 2, 3, 4, 5, 6,
             7, 8, 9, 10, 11,
             12]

      """)
  }

  @Test func formulas() {
    #expect(formattedFormula("B10 * ( 1 + B4)") == "B10 * (1 + B4)")
    #expect(formattedFormula("sum( A1:A3 ) // total") == "sum(A1:A3) // total")
    #expect(CSFormatterTests.checkFormatting("/* a */ x := 1\n") == "/* a */ x := 1\n")
    #expect(formattedFormula("1 +") == "errors")
  }

  @Test func errors() {
    #expect(formatted("x := (1 + ").hasPrefix("errors:"))
  }

  // MARK: - Conversion from CS to LispKit

  /// Converts `source` into LispKit syntax.
  static func lispkit(_ source: String, references: Bool = false) -> String {
    let result = translationContext.convert(program: source, from: .cs, to: .lispkit,
                                            options: CSOptions(referencesEnabled: references))
    return result.text ?? "errors: " + result.diagnostics.filter { $0.isError }
                                         .map { $0.message }.joined(separator: "; ")
  }

  /// Runs every example in LispKit syntax after converting it, and compares the output
  /// with the expected output of the CS program.
  @Test(arguments: CSExamplesTests.examples)
  func convertedExamples(_ name: String) throws {
    let file = CSExamplesTests.directory
      .appendingPathComponent(name)
      .appendingPathExtension(CSContext.fileExtension)
    let source = try String(contentsOf: file, encoding: .utf8)
    let expected = try String(
      contentsOf: CSExamplesTests.directory.appendingPathComponent("Output/" + name + ".txt"),
      encoding: .utf8)
    let csv = CSExamplesTests.directory.appendingPathComponent(name).appendingPathExtension("csv")
    let references = FileManager.default.fileExists(atPath: csv.path)
    let converted = CSFormatterTests.lispkit(source, references: references)
    #expect(!converted.hasPrefix("errors:"), "\(converted)")
    #expect(converted.components(separatedBy: ";").count >=
            source.components(separatedBy: "//").count)
    if let dir = ProcessInfo.processInfo.environment["CS_FORMAT_OUTPUT"] {
      try? converted.write(toFile: dir + "/" + name + ".scm", atomically: true, encoding: .utf8)
    }
    let (context, delegate) = makeTestContext()
    let cs = try CSContext.shared(in: context)
    let env = try hostEnvironment(of: cs)
    var options = CSOptions(syntax: .lispkit)
    if references {
      let workbook = try CSWorkbook(cs: cs, env: env)
      cs.defaultSheet = try workbook.addSheet(contentsOf: csv)
      options = .lispkitFormula
    }
    _ = try cs.eval(program: converted, options: options, in: env)
    #expect(delegate.output == expected)
  }

  @Test func toLispKit() {
    #expect(CSFormatterTests.lispkit("x := 1 + 2 + 3 // sum\nf(y) := y * x") ==
            "(define x (+ 1 2 3)) ; sum\n(define (f y) (* y x))\n")
    #expect(CSFormatterTests.lispkit("g(a, b = 2) := if a < b then a else if a == b then 0 else b") == """
      (define g
        (opt*-lambda (a (b 2))
          (cond ((cs-less? a b) a)
                ((cs-equal? a b) 0)
                (else b))))

      """)
    #expect(CSFormatterTests.lispkit("p := t.x\nq := v[2]\nv[0] = !p") ==
            "(define p (member-ref t 'x))\n(define q (cs-ref v 2))\n(cs-set! v 0 (not p))\n")
    #expect(CSFormatterTests.lispkit("h() := {\n  // one\n  a := 1\n  b := 2\n  a & b\n}") == """
      (define (h)
        ;; one
        (define a 1)
        (define b 2)
        (cs-append a b))

      """)
  }

  @Test func formulaToLispKit() {
    let result = translationContext.convert(formula: "B10 * (1 + B4)", from: .cs, to: .lispkit)
    #expect(result.text == "(* B10 (+ 1 B4))")
    let ranges = translationContext.convert(formula: "sum(Data.A1:A3) + $C$2", from: .cs,
                                            to: .lispkit)
    #expect(ranges.text == "(+ (sum Data.A1:A3) $C$2)")
  }

  // MARK: - Conversion from LispKit to CS

  /// Converts `source` from LispKit syntax into CS syntax.
  static func cs(_ source: String, references: Bool = false) -> String {
    let result = translationContext.convert(program: source, from: .lispkit, to: .cs,
                                            options: CSOptions(referencesEnabled: references))
    return result.text ?? "errors: " + result.diagnostics.filter { $0.isError }
                                         .map { $0.message }.joined(separator: "; ")
  }

  /// Converts every example into LispKit syntax and back, and runs the result.
  @Test(arguments: CSExamplesTests.examples)
  func roundTrips(_ name: String) throws {
    let file = CSExamplesTests.directory
      .appendingPathComponent(name)
      .appendingPathExtension(CSContext.fileExtension)
    let source = try String(contentsOf: file, encoding: .utf8)
    let expected = try String(
      contentsOf: CSExamplesTests.directory.appendingPathComponent("Output/" + name + ".txt"),
      encoding: .utf8)
    let csv = CSExamplesTests.directory.appendingPathComponent(name).appendingPathExtension("csv")
    let references = FileManager.default.fileExists(atPath: csv.path)
    let converted = CSFormatterTests.cs(CSFormatterTests.lispkit(source, references: references),
                                        references: references)
    #expect(!converted.hasPrefix("errors:"), "\(converted)")
    #expect(converted.components(separatedBy: "//").count >=
            source.components(separatedBy: "//").count)
    if let dir = ProcessInfo.processInfo.environment["CS_FORMAT_OUTPUT"] {
      try? converted.write(toFile: dir + "/" + name + ".back.lcs", atomically: true,
                           encoding: .utf8)
    }
    let (context, delegate) = makeTestContext()
    let cs = try CSContext.shared(in: context)
    let env = try hostEnvironment(of: cs)
    var options = CSOptions.program
    if references {
      let workbook = try CSWorkbook(cs: cs, env: env)
      cs.defaultSheet = try workbook.addSheet(contentsOf: csv)
      options = .formula
    }
    _ = try cs.eval(program: converted, options: options, in: env)
    #expect(delegate.output == expected)
  }

  static let handWritten = """
    ;;; A hand-written LispKit program

    (import (lispkit base))

    ;; Squares a number
    (define (square x) (* x x)) ; trailing

    (define-syntax swap!
      (syntax-rules ()
        ((_ a b) (let ((tmp a)) (set! a b) (set! b tmp)))))

    (define (classify n)
      ;; inside the body
      (cond ((< n 0) 'negative)
            ((= n 0) 'zero)   ; a comment in an expression
            (else 'positive)))

    (define (sum-to n)
      (let loop ((i 0) (acc 0))
        (if (> i n)
            acc
            (loop (+ i 1) (+ acc i)))))

    (define (f x)
      (let ((y (* x 2))
            (z (+ x 1)))
        (display (list y z))
        (newline)
        (+ y z)))

    (define (swap-test a b)
      (let ((a b) (b a))
        (list a b)))

    (define v (vector 1 2 3))
    (display (sum-to 10))
    (newline)
    (display (map (lambda (x) (square x)) '(1 2 3)))
    (newline)
    (when (> (f 3) 5) (display "big") (newline))
    (display (swap-test 1 2))
    (newline)
    """

  @Test func fromLispKit() {
    #expect(CSFormatterTests.cs(CSFormatterTests.handWritten) == """
      // A hand-written LispKit program

      import lispkit.base

      // Squares a number
      square(x) := x * x // trailing

      @(define-syntax swap! (syntax-rules () ((_ a b) (let ((tmp a)) (set! a b) (set! b tmp)))))

      // inside the body
      // a comment in an expression
      classify(n) := if n < 0 then 'negative else if n == 0 then 'zero else 'positive

      sum-to(n) := {
        loop(i, acc) := if i > n then acc else loop(i + 1, acc + i)
        loop(0, 0)
      }

      f(x) := {
        y := x * 2
        z := x + 1
        display([y, z])
        newline()
        y + z
      }

      swap-test(a, b) := ((a, b) => [a, b])(b, a)

      v := vector(1, 2, 3)
      display(sum-to(10))
      newline()
      display(map(x => square(x), '(1 2 3)))
      newline()
      if f(3) > 5 then {
        display("big")
        newline()
      }
      display(swap-test(1, 2))
      newline()

      """)
    let result = translationContext.convert(program: CSFormatterTests.handWritten,
                                            from: .lispkit, to: .cs)
    #expect(result.diagnostics.map { $0.message } ==
            ["`define-syntax` has no CS form; it is embedded with `@( … )`"])
  }

  /// The hand-written program prints the same in both syntaxes.
  @Test func fromLispKitRuns() throws {
    func run(_ source: String, _ syntax: CSSyntax) throws -> String {
      let (context, delegate) = makeTestContext()
      let cs = try CSContext.shared(in: context)
      let env = try hostEnvironment(of: cs)
      _ = try cs.eval(program: source, options: CSOptions(syntax: syntax), in: env)
      return delegate.output
    }
    let converted = CSFormatterTests.cs(CSFormatterTests.handWritten)
    #expect(try run(converted, .cs) == run(CSFormatterTests.handWritten, .lispkit))
  }

  @Test func formulaRoundTrips() {
    for (cs, lispkit) in [("B10 * (1 + B4)", "(* B10 (+ 1 B4))"),
                          ("sum(A1:A3) / count(Data.B*)", "(/ (sum A1:A3) (count Data.B*))"),
                          ("if $A$1 > 0 then \"yes\" else \"no\"", "(if (cs-greater? $A$1 0) \"yes\" \"no\")"),
                          ("[1, 2] & self", "(cs-append (list 1 2) (current-sheet))")] {
      #expect(translationContext.convert(formula: cs, from: .cs, to: .lispkit).text == lispkit)
      #expect(translationContext.convert(formula: lispkit, from: .lispkit, to: .cs).text == cs)
    }
    for (cs, lispkit) in [("m[k] ?? 0", "(?? (cs-ref m k) 0)"),
                          ("a ?? b ?? c", "(?? a b c)"),
                          ("(a ?? b) + 1", "(+ (?? a b) 1)"),
                          ("a ?? (b :: c)", "(?? a (cons b c))")] {
      #expect(translationContext.convert(formula: cs, from: .cs, to: .lispkit).text == lispkit)
    }
    #expect(translationContext.convert(formula: "(?? (cs-ref m k) 0)", from: .lispkit,
                                       to: .cs).text == "m[k] ?? 0")
    #expect(translationContext.convert(formula: "(+ (?? a b) (?? a (cons b c)))", from: .lispkit,
                                       to: .cs).text == "(a ?? b) + (a ?? b :: c)")
    // `<` becomes `<` in CS [M7]; `equal?` stays a call
    #expect(translationContext.convert(formula: "(and (< A1 2) (equal? B1 'x))", from: .lispkit,
                                       to: .cs).text == "A1 < 2 && equal?(B1, 'x)")
  }
}
