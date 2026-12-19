//
//  CSGridSheet.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import TabularData
import LispKit

///
/// `CSWorkbook` is a reference implementation of the host side of spreadsheet references
/// [F5, F12]: a set of in-memory sheets (`CSGridSheet`) whose cells hold values or formulas.
/// It is used by the tests, the examples and the REPL, and shows how an application
/// implements `CSSheet`:
///
/// - Formula cells are pending until they are computed; their results are cached together
///   with their dependencies.
/// - Changing a cell clears the cached results of all formulas that depend on it, directly
///   or indirectly, in all sheets of the workbook.
///
/// The names of the sheets are bound in the environment of the workbook, so formulas can
/// refer to other sheets, e.g. `Data.B2`.
///
public final class CSWorkbook {

  /// The CS context
  public let cs: CSContext

  /// The environment in which the formulas of the workbook are evaluated
  public let env: Env

  /// The sheets of the workbook
  public private(set) var sheets: [CSGridSheet] = []

  /// Creates a workbook whose formulas are evaluated in `env` (by default, the environment
  /// of `cs`).
  public init(cs: CSContext, env: Env? = nil) throws {
    self.cs = cs
    self.env = try env ?? cs.environment
  }

  /// Adds a new, empty sheet called `name` and binds `name` to it.
  @discardableResult
  public func addSheet(named name: String) throws -> CSGridSheet {
    guard self.sheet(named: name) == nil else {
      throw RuntimeError.custom("error", "the workbook already has a sheet $0",
                                [.makeString(name)])
    }
    let sheet = CSGridSheet(name: name, workbook: self)
    self.sheets.append(sheet)
    try self.cs.bind(sheet: sheet, in: self.env)
    return sheet
  }

  /// Adds a sheet called `name` with the content of CSV text `csv` (see
  /// `CSGridSheet.load(csv:)`) and binds `name` to it.
  @discardableResult
  public func addSheet(named name: String, csv: String) throws -> CSGridSheet {
    let sheet = try self.addSheet(named: name)
    try sheet.load(csv: csv)
    return sheet
  }

  /// Adds the sheet stored in the CSV file at `url` (see `CSGridSheet.load(csv:)`), named
  /// after the file without its extension, and binds the name to it. CSV files next to it
  /// whose names consist of the sheet name, a period, a table name and `.csv` are added as
  /// named tables of the sheet: for `Store.csv`, `Store.Orders.csv` becomes the table
  /// `Orders`. Tables are read with TabularData: their first row holds the column names,
  /// column types are inferred, and empty fields are missing values.
  @discardableResult
  public func addSheet(contentsOf url: URL) throws -> CSGridSheet {
    let name = url.deletingPathExtension().lastPathComponent
    let csv: String
    do {
      csv = try String(contentsOf: url, encoding: .utf8)
    } catch {
      throw RuntimeError.custom("error", "cannot read sheet $0", [.makeString(url.path)])
    }
    let sheet = try self.addSheet(named: name, csv: csv)
    let directory = url.deletingLastPathComponent()
    let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    for file in files.sorted() where file.hasPrefix(name + ".") && file.hasSuffix(".csv") {
      let table = String(file.dropFirst(name.count + 1).dropLast(4))
      guard !table.isEmpty && !table.contains(".") else {
        continue
      }
      do {
        sheet.set(table: try DataFrame(contentsOfCSVFile: directory.appendingPathComponent(file)),
                  named: table)
      } catch {
        throw RuntimeError.custom("error", "cannot read table $0", [.makeString(file)])
      }
    }
    return sheet
  }

  /// Returns the sheet called `name`.
  public func sheet(named name: String) -> CSGridSheet? {
    return self.sheets.first { $0.name == name }
  }

  /// Clears the cached results of the formulas that depend on `changed`, directly or
  /// indirectly.
  internal func invalidate(_ changed: [(CSGridSheet, CSGridSheet.Position)],
                           tables: [(CSGridSheet, String)] = []) {
    var worklist = changed
    var first = true
    while first || !worklist.isEmpty {
      first = false
      var next: [(CSGridSheet, CSGridSheet.Position)] = []
      for sheet in self.sheets {
        next.append(contentsOf: sheet.invalidate(dependingOn: worklist, tables: tables))
      }
      worklist = next
    }
  }

  /// Clears the cached results of all formulas, e.g. after a program has (re)defined
  /// functions that formulas call: definitions are not dependencies.
  public func invalidateFormulas() {
    for sheet in self.sheets {
      sheet.invalidateFormulas()
    }
  }

  /// Computes all pending formulas of all sheets.
  public func recalculate() {
    for sheet in self.sheets {
      sheet.recalculate()
    }
  }
}

