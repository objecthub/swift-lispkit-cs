//
//  CSSheet.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import TabularData
import LispKit

///
/// A sheet of a spreadsheet application, as seen by CS [F5, F12]. Sheets are host objects:
/// an application subclasses `CSSheet` and answers the hooks below from its own sheet model.
/// A sheet is a LispKit value, so it can be bound to a variable (see `CSContext.bind(sheet:in:)`),
/// e.g. `Data`, and references such as `Data.B2` read its cells.
///
/// Sheets are read-only for CS code: CS reads cells, ranges and named tables, and the host
/// changes cells by its own means. The host must not change cells while a formula is being
/// evaluated.
///
/// Coordinates are zero-based: `A1` is column 0, row 0.
///
open class CSSheet: NativeObject {

  /// The type of sheet values
  public static let type = Type.objectType(Symbol(uninterned: "sheet"))

  public override init() {
    super.init()
  }

  public override var type: Type {
    return CSSheet.type
  }

  /// The name of the sheet. CS prints sheets and references into other sheets with it,
  /// e.g. `Data.A1`, so it should be the name to which the sheet is bound.
  open var name: String {
    preconditionFailure("CSSheet.name must be overridden")
  }

  /// Returns the content of the cell at `column` and `row`: `.value(.void)` for an empty
  /// cell, `.value(v)` for a cell holding value `v` (e.g. a formula cell whose value is
  /// known), or `.pending(formula)` for a formula cell whose value needs to be computed. CS
  /// then evaluates the formula and reports the result with `computed(_:column:row:)`.
  ///
  /// This method may throw, e.g. for a cell beyond the size of the sheet, or for a formula
  /// cell whose evaluation failed; the error is raised in the code that reads the cell.
  open func cell(column: Int, row: Int) throws -> CSCell {
    return .value(.void)
  }

  /// The smallest area that contains all non-empty cells, or nil if the sheet is empty.
  /// Whole columns and rows (`B*`, `*3`) extend over this area.
  open var usedArea: CSArea? {
    return nil
  }

  /// Returns the named table `name` of this sheet, or nil if there is no such table. CS
  /// gives the data frame to CS code as a table; the host may cache it until the table's
  /// region changes.
  open func table(named name: String) throws -> DataFrame? {
    return nil
  }

  /// The names of the named tables of this sheet; editors offer them as completions after
  /// the name of the sheet, e.g. `Data.`
  open var tableNames: [String] {
    return []
  }

  /// Called after CS has computed a formula of this sheet: for a pending cell returned by
  /// `cell(column:row:)`, and for `CSContext.evaluate(_:sheet:column:row:)` with a cell.
  /// The host typically stores the value (or the error) and the dependencies of the cell.
  open func computed(_ result: CSFormulaResult, column: Int, row: Int) {
  }

  public override var string: String {
    return "#<sheet \(self.name)>"
  }

  public override var tagString: String {
    return "sheet \(self.name)"
  }

  public override func unpack(in context: Context) -> Exprs {
    return [.makeString(self.identityString), .makeString(self.name)]
  }
}

///
/// The content of a cell, as returned by `CSSheet.cell(column:row:)`.
///
public enum CSCell {

  /// A value; void for an empty cell
  case value(Expr)

  /// A formula whose value needs to be computed
  case pending(CSFormula)
}

///
/// A rectangular area of a sheet, with zero-based columns and rows.
///
public struct CSArea: Hashable, CustomStringConvertible {
  public var columns: ClosedRange<Int>
  public var rows: ClosedRange<Int>

  public init(columns: ClosedRange<Int>, rows: ClosedRange<Int>) {
    self.columns = columns
    self.rows = rows
  }

  /// Returns true if the area contains the cell at `column` and `row`.
  public func contains(column: Int, row: Int) -> Bool {
    return self.columns.contains(column) && self.rows.contains(row)
  }

  public var description: String {
    return CSReferenceName.cell(column: self.columns.lowerBound, row: self.rows.lowerBound) +
           ":" +
           CSReferenceName.cell(column: self.columns.upperBound, row: self.rows.upperBound)
  }
}

///
/// What a formula evaluation read from sheets [F12]. Dependencies are recorded as the
/// reference procedures are called, so they reflect the path the evaluation took:
/// `if A1 > 0 then B1 else C1` depends on `A1` and either `B1` or `C1`.
///
public enum CSDependency: Hashable, CustomStringConvertible {

  /// A single cell, read with `cell-ref`
  case cell(CSSheet, column: Int, row: Int)

