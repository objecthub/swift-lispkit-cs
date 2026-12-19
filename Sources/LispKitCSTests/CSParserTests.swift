//
//  CSParserTests.swift
//  LispKitCSTests
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Testing
import LispKit
@testable import LispKitCS

@Suite(.serialized) struct CSParserTests {

  static let tour = """
    import lispkit.base, (srfi.1 only fold, reduce)

    // Records and member access
    record Point(x, mutable y)
    norm(p) := sqrt(p.x ^ 2 + p.y ^ 2)
    p := Point(3, 4)
    p.y = 5

    // Functions, lambdas and conditionals
    fib(n) := if n < 2 then n else fib(n - 1) + fib(n - 2)
    squares := map(x => x * x, [1, 2, 3, 4])
    greet(name, greeting = "Hello") := greeting & ", " & name & "! You are " & age(name) & "."

    // Blocks with definitions after expressions, loops and multiple values
    report(xs) := {
      total := 0
      for x in xs if x > 0 do total = total + x
      display(total)
      average := total / length(xs)
      average
    }
    (q, r) := floor/(17, 5)
    for i from 0 below 10 by 2, x in squares while x < 10 do display([i, x])

    // Collections and comprehensions
    v := #[1, 2, 3]
    v[0] = 10
    odd-squares := [x * x for x in xs if odd?(x)]
    pairs := [[x, y] for x in xs for y in ys if x != y]
    index := [name: string-length(name) for name in names]
    total := sum(x * x for x in xs)

    // Switch and error handling
    size(n) := switch n {
      case 0: "none"
      case 1, 2, 3: "few"
      default: "many"
    }
    safe-div(a, b) := try a / b catch err => 0
    check(x) := if x < 0 then throw ['negative, x] else x

    // Algebraic datatypes and pattern matching
    datatype Tree {
      case Empty()
      case Node(left, element, right) where Tree?(left) && Tree?(right)
    }
    insert(t, x) := match t {
      case Empty():
        Node(Empty(), x, Empty())
      case Node(l, e, r) if x < e:
        Node(insert(l, x), e, r)
      case Node(l, e, r):
        Node(l, e, insert(r, x))
    }
    sum-list(xs) := match xs { case []: 0; case x :: rest: x + sum-list(rest) }

    // Tables (immutable data frames)
    people := #table[name, age: integer; "Alice", 34; "Bob", {}]

    // Dates
    due := #date[2024-03-31]
    overdue?(d) := d < #date[2024-01-15T09:00 Europe/Zurich]
    """

  @Test func tourParses() {
    #expect(parseDiagnostics(CSParserTests.tour, warnings: true) == [])
    let parser = CSParser(source: CSParserTests.tour, symbols: testSymbols)
    #expect(parser.parseProgram().statements.count == 26)
  }

  @Test func formulas() {
    let formulas = [
      "sum(A1:A10) / count(Data.B2:B20)",
      "sum(self.Sales.amount) - sum(Budget.Costs.amount)",
      "average(C*) + max(*3)",
      "[v * 2 for (id, v) in $A$1:$A$5 if !void?(v) && v > 0]"
    ]
    for formula in formulas {
      let diagnostics = CSDiagnostics()
      let parser = CSParser(source: formula, symbols: testSymbols,
                            referencesEnabled: true, diagnostics: diagnostics)
      let (expr, _) = parser.parseFormula()
      #expect(expr != nil)
      #expect(diagnostics.all == [], "\(formula)")
    }
  }

