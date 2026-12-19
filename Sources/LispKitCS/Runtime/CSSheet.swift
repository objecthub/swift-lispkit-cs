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
  /// gives the data frame to CS code as a table; the host may cache it until the table
  /// changes. This method is only called for tables that `tableArea(named:)` does not
  /// return a region for.
  open func table(named name: String) throws -> DataFrame? {
    return nil
  }

  /// Returns the region of this sheet that holds the named table `name`, or nil if the
  /// table is not a region of this sheet. CS reads such a table from the cells of the
  /// region, like `range->table`: the first row holds the column names, and the other rows
  /// the data. Formulas that read the table then depend on the cells of the region, too.
  /// When rows or columns are inserted or deleted, the host adjusts the region with
  /// `CSArea.adjusted(for:)`.
  open func tableArea(named name: String) -> CSArea? {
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

extension CSArea {

  /// Returns this area after `change`, or nil if all of its rows or columns were deleted.
  /// The area grows and shrinks like the range references of formulas (see
  /// `CSSheetChange`).
  public func adjusted(for change: CSSheetChange) -> CSArea? {
    var res = self
    if change.affectsRows {
      guard let rows = change.adjusted(self.rows) else {
        return nil
      }
      res.rows = rows
    } else {
      guard let columns = change.adjusted(self.columns) else {
        return nil
      }
      res.columns = columns
    }
    return res
  }
}

///
/// A change of the shape of a sheet: `count` rows or columns inserted before the row or
/// column with index `at`, or `count` rows or columns deleted starting at index `at`.
/// Indices are zero-based.
///
/// References follow the cells they refer to, whether or not they are marked with `$`;
/// `$` only matters for copying formulas. For a range of rows (and likewise for columns):
///
/// - Rows inserted before the first row of the range move it; rows inserted after its
///   first row and up to its last row extend it; rows inserted after it leave it unchanged.
/// - Deleting some of its rows shrinks it; deleting all of its rows makes it invalid.
///
/// Whole columns are not affected by inserting or deleting rows, and whole rows not by
/// inserting or deleting columns. Cells moved beyond the last column `ZZZ` are lost.
///
public enum CSSheetChange: Hashable, CustomStringConvertible {
  case insertRows(at: Int, count: Int)
  case deleteRows(at: Int, count: Int)
  case insertColumns(at: Int, count: Int)
  case deleteColumns(at: Int, count: Int)

  /// Does this change insert or delete rows (rather than columns)?
  public var affectsRows: Bool {
    switch self {
      case .insertRows(_, _), .deleteRows(_, _):
        return true
      case .insertColumns(_, _), .deleteColumns(_, _):
        return false
    }
  }

  /// The index of the first row or column that is inserted or deleted
  public var index: Int {
    switch self {
      case .insertRows(let at, _), .deleteRows(let at, _),
           .insertColumns(let at, _), .deleteColumns(let at, _):
        return at
    }
  }

  /// The number of rows or columns that are inserted or deleted
  public var count: Int {
    switch self {
      case .insertRows(_, let n), .deleteRows(_, let n),
           .insertColumns(_, let n), .deleteColumns(_, let n):
        return n
    }
  }

  /// Does this change insert rows or columns (rather than delete them)?
  public var isInsertion: Bool {
    switch self {
      case .insertRows(_, _), .insertColumns(_, _):
        return true
      case .deleteRows(_, _), .deleteColumns(_, _):
        return false
    }
  }

  /// The largest index along the changed axis
  private var maxIndex: Int {
    return self.affectsRows ? Int.max : CSReferenceName.maxColumn
  }

  /// Returns the new index of the row or column with index `index` along the changed axis,
  /// or nil if it was deleted or moved beyond the last column.
  public func adjusted(_ index: Int) -> Int? {
    let (at, n) = (self.index, self.count)
    if self.isInsertion {
      guard index >= at else {
        return index
      }
      return index <= self.maxIndex - n ? index + n : nil
    } else if index < at {
      return index
    } else if index >= at + n {
      return index - n
    } else {
      return nil
    }
  }

  /// Returns the new bounds of the rows or columns `interval` along the changed axis, or
  /// nil if all of them were deleted or moved beyond the last column.
  public func adjusted(_ interval: ClosedRange<Int>) -> ClosedRange<Int>? {
    let (at, n) = (self.index, self.count)
    let (lo, hi) = (interval.lowerBound, interval.upperBound)
    if self.isInsertion {
      let newLo = lo >= at ? lo + n : lo
      let newHi = hi >= at ? hi + n : hi
      guard newLo <= self.maxIndex else {
        return nil
      }
      return newLo...min(newHi, self.maxIndex)
    }
    let end = at + n
    if lo >= at && hi < end {
      return nil
    }
    let newLo = lo < at ? lo : (lo >= end ? lo - n : at)
    let newHi = hi < at ? hi : (hi >= end ? hi - n : at - 1)
    return newLo...newHi
  }

  /// Returns the new position of the cell at `column` and `row`, or nil if it was deleted
  /// or moved beyond the last column.
  public func adjusted(column: Int, row: Int) -> (column: Int, row: Int)? {
    if self.affectsRows {
      return self.adjusted(row).map { (column, $0) }
    } else {
      return self.adjusted(column).map { ($0, row) }
    }
  }

  public var description: String {
    switch self {
      case .insertRows(let at, let n):
        return "insert \(n) row(s) at \(CSReferenceName.row(at))"
      case .deleteRows(let at, let n):
        return "delete \(n) row(s) at \(CSReferenceName.row(at))"
      case .insertColumns(let at, let n):
        return "insert \(n) column(s) at \(CSReferenceName.column(at))"
      case .deleteColumns(let at, let n):
        return "delete \(n) column(s) at \(CSReferenceName.column(at))"
    }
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
  /// keep their absolute coordinates. A reference that would move off the sheet (before
  /// column A or row 1, or beyond column ZZZ) becomes the invalid reference `#REF`. Throws
  /// an error if the formula is not `relocatable`.
  public func relocated(columns: Int, rows: Int) throws -> String {
    return try self.rewritten { ref in
      ref.reference.relocated(columns: columns, rows: rows)
    }
  }

  /// Returns the source of this formula after `change` was made to the sheet called
  /// `sheet`, or nil if the formula does not refer to that sheet or its references stay
  /// the same. `formulaSheet` tells whether the formula belongs to that sheet, so that
  /// its references without a sheet (and those qualified with `self`) refer to it. Other
  /// references are recognized by the name of the sheet they are qualified with, e.g.
  /// `Data.A1`; references through other variables holding sheets are not adjusted.
  /// References to deleted cells become the invalid reference `#REF`. Throws an error if
  /// the formula is not `relocatable`.
  public func adjusted(for change: CSSheetChange,
                       sheet: String,
                       formulaSheet: Bool) throws -> String? {
    let affected = self.references.contains { ref in
      ref.inCurrentSheet ? formulaSheet : ref.sheetName == sheet
    }
    guard affected else {
      return nil
    }
    let source = try self.rewritten { ref in
      if ref.inCurrentSheet ? formulaSheet : ref.sheetName == sheet {
        return ref.reference.adjusted(for: change)
      }
      return ref.reference
    }
    return source == self.source ? nil : source
  }

  /// Returns the source of this formula with each reference `ref` replaced with
  /// `transform(ref)`.
  private func rewritten(_ transform: (CSFormulaReference) -> CSReference) throws -> String {
    guard self.relocatable else {
      throw RuntimeError.custom("error", "the references of formula $0 cannot be located",
                                [.makeString(self.source)])
    }
    let source = Array(self.source.unicodeScalars)
    var result = ""
    var offset = 0
    for ref in self.references {
      result.unicodeScalars.append(contentsOf: source[offset..<ref.offset])
      offset = ref.offset + ref.length
      let new = transform(ref)
      guard new.isInvalid && self.syntax == .lispkit else {
        result += new.text
        continue
      }
      // LispKit's reader ends a symbol at `#`, so `#REF` needs to be written within bars,
      // together with the sheet it is qualified with: `|#REF|` and `|Data.#REF|`
      var start = ref.offset
      if start > 0 && source[start - 1] == "." {
        start -= (ref.sheet ?? "self").unicodeScalars.count + 1
      }
      if start > 0 && source[start - 1] == "|" {
        result += "#REF"
      } else {
        result.unicodeScalars.removeLast(ref.offset - start)
        result += "|" + String(String.UnicodeScalarView(source[start..<ref.offset])) + "#REF|"
      }
    }
    result.unicodeScalars.append(contentsOf: source[offset...])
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

  /// The name of the variable that the reference is qualified with, e.g. `Data` for
  /// `Data.A1` and `Q1 Data` for `` `Q1 Data`.A1 ``; nil if the reference is not qualified
  /// with a variable
  public let sheetName: String?

  /// Does the reference refer to the current sheet, i.e. the sheet of the formula? True
  /// for references without a sheet and for references qualified with `self`
  public let inCurrentSheet: Bool
}

extension CSReference {

  /// Returns this reference moved by `columns` and `rows`, except for coordinates marked
  /// with `$`, or the invalid reference `#REF` if it would move off the sheet.
  public func relocated(columns: Int, rows: Int) -> CSReference {
    func move(_ coord: Coordinate) -> Coordinate? {
      var res = coord
      if let column = coord.column, !coord.columnAbsolute {
        res.column = column + columns
        guard res.column! >= 0 && res.column! <= CSReferenceName.maxColumn else {
          return nil
        }
      }
      if let row = coord.row, !coord.rowAbsolute {
        res.row = row + rows
        guard res.row! >= 0 else {
          return nil
        }
      }
      return res
    }
    guard !self.isInvalid else {
      return self
    }
    var res = self
    guard let from = move(self.from) else {
      return .invalid
    }
    res.from = from
    if let to = self.to {
      guard let to = move(to) else {
        return .invalid
      }
      res.to = to
    }
    res.text = CSReferenceName.text(of: res)
    return res
  }

  /// Returns this reference after `change` was made to its sheet: it follows the cells it
  /// refers to (see `CSSheetChange`). A reference to cells that were all deleted becomes
  /// the invalid reference `#REF`.
  public func adjusted(for change: CSSheetChange) -> CSReference {
    guard !self.isInvalid else {
      return self
    }
    let rows = change.affectsRows
    func get(_ coord: Coordinate) -> Int? {
      return rows ? coord.row : coord.column
    }
    func set(_ coord: inout Coordinate, _ value: Int) {
      if rows {
        coord.row = value
      } else {
        coord.column = value
      }
    }
    var res = self
    if let to = self.to {
      guard let a = get(self.from), let b = get(to) else {
        return self    // Whole columns for row changes, whole rows for column changes
      }
      guard let interval = change.adjusted(min(a, b)...max(a, b)) else {
        return .invalid
      }
      var newTo = to
      set(&res.from, a <= b ? interval.lowerBound : interval.upperBound)
      set(&newTo, a <= b ? interval.upperBound : interval.lowerBound)
      res.to = newTo
    } else {
      guard let a = get(self.from) else {
        return self
      }
      guard let index = change.adjusted(a) else {
        return .invalid
      }
      set(&res.from, index)
    }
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
    guard !ref.isInvalid else {
      return "#REF"
    }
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
