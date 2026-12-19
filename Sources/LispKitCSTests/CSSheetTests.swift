//
//  CSSheetTests.swift
//  LispKitCSTests
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import Testing
import TabularData
import LispKit
@testable import LispKitCS

/// Tests of spreadsheet references, sheets and formulas [F5, F12], with the reference
/// implementation `CSWorkbook` as host.
@Suite(.serialized) final class CSSheetTests {
  let delegate: TestDelegate
  let cs: CSContext
  let env: Env
  let book: CSWorkbook
  let data: CSGridSheet
  let report: CSGridSheet

  init() throws {
    let (context, delegate) = makeTestContext()
    self.delegate = delegate
    self.cs = try CSContext.shared(in: context)
    self.env = try hostEnvironment(of: self.cs)
    self.book = try CSWorkbook(cs: self.cs, env: self.env)
    self.data = try self.book.addSheet(named: "Data", csv: """
      Item,Price,Qty
      Pen,1.5,10
      Book,12,2
      Lamp,30,
      """)
    self.report = try self.book.addSheet(named: "Report")
    _ = try self.cs.eval(program: "sum(xs) := { s := 0\nfor x in xs do s = s + x\ns }",
                         in: self.env)
  }

  /// Evaluates `source` with references enabled and `sheet` as the current sheet, and
  /// returns the result in CS's written form.
  func run(_ source: String, on sheet: CSSheet? = nil) throws -> String {
    self.cs.defaultSheet = sheet ?? self.data
    defer {
      self.cs.defaultSheet = nil
    }
    return self.cs.printer.write(try self.cs.eval(program: source,
                                                  options: .formula,
                                                  in: self.env))
  }

  /// Evaluates Scheme code and returns the result in CS's written form.
  func scheme(_ source: String) -> String {
    let res = self.cs.context.evaluator.execute { machine in
      try machine.eval(str: source, sourceId: SourceManager.consoleSourceId, in: self.env)
    }
    if case .error(let error) = res {
      return "error: " + error.message
    }
    return self.cs.printer.write(res)
  }

  /// Sets cell `name` of `sheet` (by default, Report) to `input` and returns its result.
  func cell(_ name: String, _ input: String? = nil, on sheet: CSGridSheet? = nil) throws -> String {
    let sheet = sheet ?? self.report
    if let input = input {
      try sheet.set(name, to: input)
    }
    let result = try sheet.result(name)
    if let error = result.error {
      return "error: " + error.message
    }
    return self.cs.printer.write(result.value!)
  }

  func dependencies(_ name: String, on sheet: CSGridSheet? = nil) throws -> [String] {
    return try (sheet ?? self.report).result(name).dependencies.map { $0.description }
  }

  @Test func names() throws {
    #expect(CSReferenceName.column(0) == "A")
    #expect(CSReferenceName.column(25) == "Z")
    #expect(CSReferenceName.column(26) == "AA")
    #expect(CSReferenceName.column(CSReferenceName.maxColumn) == "ZZZ")
    #expect(CSReferenceName.cell(column: 1, row: 2) == "B3")
    #expect(CSReferenceName.range(column1: 1, row1: nil, column2: 3, row2: nil) == "B*:D*")
    #expect(CSReferenceName.range(column1: nil, row1: 2, column2: nil, row2: 2) == "*3")
    let ref = try #require(CSReferenceName.parse("$AA$10:C3"))
    #expect(ref.from.column == 26 && ref.from.row == 9 && ref.from.columnAbsolute)
    #expect(ref.to?.column == 2 && ref.to?.row == 2)
    #expect(CSReferenceName.parse("a1") == nil)
    #expect(CSReferenceName.parse("A0") == nil)
    #expect(CSReferenceName.parse("ABCD1") == nil)
    #expect(CSReferenceName.parse("A1:B*") == nil)
    #expect(CSReferenceName.parse("*3")?.kind == .row)
    #expect(CSReferenceName.parse("B*")?.kind == .column)
  }

