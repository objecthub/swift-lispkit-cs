//
//  CSPrinterTests.swift
//  LispKitCSTests
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Testing
import LispKit
@testable import LispKitCS

/// Tests for the CS printer [F9], member access on datatype values [F10] and the REPL.
@Suite(.serialized) final class CSPrinterTests {
  let delegate: TestDelegate
  let cs: CSContext
  let env: Env

  init() throws {
    let (context, delegate) = makeTestContext()
    self.delegate = delegate
    self.cs = try CSContext.shared(in: context)
    self.env = try hostEnvironment(of: self.cs)
  }

  /// Evaluates `source` and returns the result in its written CS form.
  func write(_ source: String) throws -> String {
    return self.cs.printer.write(try self.cs.eval(program: source, in: self.env))
  }

  /// Evaluates `source` and returns the result in its displayed CS form.
  func display(_ source: String) throws -> String {
    return self.cs.printer.display(try self.cs.eval(program: source, in: self.env))
  }

  func fails(_ source: String, with text: String) -> Bool {
    do {
      _ = try self.cs.eval(program: source, in: self.env)
      return false
    } catch let error as RuntimeError {
      return error.printableDescription(context: self.cs.context).contains(text)
    } catch {
      return false
    }
  }

  // MARK: - Printer

  @Test func atoms() throws {
    #expect(try write("true") == "true")
    #expect(try write("false") == "false")
    #expect(try write("{}") == "{}")
    #expect(try write("'abc") == "abc")
    #expect(try write("#\\a") == "#\\a")
    #expect(try write("#\\space") == "#\\space")
    #expect(try write("\"line\\n\\\"q\\\"\"") == "\"line\\n\\\"q\\\"\"")
  }

  @Test func numbers() throws {
    #expect(try write("42") == "42")
    #expect(try write("-7") == "-7")
    #expect(try write("1 / 3") == "1/3")
    #expect(try write("123456789012345678901234567890") == "123456789012345678901234567890")
    #expect(try write("1.5") == "1.5")
    #expect(try write("-0.0") == "-0.0")
    #expect(try write("inf") == "inf")
    #expect(try write("-inf") == "-inf")
    #expect(try write("nan") == "nan")
    #expect(try write("1 + 2i") == "1 + 2i")
    #expect(try write("1.5 - 0.5i") == "1.5 - 0.5i")
    #expect(try write("2i") == "2i")
    #expect(try write("-2i") == "-2i")
  }

  @Test func symbols() throws {
    #expect(try write("'`hello world`") == "`hello world`")
    #expect(try write("'`in`") == "`in`")
    #expect(try write("'`+`") == "`+`")
    #expect(try write("'`1+`") == "`1+`")
    #expect(try write("'`a.b`") == "`a.b`")
    #expect(try write("'`a\\`b`") == "`a\\`b`")
    #expect(try write("'a-b?") == "a-b?")
    #expect(try write("'A1") == "`A1`")
  }

  @Test func referenceShapedSymbols() throws {
    // Names that are references when references are enabled are written with backquotes,
    // so that the written form reads back with and without references
    let printer = CSPrinter(symbols: self.cs.context.symbols)
    for name in ["A1", "$B$3", "B*", "*3", "self"] {
      #expect(printer.write(.symbol(self.cs.context.symbols.intern(name))) == "`\(name)`")
    }
    #expect(printer.write(.symbol(self.cs.context.symbols.intern("total"))) == "total")
    #expect(printer.write(.symbol(self.cs.context.symbols.intern("A1x"))) == "A1x")
  }

  @Test func lists() throws {
    #expect(try write("[]") == "[]")
    #expect(try write("[1, 2, 3]") == "[1, 2, 3]")
    #expect(try write("1 :: 2 :: 3") == "1 :: 2 :: 3")
    #expect(try write("(1 :: 2) :: 3") == "(1 :: 2) :: 3")
    #expect(try write("[1 :: 2, [3]]") == "[1 :: 2, [3]]")
    #expect(try write("[1, 2] :: 3") == "[1, 2] :: 3")
    #expect(try write("'(a (b . c))") == "[a, b :: c]")
  }

