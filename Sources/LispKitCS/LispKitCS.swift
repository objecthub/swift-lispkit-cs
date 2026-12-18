//
//  LispKitCS.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 10/12/2026.
//

import Foundation
import LispKit

/// Options for parsing a piece of LispKit CS code. They are passed with every call that
/// parses code, since one CS context parses both programs and cell formulas.
public struct CSOptions: Equatable {

  /// Enables spreadsheet references such as `A1`, `B*`, `A1:C3` and `Self` (F5, F12).
  /// Otherwise, these are plain identifiers.
  public var referencesEnabled: Bool

  public init(referencesEnabled: Bool = false) {
    self.referencesEnabled = referencesEnabled
  }

  /// The default options for programs: without spreadsheet references
  public static let program = CSOptions(referencesEnabled: false)

  /// The default options for cell formulas: with spreadsheet references
  public static let formula = CSOptions(referencesEnabled: true)
}

///
/// `CSContext` connects LispKit CS to a LispKit context: it parses CS source code, translates
/// it into LispKit expressions and evaluates them.
///
/// There is one CS context per LispKit context: the library `(lispkit cs native)` of the
/// LispKit context owns it and creates it when it is first requested, e.g. with
/// ``shared(in:)``. Whether spreadsheet references are enabled is an option of each call
/// that parses code (``CSOptions``), so the same CS context parses programs and cell
/// formulas.
///
/// Like LispKit code in general, CS code should be evaluated in a bootstrapped LispKit
/// context (`Context.bootstrap()`); otherwise, `try`/`catch` does not catch the errors
/// raised by primitives such as `1 / 0`. The order in which the LispKit context is
/// bootstrapped and its CS context is created does not matter.
///
/// Parsing never throws; it returns the syntax tree together with all diagnostics. The
/// `compile` and `eval` methods throw the first error as a LispKit `RuntimeError` of kind
/// "syntax error", with the position of the error in the CS source.
///
public final class CSContext {

  /// The LispKit context. It owns this CS context through its library
  /// `(lispkit cs native)`, so the reference is unowned, as in LispKit's own objects.
  public unowned let context: Context

  /// The CS core environment (D12)
  public let core: CSCoreEnvironment

  /// The CS printer used by `cs-write`, `cs-display` and `cs-string`
  public let printer: CSPrinter

  /// The filename extension of files with CS programs, e.g. `Tour.lcs` ("LispKit with
  /// conventional syntax"). `cs-load` appends it to paths of files that do not exist.
  public static let fileExtension = "lcs"

  /// The library that CS code needs in its environment: `(lispkit cs)`. The translation
  /// of CS syntax refers only to the CS core environment, so CS code needs no other library;
  /// which procedures it can call by name is chosen with the libraries of its environment.
  public static let csLibrary: [String] = ["lispkit", "cs"]

  /// The libraries `makeEnvironment()` imports by default, in addition to `(lispkit cs)`
  public static let defaultLibraries: [[String]] = [["lispkit", "base"],
                                                    ["lispkit", "date-time"]]

  /// Returns the CS context of `context`. The first request registers the prelude
  /// `(lispkit cs)` with the LispKit context and creates the CS context.
  public static func shared(in context: Context) throws -> CSContext {
    try CSCoreEnvironment.registerPrelude(in: context)
    guard let native = try? context.libraries.lookup(CSNativeLibrary.self) else {
      throw RuntimeError.custom("error", "cannot load library (lispkit cs native)", [])
    }
    return try native.csContext()
  }

  /// Creates the CS context owned by `native`; only `CSNativeLibrary` calls this.
  internal init(native: CSNativeLibrary) throws {
    self.context = native.context
    self.core = try CSCoreEnvironment(context: native.context)
    self.printer = native.printer
    self.printer.currentSheet = { [unowned self] in self.currentSheet }
  }

  /// The evaluations in progress, innermost last: their environments and options
  private var evaluations: [(env: Env, options: CSOptions)] = []

  /// The environment of the innermost CS evaluation in progress; `cs-load` loads CS files
  /// into it by default.
  public var currentEnvironment: Env? {
    return self.evaluations.last?.env
  }

  /// The options of the innermost CS evaluation in progress; `cs-load` parses CS files with
  /// them.
  public var currentOptions: CSOptions? {
    return self.evaluations.last?.options
  }

  /// The interaction environment of the LispKit context, prepared for CS
  private var interactionEnvironment: Env? = nil