  @Test func cells() throws {
    #expect(try run("A2") == "\"Pen\"")
    #expect(try run("B2 * C2") == "15.0")
    #expect(try run("C4") == "{}")
    #expect(try run("void?(C4)") == "true")
    #expect(try run("\"Qty: \" & C4") == "\"Qty: \"")
    #expect(try run("self.B3 + Data.B3") == "24")
    #expect(try run("Data.A1", on: self.report) == "\"Item\"")
    #expect(try run("Report.A1") == "{}")
    #expect(try run("try A4 + C4 catch e => 0") == "0")
  }

  @Test func ranges() throws {
    #expect(try run("A1:C3") == "A1:C3")
    #expect(try run("C3:A1") == "A1:C3")
    #expect(try run("B*") == "B*")
    #expect(try run("*2:*3") == "*2:*3")
    #expect(try run("Data.A1:B2", on: self.report) == "Data.A1:B2")
    #expect(try run("self", on: self.report) == "Report")
    #expect(try run("[v for (id, v) in B2:C3]") == "[1.5, 10, 12, 2]")
    #expect(try run("[cell-name(id) for (id, v) in A1:B2]") == "[\"A1\", \"B1\", \"A2\", \"B2\"]")
    #expect(try run("[v for (_, v) in C*]") == "[\"Qty\", 10, 2, {}]")
    #expect(try run("[v for (_, v) in *4]") == "[\"Lamp\", 30, {}]")
    #expect(try run("range-values(C*)") == "[\"Qty\", 10, 2]")
    #expect(try run("sum(range-values(B2:B4))") == "43.5")
    #expect(try run("[v for (_, v) in Report.A*]") == "[]")
    #expect(try run("r := A1:C3\n[r.column1, r.row1, r.column2, r.row2]") == "[0, 0, 2, 2]")
    #expect(try run("r := B*\n[r.column1, r.row1]") == "[1, false]")
    let message = try run("try { r := A1:B2\nr.row1 = 5 } catch e => error-object-message(e)")
    #expect(message.hasPrefix("\"cannot modify immutable field row1 of"))
  }

  @Test func cellIds() throws {
    #expect(try run("[id for (id, _) in A1:A2]") == "[A1, A2]")
    #expect(try run("[id for (id, _) in Data.A1:A2]", on: self.report) == "[Data.A1, Data.A2]")
    #expect(try run("id := cell-id(#f, 1, 2)\n[id.sheet, id.column, id.row]") == "[Data, 1, 2]")
    #expect(try run("cell-ref(cell-id(Data, 1, 1))") == "1.5")
    #expect(try run("cell-id(#f, 1, 2) == name->cell-id(Data, \"$B$3\")") == "true")
    #expect(try run("m := [cell-id(#f, 0, 0): 1]\nm[name->cell-id(#f, \"A1\")]") == "1")
    #expect(try run("name->cell-range(Report, \"B3:A1\")") == "Report.A1:B3")
    #expect(try run("range-name(name->cell-range(#f, \"*1:*3\"))") == "\"*1:*3\"")
    #expect(try run("cell-name(cell-id(#f, 27, 99))") == "\"AB100\"")
    #expect(try run("try name->cell-id(#f, \"a1\") catch e => 0") == "0")
    #expect(try run("try name->cell-id(#f, \"A1:B2\") catch e => 0") == "0")
    #expect(try run("try cell-id(#f, -1, 0) catch e => 0") == "0")
  }

  @Test func formulas() throws {
    #expect(try cell("A1", "=Data.B2 * Data.C2") == "15.0")
    #expect(try dependencies("A1") == ["Data.B2", "Data.C2"])
    #expect(try cell("A2", "=A1 + 1") == "16.0")
    #expect(try dependencies("A2") == ["Report.A1"])
    #expect(try cell("A3", "=sum(range-values(Data.B2:B4))") == "43.5")
    #expect(try dependencies("A3") == ["Data.B2:B4"])
    #expect(try cell("A4", "=if Data.C4 == {} then Data.B2 else Data.B3") == "1.5")
    #expect(try dependencies("A4") == ["Data.C4", "Data.B2"])
    // Changing a cell invalidates the formulas that depend on it, also indirectly
    try self.data.set("C2", to: "20")
    #expect(self.report.formula(column: 0, row: 0)?.source == "Data.B2 * Data.C2")
    #expect(try cell("A2") == "31.0")
    try self.data.set("C4", to: "1")
    #expect(try cell("A4") == "12")
    #expect(try dependencies("A4") == ["Data.C4", "Data.B3"])
    try self.data.set("B4", to: "")
    #expect(try cell("A3") == "13.5")
  }

