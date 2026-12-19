//
//  CSNativeLibrary.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import LispKit

///
/// The native part of the CS prelude, library `(lispkit cs native)`. It provides the CS
/// printer [F9], access to datatype values [F10] and the loading of CS files to
/// `(lispkit cs runtime)`; library `(lispkit cs)` exports what is meant for users.
///
/// LispKit creates one instance of this library per LispKit context, so it owns the CS
/// context of the LispKit context (see `CSContext.shared(in:)`).
///
public final class CSNativeLibrary: NativeLibrary {

  /// The printer used by `cs-write`, `cs-display` and `cs-string`
  public let printer: CSPrinter

  /// The CS context of the LispKit context; created on first request by `csContext()`.
  /// It cannot be created by the initializer: creating its core environment imports
  /// `(lispkit cs runtime)`, which imports this library.
  private var cs: CSContext? = nil

  public required init(in context: Context) throws {
    self.printer = CSPrinter(symbols: context.symbols)
    try super.init(in: context)
  }

  public override class var name: [String] {
    return ["lispkit", "cs", "native"]
  }

  /// Returns the CS context of the LispKit context, creating it on first request.
  public func csContext() throws -> CSContext {
    if let cs = self.cs {
      return cs
    }
    let cs = try CSContext(native: self)
    self.cs = cs
    return cs
  }

  public override func declarations() {
    self.define(Procedure("cs-write-string", self.writeString))
    self.define(Procedure("cs-display-string", self.displayString))
    self.define(Procedure("cs-type-id", self.typeId))
    self.define(Procedure("cs-variant-name", self.variantName))
    self.define(Procedure("cs-load", self.load))
    // Sheets and formulas [F5, F12]
    self.define(Procedure("sheet?", self.isSheet))
    self.define(Procedure("sheet-name", self.sheetName))
    self.define(Procedure("formula?", self.isFormula))
    self.define(Procedure("current-sheet", self.currentSheet))
    self.define(Procedure("cs-sheet", self.sheet))
    self.define(Procedure("cs-sheet-cell", self.sheetCell))
    self.define(Procedure("cs-used-area", self.usedArea))
    self.define(Procedure("cs-record-range!", self.recordRange))
    self.define(Procedure("cs-begin-formula!", self.beginFormula))
    self.define(Procedure("cs-end-formula!", self.endFormula))
    self.define(Procedure("cs-formula-procedure", self.formulaProcedure))
    self.define(Procedure("cs-sheet-table", self.sheetTable))
    self.define(Procedure("cs-table-area", self.tableArea))
    self.define(Procedure("cs-reference-name", self.referenceName))
    self.define(Procedure("cs-parse-reference", self.parseReference))
  }

  /// Returns the written form of `expr` as a string.
  private func writeString(_ expr: Expr) -> Expr {
    return .makeString(self.printer.write(expr))
  }

  /// Returns the display form of `expr` as a string.
  private func displayString(_ expr: Expr) -> Expr {
    return .makeString(self.printer.display(expr))
  }

  /// Returns the type id of a value created by a type of `make-type`, such as a datatype
  /// value, or `#f` for other values. The type id is the first value that `make-type`
  /// returns, e.g. `<Tree>` for `define-datatype <Tree>`; the tag of a value is the pair
  /// of the type id and the id of its supertype.
  private func typeId(_ expr: Expr) -> Expr {
    guard case .tagged(.pair(let id, _), _) = expr else {
      return .false
    }
    return id
  }

  /// Returns the name of the variant of a datatype value, or `#f` if `expr` is not a
  /// datatype value.
  private func variantName(_ expr: Expr) -> Expr {
    guard case .tagged(_, .pair(.symbol(let name), _)) = expr else {
      return .false
    }
    return .symbol(name)
  }

  // MARK: - Sheets and formulas [F5, F12]

  private func asSheet(_ expr: Expr) throws -> CSSheet {
    guard case .object(let obj) = expr, let sheet = obj as? CSSheet else {
      throw RuntimeError.type(expr, expected: [CSSheet.type])
    }
    return sheet
  }

  private func asFormula(_ expr: Expr) throws -> CSFormula {
    guard case .object(let obj) = expr, let formula = obj as? CSFormula else {
      throw RuntimeError.type(expr, expected: [CSFormula.type])
    }
    return formula
  }