  /// The default environment of CS code: the interaction environment of the LispKit
  /// context, so that CS and Scheme code share their definitions, and procedures such as
  /// `load` and `interaction-environment` refer to it. When it is first used, `(lispkit cs)`
  /// is imported into it, and nothing else: the host chooses the other libraries, e.g.
  /// `(lispkit base)` or `(scheme base)`, as for Scheme code. Hosts that need separate
  /// environments, e.g. one per document, create them with `makeEnvironment(importing:)`.
  public var environment: Env {
    get throws {
      if let env = self.interactionEnvironment {
        return env
      }
      let env = Env(self.context.environment)
      try self.importLibraries([CSContext.csLibrary], into: env)
      self.interactionEnvironment = env
      return env
    }
  }

  /// Creates a new environment, separate from the default environment `environment`, and
  /// imports `(lispkit cs)` and then `libraries` into it.
  public func makeEnvironment(importing libraries: [[String]] = CSContext.defaultLibraries)
                throws -> Env {
    let env = Env(Environment(in: self.context))
    try self.importLibraries([CSContext.csLibrary] + libraries, into: env)
    return env
  }

  /// Imports `libraries` into the global environment `env`.
  public func importLibraries(_ libraries: [[String]], into env: Env) throws {
    guard let environment = env.environment else {
      throw RuntimeError.custom("error", "cannot import libraries into a local environment", [])
    }
    let result = self.context.evaluator.execute { _ in
      for library in libraries {
        try environment.import(library)
      }
      return .void
    }
    if case .error(let error) = result {
      throw error
    }
  }

  // MARK: - Parsing and translation

  /// Parses a CS program.
  public func parse(program: String, options: CSOptions = .program) -> CSParseResult {
    let parser = CSParser(source: program,
                          symbols: self.context.symbols,
                          referencesEnabled: options.referencesEnabled)
    return parser.parseProgram()
  }

  /// Parses a single CS expression, e.g. a cell formula.
  public func parse(formula: String,
                    options: CSOptions = .formula) -> (expr: CSExpr?,
                                                      diagnostics: [CSDiagnostic]) {
    let parser = CSParser(source: formula,
                          symbols: self.context.symbols,
                          referencesEnabled: options.referencesEnabled)
    let (expr, diagnostics) = parser.parseFormula()
    return (expr, diagnostics)
  }

  /// Translates parsed top-level items into LispKit expressions, one per item. The returned
  /// diagnostics include those of the parser.
  public func translate(_ result: CSParseResult) -> (exprs: [Expr], diagnostics: [CSDiagnostic]) {
    let diagnostics = CSDiagnostics()
    diagnostics.append(result.diagnostics)
    let translator = CSTranslator(core: self.core, diagnostics: diagnostics)
    let exprs = translator.translate(program: result.statements)
    return (exprs, diagnostics.all)
  }

  /// Compiles a CS program into LispKit expressions; throws the first error.
  public func compile(program: String,
                      sourceId: UInt16 = SourceManager.consoleSourceId,
                      options: CSOptions = .program) throws -> [Expr] {
    let (exprs, diagnostics) = self.translate(self.parse(program: program, options: options))
    if let error = diagnostics.first(where: { $0.isError }) {
      throw error.runtimeError(sourceId: sourceId)
    }
    return exprs
  }

  /// Compiles a CS formula into a LispKit expression; throws the first error.
  public func compile(formula: String,
                      sourceId: UInt16 = SourceManager.consoleSourceId,
                      options: CSOptions = .formula) throws -> Expr {
    let (expr, parseDiagnostics) = self.parse(formula: formula, options: options)
    let diagnostics = CSDiagnostics()
    diagnostics.append(parseDiagnostics)
    var result = Expr.void
    if let expr = expr {
      result = CSTranslator(core: self.core, diagnostics: diagnostics).translate(expr)
    }
    if let error = diagnostics.all.first(where: { $0.isError }) {
      throw error.runtimeError(sourceId: sourceId)
    }
    return result
  }

  // MARK: - Evaluation

  /// Evaluates a CS program in `env` (by default, `environment`) and returns the value of
  /// its last top-level item. Syntax errors and uncaught runtime errors are thrown.
  public func eval(program: String,
                   sourceId: UInt16 = SourceManager.consoleSourceId,
                   options: CSOptions = .program,
                   in env: Env? = nil) throws -> Expr {
    let exprs = try self.compile(program: program, sourceId: sourceId, options: options)
    return try self.evaluate(exprs, in: try env ?? self.environment, options: options)
  }