  @Test func pendingCells() throws {
    // Formulas read pending cells, which are computed within their evaluation
    try self.report.set("A1", to: "=B1 * 2")
    try self.report.set("B1", to: "=C1 + 1")
    try self.report.set("C1", to: "=Data.C3")
    #expect(try cell("A1") == "6")
    #expect(try dependencies("B1") == ["Report.C1"])
    #expect(try cell("C1") == "2")
    try self.data.set("C3", to: "4")
    #expect(try cell("A1") == "10")
    // Errors of pending cells are raised where the cell is read
    try self.report.set("D1", to: "=1 / 0")
    #expect(try cell("E1", "=D1 + 1").hasPrefix("error: "))
    #expect(try cell("F1", "=try D1 catch e => -1") == "-1")
    #expect(try cell("G1", "=try E1 catch e => -2") == "-2")
    #expect(try cell("D1").hasPrefix("error: "))
    // The REPL reads pending cells outside of formula evaluations
    try self.report.set("H1", to: "=A1 + 1")
    #expect(try run("H1", on: self.report) == "11")
    #expect(try cell("H1") == "11")
  }

  @Test func cycles() throws {
    try self.report.set("A1", to: "=B1")
    try self.report.set("B1", to: "=C1 + 1")
    try self.report.set("C1", to: "=A1")
    #expect(try cell("A1").hasPrefix("error: circular reference"))
    let error = try #require(try self.report.result("A1").error)
    #expect(error.irritants.first?.description == "\"A1 → B1 → C1 → A1\"")
    #expect(try cell("B1").hasPrefix("error: circular reference"))
    #expect(try cell("D1", "=D1 + 1") == "error: circular reference: \"D1 → D1\"")
    try self.report.set("C1", to: "5")
    #expect(try cell("A1") == "6")
  }