  /// Returns a coordinate, a non-negative fixnum, or nil for `#f` if `optional` is true.
  private func coordinate(_ expr: Expr, optional: Bool = false) throws -> Int? {
    if optional && expr.isFalse {
      return nil
    }
    guard case .fixnum(let num) = expr, num >= 0, num <= Int64(Int32.max) else {
      throw RuntimeError.custom("error", "invalid sheet coordinate $0; coordinates are " +
                                "non-negative exact integers", [expr])
    }
    return Int(num)
  }

  private func coordinateExpr(_ value: Int?) -> Expr {
    return value.map { .fixnum(Int64($0)) } ?? .false
  }

  private func isSheet(_ expr: Expr) -> Expr {
    guard case .object(let obj) = expr else {
      return .false
    }
    return .makeBoolean(obj is CSSheet)
  }

  private func sheetName(_ expr: Expr) throws -> Expr {
    return .makeString(try self.asSheet(expr).name)
  }

  private func isFormula(_ expr: Expr) -> Expr {
    guard case .object(let obj) = expr else {
      return .false
    }
    return .makeBoolean(obj is CSFormula)
  }

  /// `current-sheet()` returns the current sheet (`self`).
  private func currentSheet() throws -> Expr {
    guard let sheet = try self.csContext().currentSheet else {
      throw RuntimeError.custom("error", "there is no current sheet; self and references " +
                                "without a sheet can only be used in formulas", [])
    }
    return .object(sheet)
  }

  /// `(cs-sheet s)` returns sheet `s`, or the current sheet if `s` is `#f`.
  private func sheet(_ expr: Expr) throws -> Expr {
    if expr.isFalse {
      return try self.currentSheet()
    }
    return .object(try self.asSheet(expr))
  }

  /// `(cs-sheet-cell sheet column row record)` returns the value of a cell, or its formula
  /// if the cell is pending. If `record` is true, the cell is recorded as a dependency.
  private func sheetCell(_ sheet: Expr, _ column: Expr, _ row: Expr, _ record: Expr) throws -> Expr {
    let sheet = try self.asSheet(sheet)
    let column = try self.coordinate(column)!
    let row = try self.coordinate(row)!
    let cs = try self.csContext()
    if record.isTrue {
      cs.record(.cell(sheet, column: column, row: row))
    }
    switch try sheet.cell(column: column, row: row) {
      case .value(let value):
        return value
      case .pending(let formula):
        return .object(formula)
    }
  }

  /// `(cs-used-area sheet)` returns the used area of `sheet` as a list
  /// `(column1 row1 column2 row2)`, or `#f` if the sheet is empty.
  private func usedArea(_ sheet: Expr) throws -> Expr {
    guard let area = try self.asSheet(sheet).usedArea else {
      return .false
    }
    return .makeList(.fixnum(Int64(area.columns.lowerBound)), .fixnum(Int64(area.rows.lowerBound)),
                     .fixnum(Int64(area.columns.upperBound)), .fixnum(Int64(area.rows.upperBound)))
  }

  /// `(cs-record-range! sheet column1 row1 column2 row2)` records a range as a dependency.
  private func recordRange(args: Arguments) throws -> Expr {
    guard args.count == 5 else {
      throw RuntimeError.argumentCount(of: "cs-record-range!", min: 5, max: 5,
                                       args: .makeList(args))
    }
    let a = Array(args)
    try self.csContext().record(.range(try self.asSheet(a[0]),
                                       column1: try self.coordinate(a[1], optional: true),
                                       row1: try self.coordinate(a[2], optional: true),
                                       column2: try self.coordinate(a[3], optional: true),
                                       row2: try self.coordinate(a[4], optional: true)))
    return .void
  }

  /// `(cs-begin-formula! sheet column row)` starts the evaluation of a formula of `sheet`;
  /// `column` and `row` are `#f` for a formula that is not the formula of a cell.
  private func beginFormula(_ sheet: Expr, _ column: Expr, _ row: Expr) throws -> Expr {
    try self.csContext().beginFormula(sheet: try self.asSheet(sheet),
                                      column: try self.coordinate(column, optional: true),
                                      row: try self.coordinate(row, optional: true))
    return .void
  }