  /// Evaluates a CS formula in `env` (by default, `environment`). Syntax errors and uncaught
  /// runtime errors are thrown.
  public func eval(formula: String,
                   sourceId: UInt16 = SourceManager.consoleSourceId,
                   options: CSOptions = .formula,
                   in env: Env? = nil) throws -> Expr {
    let expr = try self.compile(formula: formula, sourceId: sourceId, options: options)
    return try self.evaluate([expr], in: try env ?? self.environment, options: options)
  }

  /// Evaluates the top-level expressions `exprs` one after the other and returns the value
  /// of the last one. The evaluation ends with the first uncaught exception, which is
  /// thrown, or with a call of `exit`.
  ///
  /// LispKit itself continues with the next top-level expression after an object that no
  /// handler catches was raised with `raise` or `error`, and returns such an object as the
  /// result of the evaluation, where it could not be told apart from a value. This method
  /// stops at the uncaught exception instead, and turns a raised object that is not an error
  /// object into an error.
  private func evaluate(_ exprs: [Expr], in env: Env, options: CSOptions) throws -> Expr {
    guard let evaluator = self.context.evaluator else {
      throw RuntimeError.custom("error", "the LispKit context has no evaluator", [])
    }
    // LispKit cannot start a top-level evaluation while it is evaluating code, e.g. when a
    // sheet hook evaluates a program
    guard !evaluator.isRunning() else {
      throw RuntimeError.custom("error", "cannot evaluate CS code while LispKit evaluates code", [])
    }
    self.evaluations.append((env, options))
    let formulaDepth = self.formulaFrames.count
    defer {
      self.evaluations.removeLast()
      // Formulas of pending cells that did not end, e.g. because of `exit`
      self.formulaFrames.removeLast(self.formulaFrames.count - formulaDepth)
    }
    let result = evaluator.execute { machine in
      var res = Expr.void
      for expr in exprs {
        res = try machine.eval(expr: expr, in: env, as: CSContext.topLevelName)
        if case .error(let err) = res, err.descriptor == .uncaught {
          if err.irritants.count == 1, case .error(_) = err.irritants[0] {
            return res
          }
          let error = RuntimeError.custom("error", "uncaught exception: $0", err.irritants)
          if let stackTrace = err.stackTrace {
            error.attach(stackTrace: stackTrace)
          }
          return .error(error.attach(callTrace: err.callTrace))
        }
        if evaluator.exitTriggered {
          return res
        }
      }
      return res
    }
    if case .error(let error) = result {
      throw error
    }
    return result
  }

  // MARK: - Sheets and formulas [F5, F12]

  /// The sheet that `Self` and references without a sheet denote outside of formula
  /// evaluations, e.g. in a REPL with a sheet. Nil by default: then `Self` and such
  /// references are errors outside of formulas.
  public var defaultSheet: CSSheet? = nil

  /// A formula evaluation in progress: its sheet, its cell (if any) and what it read
  internal final class FormulaFrame {
    let sheet: CSSheet
    let column: Int?
    let row: Int?
    var dependencies: [CSDependency] = []
    var recorded: Set<CSDependency> = []

    init(sheet: CSSheet, column: Int?, row: Int?) {
      self.sheet = sheet
      self.column = column
      self.row = row
    }

    func record(_ dependency: CSDependency) {
      if self.recorded.insert(dependency).inserted {
        self.dependencies.append(dependency)
      }
    }
  }

  /// The formula evaluations in progress, innermost last. A formula that reads a pending
  /// cell evaluates the cell's formula within its own evaluation.
  internal private(set) var formulaFrames: [FormulaFrame] = []

  /// The result of the outermost formula evaluation that ended last
  private var lastFormulaResult: CSFormulaResult? = nil

  /// The current sheet: the sheet of the innermost formula evaluation in progress, or
  /// `defaultSheet` outside of formula evaluations.
  public var currentSheet: CSSheet? {
    return self.formulaFrames.last?.sheet ?? self.defaultSheet
  }

  /// Binds the name of `sheet` to `sheet` in the global environment `env` (by default,
  /// `environment`), so that references such as `Data.A1` reach it. A definition of the
  /// same name in `env` replaces the binding.
  public func bind(sheet: CSSheet, in env: Env? = nil) throws {
    guard let environment = try (env ?? self.environment).environment else {
      throw RuntimeError.custom("error", "cannot bind a sheet in a local environment", [])
    }
    environment.define(self.context.symbols.intern(sheet.name), as: .object(sheet))
  }