  /// A range, created with `range-ref` (whether or not it is iterated). Whole columns and
  /// rows have nil for the missing coordinates; they depend on the whole column or row, not
  /// only on its used area.
  case range(CSSheet, column1: Int?, row1: Int?, column2: Int?, row2: Int?)

  /// A named table, read with `table-ref`
  case table(CSSheet, name: String)

  /// The sheet of the dependency
  public var sheet: CSSheet {
    switch self {
      case .cell(let sheet, _, _), .range(let sheet, _, _, _, _), .table(let sheet, _):
        return sheet
    }
  }

  /// Returns true if the dependency includes the cell at `column` and `row` of `sheet`.
  /// Tables include no cells, since only the host knows their regions.
  public func includes(sheet: CSSheet, column: Int, row: Int) -> Bool {
    guard sheet === self.sheet else {
      return false
    }
    switch self {
      case .cell(_, let c, let r):
        return c == column && r == row
      case .range(_, let c1, let r1, let c2, let r2):
        return (c1 == nil || (c1! <= column && column <= c2!)) &&
               (r1 == nil || (r1! <= row && row <= r2!))
      case .table(_, _):
        return false
    }
  }

  public static func == (lhs: CSDependency, rhs: CSDependency) -> Bool {
    switch (lhs, rhs) {
      case (.cell(let s1, let c1, let r1), .cell(let s2, let c2, let r2)):
        return s1 === s2 && c1 == c2 && r1 == r2
      case (.range(let s1, let a1, let b1, let c1, let d1),
            .range(let s2, let a2, let b2, let c2, let d2)):
        return s1 === s2 && a1 == a2 && b1 == b2 && c1 == c2 && d1 == d2
      case (.table(let s1, let n1), .table(let s2, let n2)):
        return s1 === s2 && n1 == n2
      default:
        return false
    }
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(ObjectIdentifier(self.sheet))
    switch self {
      case .cell(_, let c, let r):
        hasher.combine(0)
        hasher.combine(c)
        hasher.combine(r)
      case .range(_, let c1, let r1, let c2, let r2):
        hasher.combine(1)
        hasher.combine(c1)
        hasher.combine(r1)
        hasher.combine(c2)
        hasher.combine(r2)
      case .table(_, let name):
        hasher.combine(2)
        hasher.combine(name)
    }
  }

  public var description: String {
    switch self {
      case .cell(let sheet, let c, let r):
        return sheet.name + "." + CSReferenceName.cell(column: c, row: r)
      case .range(let sheet, let c1, let r1, let c2, let r2):
        return sheet.name + "." + CSReferenceName.range(column1: c1, row1: r1,
                                                        column2: c2, row2: r2)
      case .table(let sheet, let name):
        return sheet.name + "." + name
    }
  }
}

///
/// The result of evaluating a formula: its value or its error, and what it read.
///
public struct CSFormulaResult {

  /// The value of the formula, or nil if its evaluation failed
  public let value: Expr?

  /// The error of the formula: a syntax error, an uncaught runtime error, or an error
  /// raised by a cell it read. Nil if the evaluation succeeded.
  public let error: RuntimeError?

  /// The cells, ranges and tables the evaluation read, in the order in which they were
  /// first read; also recorded for failed evaluations, so that a formula that failed on an
  /// empty cell is recomputed when that cell changes.
  public let dependencies: [CSDependency]

  public init(value: Expr?, error: RuntimeError?, dependencies: [CSDependency]) {
    self.value = value
    self.error = error
    self.dependencies = dependencies
  }

  /// True if the evaluation succeeded
  public var succeeded: Bool {
    return self.error == nil
  }
}

///
/// A compiled formula [F12]. `CSContext.makeFormula(_:in:)` parses and translates a formula
/// once; evaluating it again does not parse it again. A formula is also a LispKit value, so
/// that a sheet can hand a pending formula to CS.
///
public final class CSFormula: NativeObject {

  /// The type of formula values
  public static let type = Type.objectType(Symbol(uninterned: "formula"))

  /// The source code of the formula, without its leading `=` or `#=`
  public let source: String

  /// The syntax of the formula; its values are written in the same syntax
  public let syntax: CSSyntax

  /// The spreadsheet references of the formula, in source order
  public let references: [CSFormulaReference]

  /// The translated formula
  public let expr: Expr

  /// The environment in which the formula is evaluated
  public let environment: Environment

  /// True if all references could be located in the source, so that the formula can be
  /// relocated; false only for LispKit formulas with references written with escapes
  public let relocatable: Bool