///
/// A sparse in-memory sheet of a `CSWorkbook`. Cells hold values or formulas; named tables
/// are data frames given by the host.
///
public final class CSGridSheet: CSSheet {

  /// The position of a cell
  public struct Position: Hashable {
    public let column: Int
    public let row: Int

    public init(column: Int, row: Int) {
      self.column = column
      self.row = row
    }
  }

  /// The content of a cell
  private enum Content {
    case value(Expr)
    case formula(CSFormula, CSFormulaResult?)
  }

  private let sheetName: String
  public unowned let workbook: CSWorkbook
  private var cells: [Position: Content] = [:]
  private var tables: [String: DataFrame] = [:]

  internal init(name: String, workbook: CSWorkbook) {
    self.sheetName = name
    self.workbook = workbook
  }

  public override var name: String {
    return self.sheetName
  }

  // MARK: - CSSheet

  public override func cell(column: Int, row: Int) throws -> CSCell {
    switch self.cells[Position(column: column, row: row)] {
      case .none:
        return .value(.void)
      case .value(let value):
        return .value(value)
      case .formula(let formula, .none):
        return .pending(formula)
      case .formula(_, .some(let result)):
        if let error = result.error {
          throw error
        }
        return .value(result.value ?? .void)
    }
  }

  public override var usedArea: CSArea? {
    guard let first = self.cells.keys.first else {
      return nil
    }
    var c1 = first.column, c2 = first.column, r1 = first.row, r2 = first.row
    for pos in self.cells.keys {
      c1 = min(c1, pos.column)
      c2 = max(c2, pos.column)
      r1 = min(r1, pos.row)
      r2 = max(r2, pos.row)
    }
    return CSArea(columns: c1...c2, rows: r1...r2)
  }

  public override func table(named name: String) throws -> DataFrame? {
    return self.tables[name]
  }

  public override var tableNames: [String] {
    return self.tables.keys.sorted()
  }

  public override func computed(_ result: CSFormulaResult, column: Int, row: Int) {
    let pos = Position(column: column, row: row)
    if case .some(.formula(let formula, _)) = self.cells[pos] {
      self.cells[pos] = .formula(formula, result)
    }
  }

  // MARK: - Changing cells

  /// Sets the cell at `column` and `row` to `value`; void empties the cell.
  public func set(_ value: Expr, column: Int, row: Int) {
    let pos = Position(column: column, row: row)
    if case .void = value {
      self.cells[pos] = nil
    } else {
      self.cells[pos] = .value(value)
    }
    self.workbook.invalidate([(self, pos)])
  }

  /// Sets the cell at `column` and `row` to formula `source` (without its leading `=` or
  /// `#=`), written in `syntax`. Syntax errors are thrown and leave the cell unchanged.
  public func set(formula source: String,
                  syntax: CSSyntax = .cs,
                  column: Int,
                  row: Int) throws {
    let formula = try self.workbook.cs.makeFormula(source,
                                                   options: syntax == .cs ? .formula
                                                                          : .lispkitFormula,
                                                   in: self.workbook.env)
    let pos = Position(column: column, row: row)
    self.cells[pos] = .formula(formula, nil)
    self.workbook.invalidate([(self, pos)])
  }

  /// Sets a cell to `input`, as if it was typed into the cell: a formula in CS syntax if it
  /// starts with `=`, a formula in LispKit syntax if it starts with `#=`, the text after `'`
  /// as a string if it starts with `'` (e.g. `'123` for the string "123"), an exact
  /// integer, a floating-point number or a boolean (`true`, `false`, in any case) if it is
  /// one, an empty cell if it is empty, and a string otherwise.
  public func set(input: String, column: Int, row: Int) throws {
    if input.hasPrefix("'") {
      self.set(.makeString(String(input.dropFirst())), column: column, row: row)
    } else if input.hasPrefix("=") {
      try self.set(formula: String(input.dropFirst()), syntax: .cs, column: column, row: row)
    } else if input.hasPrefix("#=") {
      try self.set(formula: String(input.dropFirst(2)), syntax: .lispkit,
                   column: column, row: row)
    } else {
      self.set(CSGridSheet.value(of: input), column: column, row: row)
    }
  }

  /// Sets the cell with name `name`, e.g. `B3`, to `input` (see `set(input:column:row:)`).
  public func set(_ name: String, to input: String) throws {
    guard let ref = CSReferenceName.parse(name), ref.isCell,
          let column = ref.from.column, let row = ref.from.row else {
      throw RuntimeError.custom("error", "invalid cell name $0", [.makeString(name)])
    }
    try self.set(input: input, column: column, row: row)
  }