  /// Parses and translates `source`, a formula without a leading `=`, for evaluation in
  /// `env` (by default, `environment`). Spreadsheet references are enabled. Syntax errors
  /// are thrown.
  public func makeFormula(_ source: String,
                          in env: Env? = nil,
                          sourceId: UInt16 = SourceManager.consoleSourceId) throws -> CSFormula {
    guard let environment = try (env ?? self.environment).environment else {
      throw RuntimeError.custom("error", "formulas need a global environment", [])
    }
    let expr = try self.compile(formula: source, sourceId: sourceId, options: .formula)
    return CSFormula(source: source,
                     references: self.references(in: source),
                     expr: expr,
                     environment: environment)
  }

  /// Returns the spreadsheet references of formula `source`.
  private func references(in source: String) -> [CSFormulaReference] {
    let tokens = CSScanner(source: source,
                           symbols: self.context.symbols,
                           referencesEnabled: true,
                           diagnostics: CSDiagnostics()).scan()
    // Maps the positions of the tokens to offsets in Unicode scalars
    var offsets: [CSPosition: Int] = [:]
    var line = 1
    var column = 1
    let scalars = Array(source.unicodeScalars)
    for (i, ch) in scalars.enumerated() {
      offsets[CSPosition(line: line, column: column)] = offsets[CSPosition(line: line,
                                                                           column: column)] ?? i
      if ch == "\n" || (ch == "\r" && (i + 1 == scalars.count || scalars[i + 1] != "\n")) {
        line += 1
        column = 1
      } else if ch != "\r" {
        column += 1
      }
    }
    offsets[CSPosition(line: line, column: column)] = scalars.count
    var res: [CSFormulaReference] = []
    for (i, token) in tokens.enumerated() {
      guard token.kind == .reference, let ref = token.reference,
            let start = offsets[token.pos], let end = offsets[token.end] else {
        continue
      }
      var sheet: String? = nil
      if i >= 2 && tokens[i - 1].isPunct(".") && !tokens[i - 1].spaceBefore &&
         tokens[i - 2].kind == .ident {
        sheet = tokens[i - 2].lexeme
      }
      res.append(CSFormulaReference(reference: ref, offset: start, length: end - start,
                                    sheet: sheet))
    }
    return res
  }

  /// Evaluates `formula` with `sheet` as the current sheet and returns its value or error,
  /// together with its dependencies. Errors are returned, never thrown. If `column` and `row`
  /// are given, the formula is the formula of that cell of `sheet`: the result is also
  /// reported with `sheet.computed(_:column:row:)`, and a formula that reads its own cell,
  /// directly or through other pending cells, fails with a circular reference error.
  ///
  /// Formulas that read pending cells (see `CSSheet.cell(column:row:)`) evaluate them
  /// within this evaluation. This method must not be called while LispKit evaluates code,
  /// e.g. from within `CSSheet.cell(column:row:)`.
  public func evaluate(_ formula: CSFormula,
                       sheet: CSSheet,
                       column: Int? = nil,
                       row: Int? = nil) -> CSFormulaResult {
    func failure(_ error: RuntimeError) -> CSFormulaResult {
      return CSFormulaResult(value: nil, error: error, dependencies: [])
    }
    guard let evaluator = self.context.evaluator else {
      return failure(RuntimeError.custom("error", "the LispKit context has no evaluator", []))
    }
    guard !evaluator.isRunning() else {
      return failure(RuntimeError.custom("error",
        "cannot evaluate a formula while LispKit evaluates code; " +
        "return pending cells from CSSheet.cell(column:row:) instead", []))
    }
    let sym = self.context.symbols.intern("cs-evaluate-formula")
    guard case .some(.procedure(let proc)) = self.core.environment[sym] else {
      return failure(RuntimeError.custom("error", "cannot find cs-evaluate-formula", []))
    }
    let depth = self.formulaFrames.count
    self.lastFormulaResult = nil
    defer {
      self.formulaFrames.removeLast(self.formulaFrames.count - depth)
    }
    let args: Expr = .makeList(.object(sheet),
                               column.map { .fixnum(Int64($0)) } ?? .false,
                               row.map { .fixnum(Int64($0)) } ?? .false,
                               .object(formula))
    let result = evaluator.execute { machine in
      try machine.apply(.procedure(proc), to: args)
    }
    if let res = self.lastFormulaResult {
      return res
    }
    if case .error(let error) = result {
      return failure(error)
    }
    if evaluator.exitTriggered {
      return failure(RuntimeError.custom("error", "formula $0 called exit",
                                         [.makeString(formula.source)]))
    }
    return failure(RuntimeError.custom("error", "evaluation of formula $0 ended unexpectedly",
                                       [.makeString(formula.source)]))
  }

