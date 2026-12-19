//
//  CSEvalTests.swift
//  LispKitCSTests
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import Testing
import LispKit
@testable import LispKitCS

/// End-to-end tests: CS programs are parsed, translated and evaluated with the prelude.
@Suite(.serialized) final class CSEvalTests {
  let delegate: TestDelegate
  let cs: CSContext
  let env: Env

  init() throws {
    let (context, delegate) = makeTestContext()
    self.delegate = delegate
    self.cs = try CSContext.shared(in: context)
    self.env = try hostEnvironment(of: self.cs)
  }

  /// Evaluates `source` and returns the result in LispKit's written form.
  func run(_ source: String) throws -> String {
    return try self.cs.eval(program: source, in: self.env).description
  }

  /// Evaluates `source` and returns the result in CS's written form [F9].
  func written(_ source: String) throws -> String {
    return self.cs.printer.write(try self.cs.eval(program: source, in: self.env))
  }

  /// Evaluates Scheme code in the test environment and returns the result in LispKit's
  /// written form.
  func scheme(_ source: String) -> String {
    return self.cs.context.evaluator.execute { machine in
      try machine.eval(str: source, sourceId: SourceManager.consoleSourceId, in: self.env)
    }.description
  }

  func fails(_ source: String) -> Bool {
    do {
      _ = try self.cs.eval(program: source, in: self.env)
      return false
    } catch {
      return true
    }
  }

  @Test func arithmetic() throws {
    #expect(try run("1 + 2 * 3") == "7")
    #expect(try run("1 / 3") == "1/3")
    #expect(try run("2 ^ 10") == "1024")
    #expect(try run("-7 % 3") == "2")
    #expect(try run("-7 rem 3") == "-1")
    #expect(try run("-2 ^ 2") == "-4")
    #expect(try run("inf > 1e300") == "#t")
  }