  /// Defines the named table `name`; nil removes it.
  public func set(table: DataFrame?, named name: String) {
    self.tables[name] = table
    self.workbook.invalidate([], tables: [(self, name)])
  }

  /// Returns the value of an input that is not a formula (see `set(input:column:row:)`).
  public static func value(of input: String) -> Expr {
    if input.isEmpty {
      return .void
    } else if let num = Int64(input) {
      return .fixnum(num)
    } else if input.contains(where: { $0.isNumber }), let num = Double(input) {
      return .flonum(num)
    }
    switch input.lowercased() {
      case "true":
        return .true
      case "false":
        return .false
      default:
        return .makeString(input)
    }
  }

  // MARK: - Reading cells

  /// Returns the input of the cell at `column` and `row`: the text that sets the cell to
  /// its content when it is typed into the cell (see `set(input:column:row:)`), e.g. for a
  /// formula bar. A formula is returned with its leading `=` or `#=`, and a string that
  /// would not be read as a string, e.g. "123", with a leading `'`. Values that have no
  /// input of their own, e.g. lists, are returned as formulas computing them.
  public func input(column: Int, row: Int) -> String {
    switch self.cells[Position(column: column, row: row)] {
      case .none:
        return ""
      case .value(let value):
        return self.input(of: value)
      case .formula(let formula, _):
        return (formula.syntax == .cs ? "=" : "#=") + formula.source
    }
  }

  /// Returns the input of the cell with name `name`, e.g. `B3`.
  public func input(_ name: String) throws -> String {
    guard let ref = CSReferenceName.parse(name), ref.isCell,
          let column = ref.from.column, let row = ref.from.row else {
      throw RuntimeError.custom("error", "invalid cell name $0", [.makeString(name)])
    }
    return self.input(column: column, row: row)
  }

  /// Returns the input that sets a cell to `value`.
  private func input(of value: Expr) -> String {
    switch value {
      case .void:
        return ""
      case .fixnum(let num):
        return String(num)
      case .flonum(let num) where num.isFinite:
        return String(num)
      case .true:
        return "true"
      case .false:
        return "false"
      case .string(let str):
        let text = str as String
        if text.hasPrefix("'") || text.hasPrefix("=") || text.hasPrefix("#=") {
          return "'" + text
        }
        if case .string(_) = CSGridSheet.value(of: text) {
          return text
        }
        return "'" + text
      default:
        return "=" + self.workbook.cs.write(value)
    }
  }

  /// Returns the formula of a formula cell, or nil.
  public func formula(column: Int, row: Int) -> CSFormula? {
    guard case .some(.formula(let formula, _)) = self.cells[Position(column: column, row: row)] else {
      return nil
    }
    return formula
  }

  /// Returns the text shown in the cell at `column` and `row`, computing it if it is
  /// pending: the display form of its value, in the syntax of its formula for formula cells
  /// (strings without quotes, `#t` or `true`), or `#ERROR: ` followed by the error message.
  public func text(column: Int, row: Int) -> String {
    let result = self.result(column: column, row: row)
    if let error = result.error {
      return "#ERROR: " + error.message
    }
    let syntax = self.formula(column: column, row: row)?.syntax ?? .cs
    switch result.value ?? .void {
      case .void:
        return ""
      case let value:
        return self.workbook.cs.display(value, syntax: syntax)
    }
  }

  /// Returns the text shown in the cell with name `name`, e.g. `B3`.
  public func text(_ name: String) throws -> String {
    guard let ref = CSReferenceName.parse(name), ref.isCell,
          let column = ref.from.column, let row = ref.from.row else {
      throw RuntimeError.custom("error", "invalid cell name $0", [.makeString(name)])
    }
    return self.text(column: column, row: row)
  }

  /// Returns the result of the cell at `column` and `row`, computing it if it is pending.
  /// This must not be called while LispKit evaluates code.
  public func result(column: Int, row: Int) -> CSFormulaResult {
    let pos = Position(column: column, row: row)
    switch self.cells[pos] {
      case .none:
        return CSFormulaResult(value: .void, error: nil, dependencies: [])
      case .value(let value):
        return CSFormulaResult(value: value, error: nil, dependencies: [])
      case .formula(let formula, .none):
        return self.workbook.cs.evaluate(formula, sheet: self, column: column, row: row)
      case .formula(_, .some(let result)):
        return result
    }
  }

  /// Returns the result of the cell with name `name`, e.g. `B3`.
  public func result(_ name: String) throws -> CSFormulaResult {
    guard let ref = CSReferenceName.parse(name), ref.isCell,
          let column = ref.from.column, let row = ref.from.row else {
      throw RuntimeError.custom("error", "invalid cell name $0", [.makeString(name)])
    }
    return self.result(column: column, row: row)
  }