  /// Starts the evaluation of `formula` with `sheet` as the current sheet; for the formula
  /// of a cell, fails if the cell is already being evaluated.
  internal func beginFormula(sheet: CSSheet, column: Int?, row: Int?) throws {
    if let column = column, let row = row,
       let start = self.formulaFrames.firstIndex(where: {
         $0.sheet === sheet && $0.column == column && $0.row == row
       }) {
      let cells = self.formulaFrames[start...].map { frame in
        (frame.sheet === sheet ? "" : frame.sheet.name + ".") +
          CSReferenceName.cell(column: frame.column!, row: frame.row!)
      }
      throw RuntimeError.custom("error", "circular reference: $0",
                                [.makeString((cells + [cells[0]]).joined(separator: " → "))])
    }
    self.formulaFrames.append(FormulaFrame(sheet: sheet, column: column, row: row))
  }

  /// Ends the innermost formula evaluation with `outcome`, which is `(ok . value)` or
  /// `(error . obj)`, and reports the result to the sheet of a cell formula.
  internal func endFormula(_ outcome: Expr) throws {
    guard let frame = self.formulaFrames.popLast() else {
      throw RuntimeError.custom("error", "no formula evaluation in progress", [])
    }
    let result: CSFormulaResult
    switch outcome {
      case .pair(.symbol(let status), let obj) where status.identifier == "ok":
        result = CSFormulaResult(value: obj, error: nil, dependencies: frame.dependencies)
      case .pair(_, .error(let error)):
        result = CSFormulaResult(value: nil, error: error, dependencies: frame.dependencies)
      case .pair(_, let obj):
        result = CSFormulaResult(value: nil,
                                 error: RuntimeError.custom("error", "uncaught exception: $0",
                                                            [obj]),
                                 dependencies: frame.dependencies)
      default:
        throw RuntimeError.custom("error", "invalid formula outcome $0", [outcome])
    }
    if let column = frame.column, let row = frame.row {
      frame.sheet.computed(result, column: column, row: row)
    }
    if self.formulaFrames.isEmpty {
      self.lastFormulaResult = result
    }
  }

  /// Records `dependency` for the innermost formula evaluation in progress.
  internal func record(_ dependency: CSDependency) {
    self.formulaFrames.last?.record(dependency)
  }

  // MARK: - Errors

  /// The name of the procedures that evaluate top-level expressions; call traces of CS
  /// errors omit them.
  public static let topLevelName = "<top-level>"

  /// Formats `error` like LispKit's `printableDescription(context:)`, but with the call
  /// trace returned by `callTrace(of:)`.
  public func printableDescription(of error: RuntimeError) -> String {
    var traced = error
    if error.descriptor == .uncaught, error.irritants.count == 1,
       case .error(let inner) = error.irritants[0] {
      // LispKit formats the error object that was raised, including its traces
      traced = inner
    }
    var description = error.printableDescription(context: self.context,
                                                 stackTraceHeader: nil)
    if let trace = self.callTrace(of: traced), !trace.isEmpty {
      description += "\ncall trace: " + trace.joined(separator: ", ")
    }
    return description
  }

  /// The call trace of `error` without the frames that only exist because of how CS code
  /// is evaluated: the procedures evaluating top-level expressions, and the procedures that
  /// `throw` (i.e. `raise`) leaves on top of the stack when no handler catches the object.
  /// Calls beyond the recorded call trace are summarized as `+n calls`.
  public func callTrace(of error: RuntimeError) -> [String]? {
    let stack = error.stackTrace ?? []
    guard let calls = error.callTrace ?? (stack.isEmpty ? nil : stack.map { $0.name }) else {
      return nil
    }
    let raiseProc = self.context.evaluator.raiseProc
    var raising = true
    var hidden = Set<Int>()
    for (i, proc) in stack.enumerated() {
      if raising && (proc === raiseProc || proc.originalName == "_raise-uncaught") {
        hidden.insert(i)
        continue
      }
      raising = false
      if proc.originalName == CSContext.topLevelName {
        hidden.insert(i)
      }
    }
    var trace: [String] = []
    for (i, call) in calls.enumerated() where !hidden.contains(i) {
      trace.append(call)
    }
    if stack.count > calls.count {
      let more = (calls.count..<stack.count).filter { !hidden.contains($0) }.count
      if more > 0 {
        trace.append(more == 1 ? "+1 call" : "+\(more) calls")
      }
    }
    return trace
  }
}