  /// The compiled formula: a procedure without parameters; compiled on first use
  private var compiled: Procedure? = nil

  internal init(source: String,
                syntax: CSSyntax,
                references: [CSFormulaReference],
                relocatable: Bool,
                expr: Expr,
                environment: Environment) {
    self.source = source
    self.syntax = syntax
    self.references = references
    self.relocatable = relocatable
    self.expr = expr
    self.environment = environment
  }

  public override var type: Type {
    return CSFormula.type
  }

  /// Returns the formula as a procedure without parameters.
  public func procedure() throws -> Procedure {
    if let proc = self.compiled {
      return proc
    }
    let code = try Compiler.compile(expr: .makeList(self.expr),
                                    in: .global(self.environment),
                                    optimize: true)
    let proc = Procedure((self.syntax == .cs ? "=" : "#=") + self.source, code)
    self.compiled = proc
    return proc
  }

  /// Returns the source of this formula with its relative references moved by `columns`
  /// and `rows`, as when a formula is copied to another cell. References marked with `$`
  /// keep their absolute coordinates. Throws an error if a reference would move off the
  /// sheet (before column A or row 1).
  public func relocated(columns: Int, rows: Int) throws -> String {
    guard self.relocatable else {
      throw RuntimeError.custom("error", "the references of formula $0 cannot be located",
                                [.makeString(self.source)])
    }
    var result = ""
    var scalars = self.source.unicodeScalars[...]
    var offset = 0
    for ref in self.references {
      let prefix = scalars.prefix(ref.offset - offset)
      result.unicodeScalars.append(contentsOf: prefix)
      scalars = scalars.dropFirst(ref.offset - offset + ref.length)
      offset = ref.offset + ref.length
      result += try ref.reference.relocated(columns: columns, rows: rows).text
    }
    result.unicodeScalars.append(contentsOf: scalars)
    return result
  }

  /// The formula as it is entered: `=` followed by the source for CS syntax, `#=` for
  /// LispKit syntax
  public var input: String {
    return (self.syntax == .cs ? "=" : "#=") + self.source
  }

  public override var string: String {
    return "#<formula \(self.input)>"
  }

  public override var tagString: String {
    return "formula \(self.input)"
  }

  public override func unpack(in context: Context) -> Exprs {
    return [.makeString(self.identityString), .makeString(self.source)]
  }
}

///
/// A spreadsheet reference within the source of a formula.
///
public struct CSFormulaReference: Hashable {

  /// The reference, with its `$` markers
  public let reference: CSReference

  /// The offset of the reference in the formula source, in Unicode scalars
  public let offset: Int

  /// The length of the reference in the formula source, in Unicode scalars
  public let length: Int

  /// The source text of the sheet expression if the reference is qualified with a sheet
  /// name, e.g. `Data` for `Data.A1` or `` `Q1 Data` `` for `` `Q1 Data`.A1 ``; nil for a
  /// reference into the current sheet
  public let sheet: String?
}

extension CSReference {

  /// Returns this reference moved by `columns` and `rows`, except for coordinates marked
  /// with `$`.
  public func relocated(columns: Int, rows: Int) throws -> CSReference {
    func move(_ coord: Coordinate) throws -> Coordinate {
      var res = coord
      if let column = coord.column, !coord.columnAbsolute {
        res.column = column + columns
        guard res.column! >= 0 && res.column! <= CSReferenceName.maxColumn else {
          throw RuntimeError.custom("error", "reference $0 moves off the sheet",
                                    [.makeString(self.text)])
        }
      }
      if let row = coord.row, !coord.rowAbsolute {
        res.row = row + rows
        guard res.row! >= 0 else {
          throw RuntimeError.custom("error", "reference $0 moves off the sheet",
                                    [.makeString(self.text)])
        }
      }
      return res
    }
    var res = self
    res.from = try move(self.from)
    res.to = try self.to.map(move)
    res.text = CSReferenceName.text(of: res)
    return res
  }
}

///
/// Names of cells and ranges [F5]: `A1` is column 0, row 0; `Z` is column 25 and `AA`
/// column 26. Columns have one to three letters.
///
public enum CSReferenceName {

  /// The largest column index, `ZZZ`
  public static let maxColumn = 26 + 26 * 26 + 26 * 26 * 26 - 1