  @Test func tables() throws {
    var frame = DataFrame()
    frame.append(column: Column(name: "item", contents: ["Pen", "Book"]))
    frame.append(column: Column(name: "amount", contents: [3, 4]))
    self.data.set(table: frame, named: "Sales")
    #expect(try run("Data.Sales.amount", on: self.report) == "#[3, 4]")
    #expect(try run("table-size(self.Sales)") == "2")
    #expect(try cell("A1", "=sum(Data.Sales.amount)") == "7")
    #expect(try dependencies("A1") == ["Data.Sales"])
    #expect(try run("try self.Orders catch e => 0") == "0")
    frame.append(column: Column(name: "tax", contents: [1, 1]))
    self.data.set(table: frame, named: "Sales")
    #expect(self.report.formula(column: 0, row: 0) != nil)
    #expect(try cell("A2", "=table-columns(Data.Sales)") == "[\"item\", \"amount\", \"tax\"]")
    // Ranges with a header row as tables
    #expect(try run("t := range->table(A1:C4)\n[table-columns(t), t.Price, t[2]]")
            == "[[\"Item\", \"Price\", \"Qty\"], #[1.5, 12.0, 30.0], [\"Lamp\", 30.0, {}]]")
    #expect(try run("try range->table(B2:C3) catch e => 0") == "0")
  }

  @Test func currentSheet() throws {
    #expect(throws: RuntimeError.self) {
      try self.cs.eval(program: "self", options: .formula, in: self.env)
    }
    #expect(throws: RuntimeError.self) {
      try self.cs.eval(program: "A1", options: .formula, in: self.env)
    }
    #expect(try run("current-sheet() == self") == "true")
    // With references, `self` is a keyword; without them, it is an ordinary identifier
    #expect(throws: RuntimeError.self) {
      try self.cs.eval(program: "f(self) := self", options: .formula, in: self.env)
    }
    #expect(try self.cs.printer.write(self.cs.eval(program: "g(self) := self\ng(1)",
                                                   in: self.env)) == "1")
    #expect(try run("sheet-name(self)") == "\"Data\"")
    #expect(try run("sheet?(Report)") == "true")
    // A function defined in a program refers to the sheet of the formula that calls it
    _ = try self.cs.eval(program: "first() := A1", options: .formula, in: self.env)
    try self.report.set("A1", to: "x")
    #expect(try cell("B1", "=first()") == "\"x\"")
    #expect(try cell("A2", "=first()", on: self.data) == "\"Item\"")
  }

  @Test func schemeAccess() throws {
    #expect(scheme("(cell-ref Data 1 1)") == "1.5")
    #expect(scheme("(cell-ref (name->cell-id Data \"A3\"))") == "\"Book\"")
    #expect(scheme("(range-values (range-ref Data 1 1 1 2 #f #f #f #f))") == "[1.5, 12]")
    #expect(scheme("(cell-name (cell-id Data 1 2))") == "\"B3\"")
    #expect(scheme("(range-name (cell-range Data #f 0 #f 2))") == "\"*1:*3\"")
    #expect(scheme("(cell-id-row (name->cell-id Data \"C7\"))") == "6")
    #expect(scheme("(sheet-name Report)") == "\"Report\"")
    #expect(scheme("(current-sheet)").hasPrefix("error: "))
    #expect(scheme("(cell-ref #f 0 0 #f #f)").hasPrefix("error: "))
    #expect(scheme("(table-ref Data 'Sales)") == "error: sheet \"Data\" has no table \"Sales\"")
    #expect(scheme("(table-columns (range->table (range-ref Data 0 0 1 1 #f #f #f #f)))")
            == "[\"Item\", \"Price\"]")
  }

  @Test func relocation() throws {
    let formula = try self.cs.makeFormula("A1 + $B$2 + Data.C$3 + sum(range-values(A1:$B2))")
    #expect(formula.references.map { $0.reference.text } == ["A1", "$B$2", "C$3", "A1:$B2"])
    #expect(formula.references.map { $0.sheet } == [nil, nil, "Data", nil])
    #expect(try formula.relocated(columns: 1, rows: 2) ==
            "B3 + $B$2 + Data.D$3 + sum(range-values(B3:$B4))")
    #expect(throws: RuntimeError.self) {
      try formula.relocated(columns: -1, rows: 0)
    }
    let unicode = try self.cs.makeFormula("\"äöü\" & A1 & \"\\n\" & B*")
    #expect(try unicode.relocated(columns: 2, rows: 0) == "\"äöü\" & C1 & \"\\n\" & D*")
    #expect(throws: RuntimeError.self) {
      try self.cs.makeFormula("A1 +")
    }
  }

  /// Formulas in LispKit syntax: `#=` input, references, the shared environment, printing
  /// in the syntax of the formula, and errors.
  @Test func lispkitFormulas() throws {
    #expect(try cell("A1", "#=(* Data.B3 Data.C3)") == "24")
    #expect(self.report.formula(column: 0, row: 0)?.syntax == .lispkit)
    #expect(self.report.formula(column: 0, row: 0)?.input == "#=(* Data.B3 Data.C3)")
    // Formulas of both syntaxes read each other's cells and share the program's functions
    #expect(try cell("A2", "=Data.C2 * 2") == "20")
    #expect(try cell("A3", "#=(+ A2 self.A1 1)") == "45")
    #expect(try cell("A4", "=A3 + 1") == "46")
    #expect(try cell("A5", "#=(sum (range-values Data.C2:C3))") == "12")
    #expect(try dependencies("A5") == ["Data.C2:C3"])
    #expect(try dependencies("A3") == ["Report.A2", "Report.A1"])
    #expect(try cell("A6", "#=(if (void? Data.C4) 'none Data.C4)") == "none")
    #expect(try cell("A7", "#=(table-size (range->table Data.A1:C4))") == "3")
    try self.data.set("C2", to: "4")
    #expect(try cell("A3") == "33")
    #expect(try cell("A4") == "34")
    // Values are shown in the syntax of their formula
    #expect(try cell("B1", "#=(list #t \"x\" 'A1 `(,A2 B2))") == "[true, \"x\", `A1`, [8, `B2`]]")
    #expect(try self.report.text("B1") == "(#t x A1 (8 B2))")
    try self.report.set("B2", to: "=[true, \"x\"]")
    #expect(try self.report.text("B2") == "[true, \"x\"]")
    try self.report.set("B3", to: "#=(vector 1.5 #\\a)")
    #expect(try self.report.text("B3") == "#(1.5 a)")
    try self.report.set("B4", to: "#=(car '())")
    #expect(try self.report.text("B4").hasPrefix("#ERROR: "))
    try self.report.set("B5", to: "plain")
    #expect(try self.report.text("B5") == "plain")
    #expect(try self.report.text("B6") == "")
    // Exactly one expression
    #expect(throws: RuntimeError.self) { try self.report.set("C1", to: "#=") }
    #expect(throws: RuntimeError.self) { try self.report.set("C1", to: "#=1 2") }
    #expect(throws: RuntimeError.self) { try self.report.set("C1", to: "#=(+ 1") }
    #expect(self.report.formula(column: 2, row: 0) == nil)
    #expect(try cell("C1", "#=(begin (define x 2) (* x 3))") == "6")
    // Circular references
    try self.report.set("C3", to: "=C2")
    #expect(try cell("C2", "#=(+ C3 1)") == "error: circular reference: \"C2 → C3 → C2\"")
  }

  /// Programs in LispKit syntax
  @Test func lispkitPrograms() throws {
    let lispkit = CSOptions(syntax: .lispkit, referencesEnabled: true)
    _ = try self.cs.eval(program: "(define (twice x) (* 2 x))", options: lispkit, in: self.env)
    #expect(try run("twice(Data.C2)") == "20")
    self.cs.defaultSheet = self.data
    defer {
      self.cs.defaultSheet = nil
    }
    #expect(self.cs.write(try self.cs.eval(program: "(define y (twice C3)) (list y (= y 4))",
                                           options: lispkit, in: self.env),
                          syntax: .lispkit) == "(4 #t)")
    #expect(self.cs.write(try self.cs.eval(program: "(define C3 5) (+ C3 1)",
                                           options: CSOptions(syntax: .lispkit),
                                           in: self.env)) == "6")
  }

  /// Relocating formulas in LispKit syntax
  @Test func lispkitRelocation() throws {
    func relocated(_ source: String, _ columns: Int, _ rows: Int) throws -> String {
      return try self.cs.makeFormula(source, options: .lispkitFormula)
        .relocated(columns: columns, rows: rows)
    }
    let formula = try self.cs.makeFormula("(+ A1 $B$2 Data.C$3 |Data.A1:B2| 'A1)",
                                          options: .lispkitFormula)
    #expect(formula.references.map { $0.reference.text } == ["A1", "$B$2", "C$3", "A1:B2"])
    #expect(formula.references.map { $0.sheet } == [nil, nil, "Data", "Data"])
    #expect(try formula.relocated(columns: 1, rows: 2) ==
            "(+ B3 $B$2 Data.D$3 |Data.B3:C4| 'A1)")
    #expect(try relocated("(+ A1\r\n   ;; B2\n   B2)", 0, 1) == "(+ A2\r\n   ;; B2\n   B3)")
    #expect(try relocated("(string-append \"äöü\" A1 \"😀\" B*)", 2, 0) ==
            "(string-append \"äöü\" C1 \"😀\" D*)")
    #expect(throws: RuntimeError.self) { try relocated("(+ A1 1)", -1, 0) }
    // A reference written with escapes cannot be located
    let escaped = try self.cs.makeFormula("(+ |A\\x31;| 1)", options: .lispkitFormula)
    #expect(!escaped.relocatable)
    #expect(throws: RuntimeError.self) { try escaped.relocated(columns: 1, rows: 0) }
  }

  @Test func csv() throws {
    let rows = CSGridSheet.parse(csv: "a,\"b,c\",\"say \"\"hi\"\"\"\r\n1,,=A2\n\"\"")
    #expect(rows.map { $0.map { $0.text } } == [["a", "b,c", "say \"hi\""], ["1", "", "=A2"], [""]])
    let sheet = try self.book.addSheet(named: "Imported", csv: "x,=A2 * 2\n21,\"007\"\nTRUE,2.5")
    #expect(try cell("B1", on: sheet) == "42")
    #expect(try cell("B2", on: sheet) == "\"007\"")
    #expect(try cell("A3", on: sheet) == "true")
    #expect(sheet.usedArea == CSArea(columns: 0...1, rows: 0...2))
  }

  @Test func inputs() throws {
    let sheet = try self.book.addSheet(named: "Inputs")
    let inputs = ["=A2 * 2", "#=(* A2 2)", "21", "2.5", "true", "'123", "'true", "'",
                  "'=x", "''quoted", "text", "a, b", "say \"hi\""]
    for (row, input) in inputs.enumerated() {
      try sheet.set(input: input, column: 0, row: row)
    }
    #expect(try sheet.input("A1") == "=A2 * 2")
    #expect(try sheet.input("A2") == "#=(* A2 2)")
    #expect(try sheet.input("A4") == "2.5")
    #expect(try sheet.input("A5") == "true")
    // Strings that would not be read as strings get a leading `'`
    #expect(try sheet.input("A6") == "'123")
    #expect(try cell("A6", on: sheet) == "\"123\"")
    #expect(try sheet.input("A8") == "'")
    #expect(try cell("A8", on: sheet) == "\"\"")
    #expect(try sheet.input("A9") == "'=x")
    #expect(try sheet.input("A10") == "''quoted")
    #expect(try cell("A10", on: sheet) == "\"'quoted\"")
    #expect(try sheet.input("A11") == "text")
    #expect(try sheet.input("A14") == "")
    // Values without an input of their own
    sheet.set(.pair(.fixnum(1), .null), column: 1, row: 0)
    #expect(try sheet.input("B1") == "=[1]")
    // A round trip through CSV keeps the inputs
    let copy = try self.book.addSheet(named: "Copy", csv: sheet.csv)
    for row in 0..<inputs.count {
      for column in 0..<2 {
        #expect(copy.input(column: column, row: row) == sheet.input(column: column, row: row))
      }
    }
    #expect(sheet.csv.contains("\"a, b\""))
    #expect(sheet.csv.contains("\"say \"\"hi\"\"\""))
  }

  @Test func csvWithFormulas() throws {
    let sheet = try self.book.addSheet(named: "Sums", csv: """
      1,2,"=sum([A1, B1])"
      "'=not a formula","#=(+ A1 B1)"
      """)
    #expect(try sheet.text("C1") == "3")
    #expect(try sheet.text("B2") == "3")
    #expect(try sheet.input("A2") == "'=not a formula")
    #expect(sheet.csv == "1,2,\"=sum([A1, B1])\"\n'=not a formula,#=(+ A1 B1)\n")
  }

  /// The host side of the tour in Documentation/Sheets.md: the Store example, its
  /// dependencies, invalidation, and functions defined after formulas were read.
  @Test func storeTour() throws {
    let (context, delegate) = makeTestContext()
    _ = delegate
    let cs = try CSContext.shared(in: context)
    let env = try hostEnvironment(of: cs)
    let book = try CSWorkbook(cs: cs, env: env)
    let examples = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Examples")
    let store = try book.addSheet(contentsOf: examples.appendingPathComponent("Store.csv"))
    #expect(try store.table(named: "Orders")?.rows.count == 8)
    #expect(try store.table(named: "Products")?.columns.map { $0.name } ==
            ["sku", "name", "category", "price"])
    func value(_ name: String) throws -> String {
      let result = try store.result(name)
      return result.error.map { "error: " + $0.message } ?? cs.printer.write(result.value!)
    }
    func dependencies(_ name: String) throws -> [String] {
      return try store.result(name).dependencies.map { $0.description }
    }
    // Formulas read before the functions they call are defined fail, and stay failed
    #expect(try value("B10").hasPrefix("error: "))
    cs.defaultSheet = store
    let program = try String(contentsOf: examples.appendingPathComponent("Store.lcs"),
                             encoding: .utf8)
    // Strip the part of the program that prints
    let definitions = program.components(separatedBy: "// 3. The sheet")[0]
    _ = try cs.eval(program: definitions, options: .formula, in: env)
    #expect(try value("B10").hasPrefix("error: "))
    book.invalidateFormulas()
    #expect(try value("B10") == "1578.0")
    #expect(try value("B11") == "1704.24")
    #expect(try dependencies("B8") == ["Store.Orders"])
    #expect(try dependencies("B10") == ["Store.Products", "Store.Orders"])
    #expect(try dependencies("B11") == ["Store.B10", "Store.B4"])
    #expect(try dependencies("B12") == ["Store.Orders", "Store.B5"])
    #expect(try value("B12") == "2")
    #expect(try value("B14") == "197.25")
    #expect(try dependencies("B14") == ["Store.Products", "Store.Orders", "Store.B8"])
    #expect(try store.text("B14") == "197.25")
    // Changing a setting clears the formulas that read it, also through a function
    try store.set("B5", to: "3")
    #expect(try value("B12") == "4")
    try store.set("B4", to: "0.5")
    #expect(try value("B11") == "2367.0")
  }

  /// A formula that calls `exit` or is aborted by the host fails; the context stays usable.
  @Test func exitAndAbort() throws {
    #expect(try cell("A1", "=exit(3)") == "error: formula \"exit(3)\" called exit")
    #expect(try cell("B1", "=1 + 1") == "2")
    final class Aborting: CSSheet {
      let context: Context
      init(_ context: Context) {
        self.context = context
      }
      override var name: String {
        return "Aborting"
      }
      override func cell(column: Int, row: Int) throws -> CSCell {
        self.context.evaluator.abort()
        return .value(.fixnum(1))
      }
    }
    let formula = try self.cs.makeFormula("A1 + 1", in: self.env)
    let result = self.cs.evaluate(formula, sheet: Aborting(self.cs.context))
    #expect(result.value == nil && result.error?.message == "abortion")
    #expect(try cell("B2", "=2 + 2") == "4")
  }

  /// Programs parsed without references reach sheets through names and procedures
  @Test func programsWithoutReferences() throws {
    func program(_ source: String) throws -> String {
      return self.cs.printer.write(try self.cs.eval(program: source, in: self.env))
    }
    #expect(try program("cell-ref(Data, 1, 1)") == "1.5")
    #expect(try program("try Data.A1 catch e => error-object-message(e)")
            == "\"sheet \\\"Data\\\" has no table \\\"A1\\\"\"")
    // A sheet hook that evaluates code gets an error instead of corrupting the evaluation
    final class Evaluating: CSSheet {
      let cs: CSContext
      var error: Error? = nil
      init(_ cs: CSContext) {
        self.cs = cs
      }
      override var name: String {
        return "Evaluating"
      }
      override func cell(column: Int, row: Int) throws -> CSCell {
        do {
          _ = try self.cs.eval(program: "1 + 1")
        } catch {
          self.error = error
        }
        return .value(.fixnum(1))
      }
    }
    let sheet = Evaluating(self.cs)
    let result = self.cs.evaluate(try self.cs.makeFormula("A1 + 1", in: self.env), sheet: sheet)
    #expect(result.value == .fixnum(2))
    #expect(sheet.error != nil)
  }

  @Test func evaluateOutsideCells() throws {
    let formula = try self.cs.makeFormula("Data.B3 + B2", in: self.env)
    let result = self.cs.evaluate(formula, sheet: self.data)
    #expect(result.value.map { self.cs.printer.write($0) } == "13.5")
    #expect(result.dependencies.map { $0.description } == ["Data.B3", "Data.B2"])
    let failed = self.cs.evaluate(try self.cs.makeFormula("B2 + A2", in: self.env),
                                  sheet: self.data)
    #expect(failed.error != nil && failed.value == nil)
    #expect(failed.dependencies.map { $0.description } == ["Data.B2", "Data.A2"])
  }
}