  /// Clears the cached results of all formulas of this sheet.
  public func invalidateFormulas() {
    for (pos, content) in self.cells {
      if case .formula(let formula, .some(_)) = content {
        self.cells[pos] = .formula(formula, nil)
      }
    }
  }

  /// Computes all pending formulas of this sheet.
  public func recalculate() {
    for (pos, content) in self.cells {
      if case .formula(_, .none) = content {
        _ = self.result(column: pos.column, row: pos.row)
      }
    }
  }

  /// Clears the cached results of the formulas of this sheet that depend on one of the
  /// cells `changed` or tables `tables`, and returns their positions.
  internal func invalidate(dependingOn changed: [(CSGridSheet, Position)],
                           tables: [(CSGridSheet, String)]) -> [(CSGridSheet, Position)] {
    var res: [(CSGridSheet, Position)] = []
    for (pos, content) in self.cells {
      guard case .formula(let formula, .some(let result)) = content else {
        continue
      }
      let depends = result.dependencies.contains { dependency in
        changed.contains { (sheet, cell) in
          dependency.includes(sheet: sheet, column: cell.column, row: cell.row)
        } || tables.contains { (sheet, name) in
          dependency == .table(sheet, name: name)
        }
      }
      if depends {
        self.cells[pos] = .formula(formula, nil)
        res.append((self, pos))
      }
    }
    return res
  }

  // MARK: - CSV

  /// Sets the cells of this sheet to the content of CSV text `csv`, starting at `A1`. Each
  /// unquoted field is read as if it was typed into its cell (see `set(input:column:row:)`),
  /// so fields starting with `=` are formulas. Quoted fields are strings, except fields
  /// starting with `=` or `#=`, which are formulas, and fields starting with `'`, which
  /// are the strings after the `'`. Empty fields leave their cells empty.
  public func load(csv: String) throws {
    for (row, fields) in CSGridSheet.parse(csv: csv).enumerated() {
      for (column, field) in fields.enumerated() {
        if field.quoted {
          if field.text.hasPrefix("=") || field.text.hasPrefix("#=") ||
             field.text.hasPrefix("'") {
            try self.set(input: field.text, column: column, row: row)
          } else {
            self.set(.makeString(field.text), column: column, row: row)
          }
        } else if !field.text.isEmpty {
          try self.set(input: field.text, column: column, row: row)
        }
      }
    }
  }

  /// The content of this sheet as CSV text, starting at `A1`: the inputs of the cells (see
  /// `input(column:row:)`), quoted if they contain a comma, a quotation mark or a line
  /// break. `load(csv:)` reads the text back into the same cells. Trailing empty fields of
  /// a row are left out.
  public var csv: String {
    guard let area = self.usedArea else {
      return ""
    }
    var lines: [String] = []
    for row in 0...area.rows.upperBound {
      var fields = (0...area.columns.upperBound).map { column in
        CSGridSheet.csvField(self.input(column: column, row: row))
      }
      while fields.last == "" {
        fields.removeLast()
      }
      lines.append(fields.joined(separator: ","))
    }
    return lines.joined(separator: "\n") + "\n"
  }

  /// Returns `input` as a CSV field.
  private static func csvField(_ input: String) -> String {
    guard input.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) else {
      return input
    }
    return "\"" + input.replacingOccurrences(of: "\"", with: "\"\"") + "\""
  }

  /// Splits CSV text into records of fields (RFC 4180, with `,` as separator).
  internal static func parse(csv: String) -> [[(text: String, quoted: Bool)]] {
    var records: [[(text: String, quoted: Bool)]] = []
    var record: [(text: String, quoted: Bool)] = []
    var field = ""
    var quoted = false
    var inQuotes = false
    var chars = csv.makeIterator()
    var pending: Character? = nil
    func next() -> Character? {
      if let ch = pending {
        pending = nil
        return ch
      }
      return chars.next()
    }
    func endField() {
      record.append((field, quoted))
      field = ""
      quoted = false
    }
    while let ch = next() {
      if inQuotes {
        if ch == "\"" {
          if let following = next() {
            if following == "\"" {
              field.append("\"")
            } else {
              inQuotes = false
              pending = following
            }
          } else {
            inQuotes = false
          }
        } else {
          field.append(ch)
        }
      } else if ch == "\"" && field.isEmpty {
        inQuotes = true
        quoted = true
      } else if ch == "," {
        endField()
      } else if ch == "\n" || ch == "\r\n" || ch == "\r" {
        endField()
        records.append(record)
        record = []
      } else {
        field.append(ch)
      }
    }
    if !field.isEmpty || quoted || !record.isEmpty {
      endField()
      records.append(record)
    }
    return records
  }
}