  @Test func vectors() throws {
    #expect(try write("#[1, \"a\"]") == "#[1, \"a\"]")
    #expect(try write("#[]") == "#[]")
    #expect(try write("vector(2, 4)") == "#[2, 4]")
    #expect(try write("#u8[0, 255]") == "#u8[0, 255]")
  }

  @Test func maps() throws {
    #expect(try write("[:]") == "[:]")
    #expect(try write("['b: 2, 'a: 1]") == "[a: 1, b: 2]")
    let mixed = "[\"b\": 2, 'a: 1, [1, 2]: 3, 2: 'x, true: 0, false: 1, 1.5: 2]"
    #expect(try write(mixed) == "[false: 1, true: 0, 1.5: 2, 2: x, \"b\": 2, a: 1, [1, 2]: 3]")
    #expect(try write("['`in`: 1, ['k: 'v]: [:]]") == "[`in`: 1, [k: v]: [:]]")
    #expect(try write("['`in`: 1]") == "[`in`: 1]")
    #expect(try write("['k: ['x: 1]]") == "[k: [x: 1]]")
  }

  /// Quoted list and map literals [D11]: the written form of data, quoted, evaluates to an
  /// equal value.
  @Test func quotedData() throws {
    #expect(try write("'[a, b, c]") == "[a, b, c]")
    #expect(try write("['a, 'b, 'c]") == "[a, b, c]")
    #expect(try write("'[a: 1, b: [x, y], \"s\": -2.5]") == "[\"s\": -2.5, a: 1, b: [x, y]]")
    #expect(try write("'[[:], #[a, 1], [], true, #\\x, [quote, q]]") ==
            "[[:], #[a, 1], [], true, #\\x, [quote, q]]")
    let data = ["[\"b\": 2, 'a: 1, [1, 2]: 3, 2: 'x, true: 0, false: 1, 1.5: 2]",
                "'(a (b . c))", "'[(1 :: 2) :: 3, x :: y :: z]", "['`in`: 1, ['k: 'v]: [:]]",
                "#['a, ['b, \"c\"]]", "'[`hello world`, `if`, `A1`]"]
    for source in data {
      let written = try write(source)
      #expect(try write("'" + written) == written)
      #expect(try write("('\(written)) == \(source)") == "true")
    }
    // Maps and vectors of quoted data are created fresh and are mutable
    #expect(try write("f() := '[a: 1, v: #[x]]\nm := f()\nm.a = 2\nm.v[0] = 'y\n[m, f()]") ==
            "[[a: 2, v: #[y]], [a: 1, v: #[x]]]")
  }

  @Test func recordsAndDatatypes() throws {
    _ = try self.cs.eval(program: """
      record Point(x, mutable y)
      record Point3D(z) extends <Point>
      datatype Tree {
        case Empty()
        case Node(left, element, right)
      }
      """, in: self.env)
    #expect(try write("Point(3, 4)") == "Point(3, 4)")
    #expect(try write("Point3D(1, 2, 3)") == "Point3D(1, 2, 3)")
    #expect(try write("Node(Empty(), 4, Empty())") == "Node(Empty(), 4, Empty())")
    #expect(try write("[Empty()]") == "[Empty()]")
  }

  @Test func cycles() throws {
    #expect(try write("v := #[1, 2]\nv[0] = v\nv") == "#[#<cycle>, 2]")
    #expect(try write("m := ['a: 1]\nm.a = m\nm") == "[a: #<cycle>]")
    // Shared, non-cyclic structure is written in full
    #expect(try write("w := #[1]\n#[w, w]") == "#[#[1], #[1]]")
  }

  @Test func multipleValues() throws {
    #expect(try write("values(1, 2)") == "(1, 2)")
  }

  @Test func dateTimes() throws {
    #expect(try write("#date[2024-01-15T10:30 Europe/Zurich]") ==
            "#date[2024-01-15T10:30 Europe/Zurich]")
    #expect(try write("#date[2024-01-15 Europe/Zurich]") == "#date[2024-01-15 Europe/Zurich]")
    #expect(try write("#date[2024-01-15T10:30:05.25Z]") == "#date[2024-01-15T10:30:05.25Z]")
    #expect(try display("#date[2024-01-15T10:30 Europe/Zurich]") == "2024-01-15 10:30")
    #expect(try display("#date[2024-03-31 Europe/Zurich]") == "2024-03-31")
  }

  @Test func displayForm() throws {
    #expect(try display("\"a\"") == "a")
    #expect(try display("#\\a") == "a")
    #expect(try display("'abc") == "abc")
    #expect(try display("{}") == "")
    #expect(try display("[\"a\", {}]") == "[\"a\", {}]")
    #expect(try display("1.5") == "1.5")
  }

  @Test func preludeProcedures() throws {
    #expect(try display("cs-string(['b: \"x\", 'a: 'y])") == "[a: y, b: \"x\"]")
    #expect(try display("\"Due: \" & #date[2024-03-31 Europe/Zurich]") == "Due: 2024-03-31")
    _ = try self.cs.eval(program: "cs-write([1, 2i])\ncs-display(\"!\")", in: self.env)
    #expect(self.delegate.output == "[1, 2i]!")
  }

  // MARK: - Datatype members

  @Test func datatypeMembers() throws {
    _ = try self.cs.eval(program: """
      datatype Shape {
        case Circle(radius)
        case Rect(width, height)
        case Square(width)
      }
      """, in: self.env)
    #expect(try write("Circle(2).radius") == "2")
    #expect(try write("r := Rect(3, 4)\nr.width * r.height") == "12")
    #expect(try write("Square(5).width") == "5")
    #expect(try write("[s.width for s in [Rect(1, 2), Square(3)]]") == "[1, 3]")
    #expect(fails("Circle(2).width", with: "no member"))
    #expect(fails("Circle(2).width", with: "Circle"))
    #expect(fails("c := Circle(2)\nc.radius = 3", with: "immutable"))
  }

  // MARK: - REPL

  @Test func repl() throws {
    let repl = CSRepl(cs: self.cs, env: self.env)
    #expect(repl.evaluate(line: "x := 20") == .value(nil))
    #expect(repl.evaluate(line: "x + 1") == .value("21"))
    #expect(repl.evaluate(line: "[\"a\", 'b]") == .value("[\"a\", b]"))
    #expect(repl.evaluate(line: "values(1, 2)") == .value("(1, 2)"))
    #expect(repl.evaluate(line: "f(n) := {") == .incomplete)
    #expect(repl.isContinuing)
    #expect(repl.evaluate(line: "  n * x") == .incomplete)
    #expect(repl.evaluate(line: "}") == .value(nil))
    #expect(!repl.isContinuing)
    #expect(repl.evaluate(line: "f(2)") == .value("40"))
    #expect(repl.evaluate(line: "1 +") == .incomplete)
    #expect(repl.evaluate(line: "2") == .value("3"))
  }

  @Test func replErrors() throws {
    let repl = CSRepl(cs: self.cs, env: self.env)
    guard case .error(let message) = repl.evaluate(line: "1 / 0") else {
      Issue.record("expected an error")
      return
    }
    #expect(message.contains("division by zero") || message.contains("zero"))
    #expect(repl.evaluate(line: "[1, 2") == .incomplete)
    // An empty line ends incomplete input and reports its syntax error
    guard case .error(let syntax) = repl.evaluate(line: "") else {
      Issue.record("expected a syntax error")
      return
    }
    #expect(!syntax.isEmpty)
    #expect(!repl.isContinuing)
    guard case .error(_) = repl.evaluate(line: "1 + )") else {
      Issue.record("expected a syntax error")
      return
    }
    #expect(repl.evaluate(line: "3") == .value("3"))
  }
}