  @Test func lineBreaks() {
    // Binary operators at the start of a line continue the statement (N3)
    #expect(parseDiagnostics("x := 1\n  + 2") == [])
    #expect(parseDiagnostics("x := a\n  && b") == [])
    // `else`, `catch`, `.` and `extends` continue the statement
    #expect(parseDiagnostics("x := if a then b\nelse c") == [])
    #expect(parseDiagnostics("x := try f()\ncatch e => 0") == [])
    #expect(parseDiagnostics("x := obj\n  .member\n  .other") == [])
    #expect(parseDiagnostics("record P3(z)\n  extends <P>") == [])
    // Unfinished constructs (N2)
    #expect(parseDiagnostics("if a\n then b\n else c") == [])
    #expect(parseDiagnostics("for x in\n xs do\n f(x)") == [])
    #expect(parseDiagnostics("let x := 1,\n y := 2\nin x + y") == [])
    // Line breaks inside parentheses and brackets do not separate statements (N1)
    #expect(parseDiagnostics("f(1,\n2)\n[1,\n2]") == [])
    #expect(parseDiagnostics("f({ a\n b })") == [])
    // A call or index on the next line is a new statement
    #expect(translation("f\n(1)") == "f\n1")
    // N4: a line starting with a sign after a complete statement
    #expect(parseDiagnostics("x := a\n-b").count == 1)
    #expect(parseDiagnostics("x := a\n-b")[0].hasPrefix("2:1: a line starting with `-`"))
    #expect(parseDiagnostics("x := a\n(-b)") == [])
    #expect(parseDiagnostics("x := a;\n-b") == [])
    // Statements on one line need a separator
    #expect(parseDiagnostics("x := 1 y := 2").count == 1)
  }

  @Test func whitespaceRules() {
    // W1: binary operators need spaces on both sides
    #expect(parseDiagnostics("x := (a)*(b)").count == 1)
    // `a+b` is an identifier (L1)
    #expect(translation("a+b") == "a+b")
    #expect(parseDiagnostics("x := a +b").count == 1)
    #expect(parseDiagnostics("x := a + -b") == [])
    #expect(parseDiagnostics("x:=1").count == 1)
    // W2: no spaces around `.`
    #expect(parseDiagnostics("p .x").count == 1)
    #expect(parseDiagnostics("p. x").count == 1)
    #expect(parseDiagnostics("f(xs ...)").count == 1)
  }

  @Test func coverGrammars() {
    #expect(parseDiagnostics("f(a, b = 1) := a + b") == [])
    #expect(parseDiagnostics("f(a, b = 1)").count == 1)
    #expect(parseDiagnostics("f(a = 1, b) := a + b").count == 1)
    #expect(parseDiagnostics("(a, b) => a + b") == [])
    #expect(parseDiagnostics("() => 1") == [])
    #expect(parseDiagnostics("x := ()").count == 1)
    #expect(parseDiagnostics("(a, b) = (b, a)") == [])
    #expect(parseDiagnostics("f(x) = 1").count == 1)
    #expect(parseDiagnostics("1 := 2").count == 1)
    #expect(parseDiagnostics("f(a, a) := a").count == 1)
    #expect(parseDiagnostics("if x = 1 then 2").count == 1)
  }

  @Test func operators() {
    #expect(parseDiagnostics("a == b == c").count == 1)
    #expect(parseDiagnostics("a < b <= c") == [])
    #expect(parseDiagnostics("not a == b") == [])
    #expect(parseDiagnostics("x := 1 + if a then 1 else 2").count == 1)
    #expect(parseDiagnostics("a ?? b ?? c < d") == [])
    #expect(parseDiagnostics("a ??b").count == 1)
  }