  /// `(cs-end-formula! outcome)` ends the innermost formula evaluation.
  private func endFormula(_ outcome: Expr) throws -> Expr {
    try self.csContext().endFormula(outcome)
    return .void
  }

  /// `(cs-formula-procedure formula)` returns the compiled formula as a thunk.
  private func formulaProcedure(_ formula: Expr) throws -> Expr {
    return .procedure(try self.asFormula(formula).procedure())
  }

  /// `(cs-sheet-table sheet name)` returns the named table `name` of `sheet` as given by
  /// the sheet, a data frame [F12]; `table-ref` calls it for tables that are not regions.
  private func sheetTable(_ sheet: Expr, _ name: Expr) throws -> Expr {
    let sheet = try self.asSheet(sheet)
    let tableName = try self.tableName(name)
    try self.csContext().record(.table(sheet, name: tableName))
    guard let frame = try sheet.table(named: tableName) else {
      throw RuntimeError.custom("error", "sheet $0 has no table $1",
                                [.makeString(sheet.name), .makeString(tableName)])
    }
    return .object(NativeDataFrame(frame))
  }

  /// `(cs-table-area sheet name)` records the named table `name` of `sheet` as a
  /// dependency and returns its region as a list `(column1 row1 column2 row2)`, or `#f` if
  /// the table is not a region of the sheet.
  private func tableArea(_ sheet: Expr, _ name: Expr) throws -> Expr {
    let sheet = try self.asSheet(sheet)
    let tableName = try self.tableName(name)
    guard let area = sheet.tableArea(named: tableName) else {
      return .false
    }
    try self.csContext().record(.table(sheet, name: tableName))
    return .makeList(.fixnum(Int64(area.columns.lowerBound)), .fixnum(Int64(area.rows.lowerBound)),
                     .fixnum(Int64(area.columns.upperBound)), .fixnum(Int64(area.rows.upperBound)))
  }

  /// Returns the name of a table, given as a symbol or a string.
  private func tableName(_ name: Expr) throws -> String {
    switch name {
      case .symbol(let sym):
        return sym.identifier
      case .string(let str):
        return str as String
      default:
        throw RuntimeError.type(name, expected: [.strType, .symbolType])
    }
  }

  /// `(cs-reference-name column1 row1 [column2 row2])` returns the name of a cell, or of a
  /// range if four coordinates are given.
  private func referenceName(args: Arguments) throws -> Expr {
    let a = Array(args)
    switch a.count {
      case 2:
        return .makeString(CSReferenceName.cell(column: try self.coordinate(a[0])!,
                                                 row: try self.coordinate(a[1])!))
      case 4:
        let c1 = try self.coordinate(a[0], optional: true)
        let r1 = try self.coordinate(a[1], optional: true)
        let c2 = try self.coordinate(a[2], optional: true)
        let r2 = try self.coordinate(a[3], optional: true)
        guard (c1 == nil) == (c2 == nil), (r1 == nil) == (r2 == nil),
              c1 != nil || r1 != nil else {
          throw RuntimeError.custom("error", "invalid range coordinates $0", [.makeList(args)])
        }
        return .makeString(CSReferenceName.range(column1: c1, row1: r1, column2: c2, row2: r2))
      default:
        throw RuntimeError.argumentCount(of: "cs-reference-name", min: 2, max: 4,
                                         args: .makeList(args))
    }
  }

  /// `(cs-parse-reference name)` parses a cell or range name and returns a list
  /// `(kind column1 row1 column2 row2)`, where `kind` is `cell` for a cell name and `range`
  /// otherwise; for a cell name, the second coordinates equal the first. Malformed names
  /// are errors.
  private func parseReference(_ name: Expr) throws -> Expr {
    let str = try name.asString()
    guard let ref = CSReferenceName.parse(str) else {
      throw RuntimeError.custom("error", "invalid cell or range name $0", [name])
    }
    let to = ref.to ?? ref.from
    let kind = self.context.symbols.intern(ref.isCell ? "cell" : "range")
    return .makeList(.symbol(kind),
                     self.coordinateExpr(ref.from.column), self.coordinateExpr(ref.from.row),
                     self.coordinateExpr(to.column), self.coordinateExpr(to.row))
  }