  @Test func functions() throws {
    #expect(try run("fact(n) := if n == 0 then 1 else n * fact(n - 1)\nfact(20)") ==
            "2432902008176640000")
    #expect(try run("f(a, b = 10) := a + b\nf(1) + f(1, 2)") == "14")
    #expect(try run("g(xs...) := length(xs)\ng(1, [2, 3]...)") == "3")
    #expect(try run("g(xs...) := length(xs)\ng(#[1, 2]...)") == "2")
    #expect(try run("map(x => x * x, [1, 2, 3])") == "(1 4 9)")
    #expect(try run("((a, b) => a - b)(5, 3)") == "2")
    #expect(try run("let x := 2, y := x + 1 in x * y") == "6")
    #expect(try run("h() := { a := 1; a = a + 1; b := a * 10; b }\nh()") == "20")
    #expect(try run("(q, r) := floor/(17, 5)\n[q, r]") == "(3 2)")
    #expect(try run("(a, b) := (1, 2)\n(a, b) = (b, a)\na * 10 + b") == "21")
  }

  @Test func equalityAndOrdering() throws {
    #expect(try run("1 == 1.0") == "#t")
    #expect(try run("[1, 2] == [1.0, 2]") == "#t")
    #expect(try run("#[1, 2] == @(vector 1 2)") == "#t")
    #expect(try run("['a: 1] == ['a: 1.0]") == "#t")
    #expect(try run("\"a\" != \"b\"") == "#t")
    #expect(try run("1 < 2.5 < 3") == "#t")
    #expect(try run("1 < 3 <= 2") == "#f")
    #expect(try run("\"B\" < \"a\"") == "#t")
    #expect(try run("nan < 1 || nan >= 1") == "#f")
    #expect(try run("#date[2024-01-01] < #date[2024-02-01]") == "#t")
    #expect(fails("1 < \"a\""))
    #expect(fails("true < false"))
  }

  @Test func concatenation() throws {
    #expect(try run("\"Total: \" & 42") == "\"Total: 42\"")
    #expect(try run("\"ok: \" & true") == "\"ok: true\"")
    #expect(try run("[1, 2] & [3]") == "(1 2 3)")
    #expect(try run("(#[1] & #[2]) == #[1, 2]") == "#t")
    #expect(try run("[1, \"a\"] & \"x\"") == "\"[1, \\\"a\\\"]x\"")
  }

  @Test func indexing() throws {
    #expect(try run("xs := [1, 2, 3]\nxs[1]") == "2")
    #expect(try run("v := #[1, 2, 3]\nv[0] = 10\nv[0] + v[2]") == "13")
    #expect(try run("\"abc\"[2]") == "#\\c")
    #expect(try run("m := ['a: 1, \"b\": 2]\nm.a + m[\"b\"]") == "3")
    #expect(try run("m := [:]\nm.x = 5\nm[\'x] = m.x + 1\nm.x") == "6")
    #expect(try run("cs-ref([1], 5, 0)") == "0")
    #expect(fails("[1, 2][2]"))
    #expect(fails("[1, 2][-1]"))
    #expect(fails("xs := [1]\nxs[0] = 2"))
    // Missing keys of maps yield void
    #expect(try run("void?(['a: 1].b)") == "#t")
    #expect(try run("void?(['a: 1]['b])") == "#t")
    #expect(try run("cs-ref(['a: 1], 'b, 0)") == "0")
  }

  @Test func defaults() throws {
    #expect(try run("m := ['a: 1]\nm['a] ?? 0") == "1")
    #expect(try run("m := ['a: 1]\nm['b] ?? 0") == "0")
    #expect(try run("m := ['a: 1]\nm.b ?? m.c ?? 3") == "3")
    #expect(try run("false ?? 1") == "#f")
    #expect(try run("[] ?? 1") == "()")
    // The right operand is only evaluated if needed
    #expect(try run("1 ?? (throw 'no)") == "1")
    #expect(fails("{} ?? (throw 'yes)"))
    // Precedence: tighter than comparisons, looser than `::` and arithmetic
    #expect(try run("m := [:]\nm['x] ?? 1 < 2") == "#t")
    #expect(try run("m := [:]\n(m['x] ?? 1) + 1") == "2")
    #expect(try run("m := [:]\nm['x] ?? 1 + 1") == "2")
    #expect(try run("m := [:]\nm['x] ?? 1 :: []") == "(1)")
    // Out-of-range indices are still errors
    #expect(fails("[1, 2][2] ?? 0"))
  }

  @Test func collections() throws {
    #expect(try run("[x * x for x in [1, 2, 3, 4] if odd?(x)]") == "(1 9)")
    #expect(try run("[[x, y] for x in [1, 2] for y in [1, 2] if x != y]") == "((1 2) (2 1))")
    #expect(try run("#[x for x from 0 below 3] == #[0, 1, 2]") == "#t")
    #expect(try run("#u8[x for x from 1 to 3]") == "#u8(1 2 3)")
    #expect(try run("[xs... for xs in [[1, 2], [3]]]") == "(1 2 3)")
    #expect(try run("m := [x: x * x for x from 1 to 3]\nm[3]") == "9")
    #expect(try run("length(x for x in [1, 2, 3] if x > 1)") == "2")
    #expect(try run("[c for c in \"abc\"]") == "(#\\a #\\b #\\c)")
    #expect(try run("[1, [2, 3]..., 4]") == "(1 2 3 4)")
  }

  @Test func loops() throws {
    #expect(try run("s := 0\nfor i from 1 to 10 do s = s + i\ns") == "55")
    #expect(try run("s := 0\nfor i from 10 to 1 by -3 do s = s + i\ns") == "22")
    #expect(try run("s := 0\nfor i from 0 below 10 by 2, x in [1, 2, 3] do s = s + i * x\ns") ==
            "16")
    #expect(try run("s := 0\nfor x in [1, 2, 3, 4] unless stop do { if x > 2 then stop()\n" +
                    "s = s + x }\ns") == "3")
    #expect(try run("s := 0\nfor x in [5, 6, 1, 7] while x > 2 do s = s + x\ns") == "11")
    #expect(try run("s := 0\nfor p = 1 then p * 2 until p > 100 do s = s + p\ns") == "127")
    #expect(try run("s := 0\nfor (k, v) in ['a: 1, 'b: 2] do s = s + v\ns") == "3")
    #expect(try run("i := 0\nwhile i < 5 do i = i + 1\ni") == "5")
    #expect(try run("i := 0\nwhile true unless brk do { i = i + 1; if i == 3 then brk() }\ni") ==
            "3")
    #expect(fails("for i from 1 to 2 by 0 do i"))
  }

  @Test func errors() throws {
    #expect(try run("try error(\"boom\") catch e => error-object-message(e)") == "\"boom\"")
    #expect(try run("try throw 42 catch e if string?(e) => 0 catch e => e + 1") == "43")
    // Errors thrown by primitives are caught as well
    #expect(try run("try 1 / 0 catch e => 0") == "0")
    #expect(try run("try car(1) catch e => error-object?(e)") == "#t")
    #expect(try run("log := []\ntry log = 1 :: log finally log = 2 :: log\nlog") == "(2 1)")
    #expect(try run("r := try throw 1 catch x if x == 2 => 0 catch y => y + 1\nr") == "2")
    #expect(fails("throw 'oops"))
  }

  @Test func switches() throws {
    #expect(try run("switch 2 { case 1: \"a\" case 2, 3: \"b\" default: \"c\" }") == "\"b\"")
    #expect(try run("switch 2.0 { case 2: \"two\" }") == "\"two\"")
    #expect(try run("switch 9 { case 1: \"a\" default: x := 1; x + 1 }") == "2")
    #expect(try run("void?(switch 9 { case 1: 1 })") == "#t")
  }

  @Test func records() throws {
    _ = try run("""
      record Point(x, mutable y)
      record Point3D(z) extends <Point>
      """)
    #expect(try run("p := Point(1, 2)\np.y = 5\np.x + p.y") == "6")
    #expect(try run("Point?(Point3D(1, 2, 3))") == "#t")
    #expect(try run("q := Point3D(1, 2, 3)\nq.x + q.y + q.z") == "6")
    #expect(try run("match Point3D(1, 2, 3) { case Point(a, b): a + b }") == "3")
    #expect(try run("match Point3D(1, 2, 3) { case Point3D(a, b, c): a * b * c }") == "6")
    #expect(try run("match 5 { case Point(a, b): 0 default: 1 }") == "1")
    #expect(try run("Point(1, 2)[1]") == "2")
    #expect(fails("p := Point(1, 2)\np.x = 5"))
    #expect(fails("Point(1, 2).w"))
    #expect(fails("Point(1)"))
  }

  @Test func datatypes() throws {
    _ = try run("""
      datatype Tree {
        case Leaf()
        case Node(left, value, right) where Tree?(left) && Tree?(right)
      }
      size(t) := match t {
        case Leaf(): 0
        case Node(l, _, r): size(l) + 1 + size(r)
      }
      insert(t, x) := match t {
        case Leaf(): Node(Leaf(), x, Leaf())
        case Node(l, e, r) if x < e: Node(insert(l, x), e, r)
        case Node(l, e, r): Node(l, e, insert(r, x))
      }
      pattern Single(x) := Node(Leaf(), x, Leaf())
      """)
    #expect(try run("size(insert(insert(insert(Leaf(), 5), 2), 8))") == "3")
    #expect(try run("match Single(4) { case Node(_, v, _): v }") == "4")
    #expect(try run("match Node(Leaf(), 1, Leaf()) { case Single(v): v default: 0 }") == "1")
    #expect(fails("Node(1, 2, 3)"))
    #expect(fails("match Leaf() { case Node(_, v, _): v }"))
  }

  @Test func matching() throws {
    #expect(try run("match [1, 2] { case [a]: a case [a, b]: a + b }") == "3")
    #expect(try run("match [1, 2, 3] { case x :: rest: rest }") == "(2 3)")
    #expect(try run("match [1, 2, 3] { case [x, rest...]: x }") == "1")
    #expect(try run("match [1, 2] { case [a, _] as whole: whole }") == "(1 2)")
    #expect(try run("match [[1, 2], 3] { case [[a, b] as p, c]: [p, c] }") == "((1 2) 3)")
    #expect(try run("match 3 { case 1, 3: \"odd\" default: \"other\" }") == "\"odd\"")
    #expect(try run("match [2, 1] { case [x, 1], [1, x]: x }") == "2")
    #expect(try run("match 5 { case n if n > 3: \"big\" case _: \"small\" }") == "\"big\"")
    #expect(try run("match 'b { case 'a: 1 case 'b: 2 }") == "2")
    #expect(try run("k := 7\nmatch 7 { case (k): \"k\" default: \"other\" }") == "\"k\"")
    #expect(try run("match 1.0 { case 1: \"exact\" default: \"other\" }") == "\"other\"")
    #expect(try run("match 5 { case [a]: a default: 0 }") == "0")
    #expect(try run("match [] { case [xs...]: xs }") == "()")
    #expect(try run("match 5 { case [xs...]: xs default: 0 }") == "0")
    #expect(try run("match 1 :: 2 { case [a, r...]: r default: 0 }") == "0")
    #expect(try run("match 1 :: 2 { case a :: r: r }") == "2")
    #expect(fails("match 3 { case 1: 0 }"))
  }

  @Test func hygiene() throws {
    #expect(try run("list := 5\n[1, 2]") == "(1 2)")
    #expect(try run("cons := 1\n1 :: []") == "(1)")
    #expect(try run("cs-equal? := 0\n1 == 1") == "#t")
    #expect(try run("make-iterator := 0\n[x for x in [1, 2]]") == "(1 2)")
    #expect(try run("list") == "5")
  }

  @Test func literals() throws {
    #expect(try run("'(a b)") == "(a b)")
    #expect(try run("@(+ 1 2)") == "3")
    #expect(try run("date-time?(#date[2024-03-31])") == "#t")
    #expect(try run("date-time-hour(#date[2024-01-15T09:30 UTC])") == "9")
    #expect(try run("void?({})") == "#t")
  }

  @Test func imports() throws {
    #expect(try run("import (srfi.1 only xcons)\nxcons(1, 2)") == "(2 . 1)")
  }

  @Test func printing() throws {
    #expect(try run("cs-string([1, \"a\", 'b, #[true], 1 :: 2])") ==
            "\"[1, \\\"a\\\", b, #[true], 1 :: 2]\"")
    _ = try run("cs-display(\"hi\")\ncs-write(\"hi\")")
    #expect(self.delegate.output == "hi\"hi\"")
  }

  /// CS programs see the public part of the prelude, but not the helpers that only code
  /// generated from CS syntax uses.
  @Test func userEnvironment() throws {
    for name in ["cs-equal?", "cs-less?", "cs-append", "cs-write", "cs-display", "cs-string",
                 "cs-ref", "member-ref", "make-iterator", "cs-register-datatype!", "inf",
                 "nan"] {
      #expect(try run("procedure?(`\(name)`) || number?(`\(name)`)") == "#t", "\(name)")
    }
    for name in ["cs-end?", "cs-car", "cs-cdr", "cs-check-step", "cs-in-bound?", "cs-spread",
                 "cs-reverse-append", "cs-gvector-add-all!", "cs-record-constructor",
                 "cs-register-record!", "cs-write-string", "cs-display-string",
                 "cs-type-id", "cs-variant-name"] {
      #expect(fails("`\(name)`"), "\(name)")
    }
    // The mappings still work, and users can define the names of helpers themselves
    #expect(try run("`cs-end?` := 1\n[x for x in [1, 2] if x > `cs-end?`]") == "(2)")
  }

  /// An uncaught exception ends the evaluation of a program, also in a statement that is
  /// not the last one, and also if the raised object is not an error object.
  @Test func uncaughtExceptions() throws {
    #expect(fails("z := 5; throw 3; z"))
    #expect(fails("x := throw 42"))
    #expect(fails("error(\"bad\"); 1"))
    #expect(fails("1 / 0; 1"))
    _ = try? run("cs-display(1); throw 2; cs-display(3)")
    #expect(self.delegate.output == "1")
    do {
      _ = try run("throw ['a, 1]")
      Issue.record("expected an error")
    } catch let error as RuntimeError {
      #expect(self.cs.printableDescription(of: error) == "[error] uncaught exception: (a 1)")
    }
    #expect(try run("try throw 1 catch e => e + 1") == "2")
    #expect(try run("exit(7); throw 1") == "7")
  }

  /// Call traces omit the procedures that evaluate top-level expressions and the
  /// procedures that `throw` leaves behind.
  @Test func callTraces() throws {
    _ = try run("f(x) := x / 0\ng(x) := f(x) + 1\nh() := { throw 'oops; 1 }\nk() := h() + 1")
    func description(_ source: String) -> String {
      do {
        _ = try run(source)
        return "no error"
      } catch let error as RuntimeError {
        // Procedure names include an id unless LispKit's simplified descriptions are on
        return self.cs.printableDescription(of: error)
                 .replacingOccurrences(of: "@[0-9]+", with: "", options: .regularExpression)
      } catch {
        return "\(error)"
      }
    }
    #expect(description("g(1)") == "[eval error] division by zero\ncall trace: (/ …), (f 1), (g 1)")
    #expect(description("1 + g(1)") ==
            "[eval error] division by zero\ncall trace: (/ …), (f 1), (g 1)")
    #expect(description("1 / 0") == "[eval error] division by zero\ncall trace: (/ …)")
    #expect(description("k()") == "[error] uncaught exception: oops\ncall trace: (h), (k)")
    #expect(description("throw 'oops") == "[error] uncaught exception: oops")
    #expect(description("error(\"bad $0\", 3)") == "[error] bad 3")
  }

  /// The tour of GrammarReview.md, after definitions of the names it uses without
  /// defining them.
  @Test func tourEvaluates() throws {
    let tour = CSParserTests.tour
    _ = try run("""
      import (srfi.1 only fold)
      xs := [1, -2, 3]
      ys := [1, 2]
      names := ["Ann", "Bob"]
      sum(zs) := fold((z, acc) => z + acc, 0, zs)
      age(name) := 42
      """ + "\n" + tour)
    // The for loop at the top level of the tour displays its pairs
    #expect(self.delegate.output == "(0 1)(2 4)(4 9)")
    #expect(try run("norm(p) == sqrt(34)") == "#t")
    #expect(try run("fib(20)") == "6765")
    #expect(try run("squares") == "(1 4 9 16)")
    #expect(try run("greet(\"Ann\")") == "\"Hello, Ann! You are 42.\"")
    #expect(try run("report([1, -2, 3])") == "4/3")
    #expect(try run("[q, r]") == "(3 2)")
    #expect(try run("[v[0], v[1], v[2]]") == "(10 2 3)")
    #expect(try run("odd-squares") == "(1 9)")
    #expect(try run("pairs") == "((1 2) (-2 1) (-2 2) (3 1) (3 2))")
    #expect(try run("index[\"Ann\"] + index[\"Bob\"]") == "6")
    #expect(try run("total") == "14")
    #expect(try run("[size(0), size(2), size(7)]") == "(\"none\" \"few\" \"many\")")
    #expect(try run("[safe-div(1, 0), safe-div(6, 3)]") == "(0 2)")
    #expect(try run("try check(-1) catch e => e") == "(negative -1)")
    #expect(try run("check(5)") == "5")
    #expect(try run("t := fold((x, t) => insert(t, x), Empty(), [5, 2, 8])\nt.element") == "5")
    #expect(try run("sum-list([1, 2, 3])") == "6")
    #expect(try run("[overdue?(due), overdue?(#date[2023-12-24])]") == "(#f #t)")
    #expect(try written("people") == "#table[name, age; \"Alice\", 34; \"Bob\", {}]")
  }

  @Test func tables() throws {
    _ = try run("""
      people := #table[name, age: integer, member;
                       "Alice", 34, true;
                       "Bob",   {}, {};
                       "Carol", 29, false]
      """)
    // Access: rows are lists, columns growable vectors; void is the missing value
    #expect(try written("people[1]") == "[\"Bob\", {}, {}]")
    #expect(try written("people.age") == "#[34, {}, 29]")
    #expect(try written("people[\"member\"]") == "#[true, {}, false]")
    #expect(try written("people['name][2]") == "\"Carol\"")
    #expect(try run("people[1][2] == {} && people[2][2] == false") == "#t")
    // Iteration and comprehensions
    #expect(try written("[r[0] for r in people if r[2] == true]") == "[\"Alice\"]")
    #expect(try written("#table[x, square; [i, i * i] for i from 1 to 3]") ==
            "#table[x, square; 1, 1; 2, 4; 3, 9]")
    #expect(try written("xs := [1, 2]\n#table[a, b; xs...; 3, 4]") ==
            "#table[a, b; 1, 2; 3, 4]")
    // Equality ignores column types, `&` appends rows
    #expect(try run("#table[a; 1; {}] == #table[a: double; 1.0; {}]") == "#t")
    #expect(try run("#table[a; 1] == #table[b; 1]") == "#f")
    #expect(try run("#table[a; 1] == #table[a; 1; 2]") == "#f")
    #expect(try written("#table[a; 1] & #table[a; 2]") == "#table[a; 1; 2]")
    // Conversions: rationals become doubles, symbols strings, vectors lists
    #expect(try written("#table[a, b, c; 1/2, 'x, #[1, 2]]") ==
            "#table[a, b, c; 0.5, \"x\", [1, 2]]")
    // Printing: column types only where inference differs; names that are not identifiers
    #expect(try written("#table[a: integer, b: double, c: boolean]") ==
            "#table[a: integer, b: double, c]")
    #expect(try written("#table[a: string, b; {}, 1]") == "#table[a: string, b; {}, 1]")
    #expect(try written("#table[o: object, \"first name\", `if`; ['k :: 1], \"A\", 2]") ==
            "#table[o: object, \"first name\", \"if\"; [k :: 1], \"A\", 2]")
    #expect(try written("#table[d: date; #date[2024-01-15T10:30 Europe/Zurich]] == " +
                        "#table[d; #date[2024-01-15T10:30 Europe/Zurich]]") == "true")
    // The REPL writes one row per line and abbreviates long tables
    let squares = try self.cs.eval(program: "#table[x; [i] for i from 1 to 25]", in: self.env)
    let repl = self.cs.printer.replForm(squares, maxTableRows: 2)
    #expect(repl == "#table[x;\n       1;\n       2\n       /* 23 more rows */]")
    // Tables are immutable; invalid values and indices are errors
    #expect(fails("people[0] = []"))
    #expect(fails("people.age = #[]"))
    #expect(fails("people[3]"))
    #expect(fails("people.height"))
    #expect(fails("people[1.5]"))
    #expect(fails("#table[a; false; 1]"))
    #expect(fails("#table[a: string; false]"))
    #expect(fails("#table[a: boolean; 1]"))
    #expect(fails("#table[a; #\\c]"))
    #expect(fails("#table[a; 1; \"x\"]"))
    #expect(fails("xs := [1]\n#table[a, b; xs...]"))
    #expect(fails("#table[a; i for i from 1 to 3]"))
    #expect(fails("#table[a; 1] & #table[b; 1]"))
  }

  @Test func tableProcedures() throws {
    _ = try run("""
      people := #table[name, age: integer; "Alice", 34; "Bob", {}; "Carol", 29]
      """)
    #expect(try written("[table?(people), table?([]), table-size(people), table-columns(people)]")
            == "[true, false, 3, [\"name\", \"age\"]]")
    #expect(try written("table-rows(people)") ==
            "[[\"Alice\", 34], [\"Bob\", {}], [\"Carol\", 29]]")
    #expect(try written("make-table(['a, \"b\"], [[1, 2], #[3, 4]], ['a: 'double])") ==
            "#table[a, b; 1.0, 2; 3.0, 4]")
    #expect(try written("table-filter(people, r => r[1] != {} && r[1] > 30)") ==
            "#table[name, age; \"Alice\", 34]")
    #expect(try written("table-select(people, ['age])") == "#table[age; 34; {}; 29]")
    #expect(try written("table-sort(people, \"age\" :: 'descending)") ==
            "#table[name, age; \"Alice\", 34; \"Carol\", 29; \"Bob\", {}]")
    #expect(try written("table-sort(people, 'name)") ==
            "#table[name, age; \"Alice\", 34; \"Bob\", {}; \"Carol\", 29]")
    #expect(try written("table-with-column(people, \"score\", #[1.5, 2, {}])") ==
            "#table[name, age, score; \"Alice\", 34, 1.5; \"Bob\", {}, 2.0; " +
            "\"Carol\", 29, {}]")
    #expect(try written("table-append(people, table-filter(people, r => r[1] == 29))") ==
            "#table[name, age; \"Alice\", 34; \"Bob\", {}; \"Carol\", 29; \"Carol\", 29]")
    #expect(fails("make-table([\"a\"], [[1]], ['a: 'float])"))
    #expect(fails("table-with-column(people, \"x\", [false, 1, 2])"))
  }

  /// Tables are data frames: Scheme code uses tables created in CS, and CS code uses data
  /// frames created in Scheme [F11].
  @Test func tablesFromScheme() throws {
    _ = try run("people := #table[name, age: integer; \"Alice\", 34; \"Bob\", {}]")
    #expect(scheme("""
      (import (lispkit data-frame))
      (list (data-frame? people)
            (data-frame-row-count people)
            (data-frame-column-types people)
            (data-frame-ref people 0 "age")
            (data-frame-ref people 1 "age")
            (data-frame-missing? people 1 "age")
            (eq? (data-frame-ref people 1 "age" (void)) (void)))
      """) == "(#t 2 ((\"name\" . string) (\"age\" . integer)) 34 #f #t #t)")
    // The procedures that CS syntax maps to work from Scheme, too
    #expect(scheme("""
      (list (cs-ref people 0)
            (member-ref people 'name)
            (cs-equal? people (cs-table '("name" "age") (list (list "Alice" 34)
                                                              (list "Bob" (void))) '()))
            (cs-string people))
      """) == "((\"Alice\" 34) #g(\"Alice\" \"Bob\") #t " +
              "\"#table[name, age; \\\"Alice\\\", 34; \\\"Bob\\\", {}]\")")
    // A data frame created in Scheme, with `#f` for missing values
    _ = scheme("""
      (define scores
        (rows->data-frame '("name" "score") '(("Alice" 1.5) ("Bob" #f))))
      """)
    #expect(try written("scores") == "#table[name, score; \"Alice\", 1.5; \"Bob\", {}]")
    #expect(try run("scores[1][1] == {} && scores.score[0] == 1.5") == "#t")
    #expect(try written("[r[0] for r in scores]") == "[\"Alice\", \"Bob\"]")
  }

  @Test func syntaxErrors() {
    do {
      _ = try self.cs.eval(program: "x := 1 +", in: self.env)
      Issue.record("expected a syntax error")
    } catch let error as RuntimeError {
      #expect(error.pos.line == 1)
      #expect(error.message.contains("expected"))
    } catch {
      Issue.record("unexpected error \(error)")
    }
  }

  @Test func loading() throws {
    let manager = FileManager.default
    let dir = manager.temporaryDirectory.appendingPathComponent("cs-load-" + UUID().uuidString)
    try manager.createDirectory(at: dir.appendingPathComponent("sub"),
                                withIntermediateDirectories: true)
    defer {
      try? manager.removeItem(at: dir)
    }
    func write(_ name: String, _ text: String) throws {
      try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    try write("sub/lib.lcs", """
      import (srfi.1 only fold)
      double(x) := x * 2
      cs-load(path(source-directory(), "more"))
      "loaded"
      """)
    try write("sub/more.lcs", "triple(x) := 3 * x")
    try write("defs.lcs", "loaded-x := 1")
    try write("other.lcs", "loaded-y := 7")
    try write("empty.lcs", "")
    try write("bad.lcs", "a := 1\nb := (\n")
    try write("throws.lcs", "loaded-c := 1\nthrow ['oops, loaded-c]\nloaded-d := 2")
    let p = dir.path
    // Definitions and imports of the loaded file are visible in the caller's environment;
    // `source-directory()` is the directory of the loaded file
    #expect(try run("cs-load(\"\(p)/sub/lib.lcs\")") == "\"loaded\"")
    #expect(try run("[double(21), triple(2), fold(`+`, 0, [1, 2])]") == "(42 6 3)")
    // `.lcs` is optional; a file ending with a definition, or an empty file, returns void
    #expect(try run("cs-load(\"\(p)/defs\")") == "#<void>")
    #expect(try run("loaded-x") == "1")
    #expect(try run("cs-load(\"\(p)/empty\")") == "#<void>")
    // An explicit environment
    #expect(try run("e := environment('(lispkit base))\ncs-load(\"\(p)/other\", e)\n" +
                    "eval('`loaded-y`, e)") == "7")
    #expect(fails("loaded-y"))
    // An uncaught exception ends the loading
    #expect(try run("try cs-load(\"\(p)/throws\") catch e => e") == "(oops 1)")
    #expect(try run("loaded-c") == "1")
    #expect(fails("loaded-d"))
    // Syntax errors are reported with their position in the loaded file
    do {
      _ = try self.cs.eval(program: "cs-load(\"\(p)/bad\")", in: self.env)
      Issue.record("expected a syntax error")
    } catch let error as RuntimeError {
      #expect(error.pos.line == 3)
      #expect(error.message.contains("expected an expression"))
      #expect(self.cs.printableDescription(of: error).contains("bad.lcs"))
    }
    #expect(fails("a"))
    // Missing files
    do {
      _ = try self.cs.eval(program: "cs-load(\"\(p)/missing\")", in: self.env)
      Issue.record("expected an error")
    } catch let error as RuntimeError {
      #expect(self.cs.printableDescription(of: error)
                .hasPrefix("[error] cs-load: cannot find file \"\(p)/missing\""))
    }
  }

  /// There is one CS context per LispKit context; references are enabled per call.
  @Test func sharedContextAndOptions() throws {
    #expect(try CSContext.shared(in: self.cs.context) === self.cs)
    // In programs, `A1` is an identifier by default; in formulas, it is a reference (and
    // references are not supported by this host)
    #expect(try run("A1 := 3\nA1 + 1") == "4")
    #expect(try self.cs.eval(formula: "A1 + 1", options: .program, in: self.env)
              .description == "4")
    #expect(throws: RuntimeError.self) {
      try self.cs.eval(formula: "A1 + 1", in: self.env)
    }
    #expect(throws: RuntimeError.self) {
      try self.cs.eval(program: "A1 + 1", options: .formula, in: self.env)
    }
    // `cs-load` parses a file with the options of the code that loads it
    let file = FileManager.default.temporaryDirectory
      .appendingPathComponent("cs-options-" + UUID().uuidString + ".lcs")
    try "A1 * 2".write(to: file, atomically: true, encoding: .utf8)
    defer {
      try? FileManager.default.removeItem(at: file)
    }
    #expect(try run("cs-load(\"\(file.path)\")") == "6")
    #expect(throws: RuntimeError.self) {
      try self.cs.eval(formula: "cs-load(\"\(file.path)\")", in: self.env)
    }
  }

  /// CS code is evaluated in LispKit's interaction environment by default; environments
  /// created with `makeEnvironment` are separate.
  @Test func environments() throws {
    let context = self.cs.context
    #expect(try self.cs.environment.environment === context.environment)
    // Scheme's `load` defines into the interaction environment
    let file = FileManager.default.temporaryDirectory
      .appendingPathComponent("cs-env-" + UUID().uuidString + ".scm")
    try "(define (scheme-twice x) (* 2 x))".write(to: file, atomically: true, encoding: .utf8)
    defer {
      try? FileManager.default.removeItem(at: file)
    }
    _ = try self.cs.eval(program: "load(\"\(file.path)\")")
    #expect(try self.cs.eval(program: "scheme-twice(21)").description == "42")
    // CS definitions are visible to Scheme code in the interaction environment
    _ = try self.cs.eval(program: "cs-thrice(x) := 3 * x")
    #expect(try self.cs.eval(program: "eval('(cs-thrice 5), interaction-environment())")
              .description == "15")
    // A separate environment sees neither
    let separate = try self.cs.makeEnvironment()
    #expect(throws: RuntimeError.self) {
      try self.cs.eval(program: "cs-thrice(1)", in: separate)
    }
    _ = try self.cs.eval(program: "cs-thrice := 0", in: separate)
    #expect(try self.cs.eval(program: "cs-thrice(2)").description == "6")
  }

  /// The default environment only has `(lispkit cs)`; CS syntax needs no other library, and
  /// the host chooses the procedures that CS code can call by name.
  @Test func minimalEnvironment() throws {
    let cs = try CSContext.shared(in: makeTestContext().0)
    let program = """
      record Point(x, y)
      datatype Tree {
        case Leaf()
        case Node(l, v, r)
      }
      size(t) := match t {
        case Leaf(): 0
        case Node(l, _, r): size(l) + 1 + size(r)
      }
      total := 0
      for x in [1, 2, 3] do total = total + x
      p := Point(3, 4)
      [size(Node(Leaf(), 1, Node(Leaf(), 2, Leaf()))), total,
       [x * x for x in [1, 2, 3, 4] if x != 2], try 1 / 0 catch e => "caught",
       ['a: 1, 'b: 2]['b], p.x + p.y, "ab" & "cd", 2 < 3, #date[2026-12-18T12:00Z]]
      """
    #expect(try cs.printer.write(cs.eval(program: program)) ==
              "[2, 6, [1, 9, 16], \"caught\", 2, 7, \"abcd\", true, #date[2026-12-18T12:00Z]]")
    #expect(throws: RuntimeError.self) {
      try cs.eval(program: "length([1, 2])")
    }
    // With `(scheme base)`, R7RS procedures are available, but not those of LispKit
    try cs.importLibraries([["scheme", "base"]], into: cs.environment)
    #expect(try cs.eval(program: "length([1, 2])").description == "2")
    #expect(throws: RuntimeError.self) {
      try cs.eval(program: "iota(3)")
    }
    // `makeEnvironment` always imports `(lispkit cs)`
    let env = try cs.makeEnvironment(importing: [["scheme", "base"]])
    #expect(try cs.eval(program: "cs-string([1])", in: env).description == "\"[1]\"")
    #expect(try cs.eval(program: "iota(3)", in: hostEnvironment(of: cs)).description ==
              "(0 1 2)")
  }

  @Test func formulas() throws {
    #expect(try self.cs.eval(formula: "1 + 2", in: self.env).description == "3")
    #expect(throws: RuntimeError.self) {
      try self.cs.eval(formula: "x := 1", in: self.env)
    }
    #expect(try self.cs.eval(formula: "[1, 2] & [3]", in: self.env).description == "(1 2 3)")
  }
}