  @Test func imports() {
    #expect(parseDiagnostics("import lispkit.base, (srfi.1 only fold, reduce)") == [])
    #expect(parseDiagnostics("import (a.b prefix p- except x)") == [])
    #expect(parseDiagnostics("import (a.b rename x as y, z as w)") == [])
    #expect(parseDiagnostics("import (a.b)").count == 1)
    #expect(translation("import lispkit.datatype, (lispkit.match only `match`)") ==
            "(import (lispkit datatype) (only (lispkit match) match))")
    #expect(parseDiagnostics("{ import a.b }").count == 1)
  }

  @Test func patterns() {
    #expect(parseDiagnostics("match x { case [a, b, rest...]: a case (y): 0 case 'a, -1: 1 }")
            == [])
    #expect(parseDiagnostics("match x { case a :: b :: []: a case Node(_, v as w, _): w }")
            == [])
    #expect(parseDiagnostics("match x { case [a, rest..., b]: a }").count == 1)
    #expect(parseDiagnostics("match x { case 1 :: 2: a }").count == 1)
    #expect(parseDiagnostics("match x { case [a], b: a }").count == 1)
    #expect(parseDiagnostics("pattern Leaf(x) := Node(Empty(), x, Empty())") == [])
    // Warning for a variant name used as a variable pattern
    #expect(parseDiagnostics("datatype T { case Empty() }\nmatch x { case Empty: 0 }",
                             warnings: true).count == 1)
  }

  @Test func recovery() {
    // Three independent errors are all reported, and parsing continues after each
    let errors = parseDiagnostics("""
      x := 1 +
      y := (2 * )
      z := [1, 2
      w := 4
      """)
    // The trailing `+` continues the first statement on the next line
    #expect(errors.count == 2)
    #expect(errors[0].hasPrefix("2:3:"))
    let three = parseDiagnostics("a := 1 ++ 2\nb := f(,)\nc := }\nd := 4")
    #expect(three.count == 3)
    #expect(three.map { $0.prefix(2) } == ["1:", "2:", "3:"])
  }

  @Test func incompleteInput() {
    let cases = ["f(1, 2", "x := {", "if a then", "\"abc", "/* comment", "match x {"]
    for source in cases {
      let parser = CSParser(source: source, symbols: testSymbols)
      #expect(parser.parseProgram().isIncomplete, "\(source)")
    }
    let parser = CSParser(source: "f(1, 2))", symbols: testSymbols)
    let result = parser.parseProgram()
    #expect(result.hasErrors && !result.isIncomplete)
  }

  /// Semantic errors are reported once, at the offending occurrence.
  @Test func semanticErrors() {
    let cases: [(String, String)] = [
      ("x := { y := 1; y := 2; y }", "1:16: `y` is defined twice in the same body"),
      ("z := let a := 1, a := 2 in a", "1:18: `a` is defined twice in the same body"),
      ("f() := { import srfi.1; 1 }", "1:10: `import` is only allowed at the top level"),
      ("g := (a, b, a) => a", "1:13: parameter `a` occurs twice"),
      ("(a, a) := values(1, 2)", "1:5: variable `a` occurs twice"),
      ("record R(a, b, a)", "1:16: field `a` occurs twice"),
      ("datatype U { case A(x, x) }", "1:24: `x` occurs twice"),
      ("datatype T { case A(); case A(x) }", "1:29: variant `A` is defined twice"),
      ("match v { case [x, y, x]: x }", "1:23: pattern variable `x` occurs twice"),
      ("match v { case B(x) :: x: 0 }", "1:24: pattern variable `x` occurs twice"),
      ("match v { case [x] as x: 0 }", "1:23: pattern variable `x` occurs twice"),
      ("match v { case [_, _]: 0 }", ""),
      ("pattern P(x) := B(x, x)", "1:22: pattern variable `x` occurs twice"),
      ("for (k, k) in m do 1", "1:9: loop variable `k` occurs twice"),
      ("for i from 0, i in xs do 1", "1:15: loop variable `i` occurs twice"),
      ("[1 for i in xs, j = 0 then j, i from 1]", "1:31: loop variable `i` occurs twice"),
      ("[[x, y] for x in xs for x in ys]", ""),
      ("d := #date[2024-02-30]", "1:6: invalid day 30 in date literal"),
      ("d := #date[2024-01-15 Nowhere/City]",
       "1:6: unknown time zone `Nowhere/City` in date literal"),
      ("d := #date[2024-01-15T10:00 CET]", ""),
      ("1 = 2", "1:1: invalid assignment target"),
    ]
    for (source, expected) in cases {
      let diagnostics = translationDiagnostics(source)
      #expect(diagnostics == (expected.isEmpty ? [] : [expected]), "\(source)")
    }
  }
}