  // MARK: - Loading CS files

  /// `cs-load(path [, env])` evaluates the CS program in file `path` in environment `env`
  /// and returns the value of its last top-level item, or void if that item is a
  /// definition or an import. A relative path is resolved against the current directory;
  /// if there is no such file, `.lcs` is appended. Without `env`, the program is evaluated in
  /// the environment of the CS code that calls `cs-load` (e.g. the environment of the
  /// REPL), and outside of CS code in LispKit's interaction environment, like `load`. The
  /// file is parsed with the options of the calling CS code, so spreadsheet references are
  /// enabled in it if they are enabled in the code that loads it. Within the loaded
  /// program, `source-directory()` returns the directory of the file.
  /// Loading ends with the first syntax error or uncaught exception.
  private func load(args: Arguments) throws -> (Procedure, Exprs) {
    guard args.count == 1 || args.count == 2 else {
      throw RuntimeError.argumentCount(of: "cs-load", min: 1, max: 2, args: .makeList(args))
    }
    let cs = try self.csContext()
    let filename = self.resolve(try args.first!.asPath())
    let environment: Environment
    if args.count == 2 {
      environment = try args[args.startIndex + 1].asEnvironment()
    } else if let current = cs.currentEnvironment?.environment {
      environment = current
    } else {
      environment = self.context.environment
    }
    guard self.context.fileHandler.isFile(atPath: filename) else {
      throw RuntimeError.custom("error", "cs-load: cannot find file $0",
                                [args.first!])
    }
    let url = URL(fileURLWithPath: filename)
    let source: String
    do {
      source = try String(contentsOf: url, encoding: .utf8)
    } catch {
      throw RuntimeError.os(error)
    }
    // CS files are always in CS syntax; references are enabled as in the calling code
    var options = cs.currentOptions ?? .program
    options.syntax = .cs
    let parsed = cs.parse(program: source, options: options)
    let (exprs, diagnostics) = cs.translate(parsed)
    if let error = diagnostics.first(where: { $0.isError }) {
      throw error.runtimeError(sourceId: self.context.sources.obtainSourceId(for: url))
    }
    var items = exprs[...]
    switch parsed.statements.last {
      case .none, .definition(_), .importDecl(_, _):
        items.append(.makeList(.procedure(CSNativeLibrary.void)))
      case .expression(_):
        break
    }
    return try self.loadNext(items,
                             directory: self.context.fileHandler.directory(filename),
                             in: environment)
  }

  /// A procedure that returns void
  private static let void = Procedure("void", { () -> Expr in .void })

  /// Returns the absolute path of the CS file `path`
  private func resolve(_ path: String) -> String {
    let fileHandler = self.context.fileHandler
    let directory = self.context.evaluator.currentDirectoryPath
    let suffix = "." + CSContext.fileExtension
    if !fileHandler.isFile(atPath: path, relativeTo: directory) && !path.hasSuffix(suffix) &&
       fileHandler.isFile(atPath: path + suffix, relativeTo: directory) {
      return fileHandler.path(path + suffix, relativeTo: directory)
    }
    return fileHandler.path(path, relativeTo: directory)
  }

  /// Compiles the first of the top-level expressions `exprs` of a loaded file, followed by
  /// a tail call of a procedure that continues with the remaining expressions, as LispKit's
  /// `load` does. Every top-level item is compiled only after the previous ones were
  /// evaluated, so that imports and definitions are in effect for the items after them.
  private func loadNext(_ exprs: ArraySlice<Expr>,
                        directory: String,
                        in environment: Environment) throws -> (Procedure, Exprs) {
    guard let expr = exprs.first else {
      return (CSNativeLibrary.void, [])
    }
    var body = Expr.pair(expr, .null)
    let rest = exprs.dropFirst()
    if !rest.isEmpty {
      let next = Procedure("<cs-loader>", { [unowned self] (_: Arguments) in
        try self.loadNext(rest, directory: directory, in: environment)
      })
      body = .pair(expr, .pair(.makeList(.procedure(next)), .null))
    }
    let code = try Compiler.compile(expr: body,
                                    in: .global(environment),
                                    optimize: true,
                                    inDirectory: directory)
    return (Procedure(CSContext.topLevelName, code), [])
  }
}