  /// Returns the letters of column `index`, e.g. `AA` for 26.
  public static func column(_ index: Int) -> String {
    var n = index
    var letters: [Character] = []
    repeat {
      letters.append(Character(Unicode.Scalar(UInt8(65 + n % 26))))
      n = n / 26 - 1
    } while n >= 0
    return String(letters.reversed())
  }

  /// Returns the label of row `index`, e.g. `1` for 0.
  public static func row(_ index: Int) -> String {
    return String(index + 1)
  }

  /// Returns the name of the cell at `column` and `row`, e.g. `B3`.
  public static func cell(column: Int, row: Int) -> String {
    return self.column(column) + self.row(row)
  }

  /// Returns the name of a range, e.g. `A1:C3`, `B*`, `B*:D*`, `*3` or `*1:*3`. A whole
  /// column or row that consists of a single column or row has a short name (`B*`).
  public static func range(column1: Int?, row1: Int?, column2: Int?, row2: Int?) -> String {
    switch (column1, row1, column2, row2) {
      case (.some(let c1), .some(let r1), .some(let c2), .some(let r2)):
        return self.cell(column: c1, row: r1) + ":" + self.cell(column: c2, row: r2)
      case (.some(let c1), .none, .some(let c2), .none):
        return c1 == c2 ? self.column(c1) + "*"
                        : self.column(c1) + "*:" + self.column(c2) + "*"
      case (.none, .some(let r1), .none, .some(let r2)):
        return r1 == r2 ? "*" + self.row(r1) : "*" + self.row(r1) + ":*" + self.row(r2)
      default:
        return "?"
    }
  }

  /// Returns the source text of `ref`, with its `$` markers.
  public static func text(of ref: CSReference) -> String {
    func coordinate(_ coord: CSReference.Coordinate) -> String {
      var res = ""
      if let column = coord.column {
        res += (coord.columnAbsolute ? "$" : "") + self.column(column)
      } else {
        res += "*"
      }
      if let row = coord.row {
        res += (coord.rowAbsolute ? "$" : "") + self.row(row)
      } else {
        res += "*"
      }
      return res
    }
    var text = coordinate(ref.from)
    if let to = ref.to {
      text += ":" + coordinate(to)
    }
    return text
  }

  /// Parses a cell or range name such as `B3`, `$A$1:C3`, `B*` or `*1:*3`. `$` markers are
  /// accepted; lowercase and malformed names return nil.
  public static func parse(_ name: String) -> CSReference? {
    let parts = name.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 1 || parts.count == 2,
          let from = self.coordinate(parts[0]) else {
      return nil
    }
    var ref = CSReference(kind: from.0, from: from.1, to: nil, text: name)
    if parts.count == 2 {
      guard let to = self.coordinate(parts[1]), to.0 == from.0 else {
        return nil
      }
      ref.to = to.1
    }
    return ref
  }

  /// Parses `$A$1`, `$B*` or `*$3`.
  private static func coordinate(_ str: Substring) -> (CSReference.Kind, CSReference.Coordinate)? {
    var chars = str.unicodeScalars[...]
    var columnAbsolute = false
    var rowAbsolute = false
    var column: Int? = nil
    var row: Int? = nil
    if chars.first == "*" {
      chars = chars.dropFirst()
    } else {
      if chars.first == "$" {
        columnAbsolute = true
        chars = chars.dropFirst()
      }
      var letters = 0
      var index = 0
      while let ch = chars.first, ch.value >= 65 && ch.value <= 90 {
        index = index * 26 + Int(ch.value - 64)
        letters += 1
        chars = chars.dropFirst()
      }
      guard letters >= 1 && letters <= 3 else {
        return nil
      }
      column = index - 1
    }
    if column != nil && chars.first == "*" {
      chars = chars.dropFirst()
    } else {
      if chars.first == "$" {
        rowAbsolute = true
        chars = chars.dropFirst()
      }
      guard let first = chars.first, first.value >= 49 && first.value <= 57 else {
        return nil
      }
      var index = 0
      while let ch = chars.first, ch.value >= 48 && ch.value <= 57 {
        guard index < Int.max / 10 - 10 else {
          return nil
        }
        index = index * 10 + Int(ch.value - 48)
        chars = chars.dropFirst()
      }
      row = index - 1
    }
    guard chars.isEmpty, column != nil || row != nil else {
      return nil
    }
    let kind: CSReference.Kind = column == nil ? .row : (row == nil ? .column : .cell)
    return (kind, CSReference.Coordinate(column: column,
                                         row: row,
                                         columnAbsolute: columnAbsolute,
                                         rowAbsolute: rowAbsolute))
  }
}
