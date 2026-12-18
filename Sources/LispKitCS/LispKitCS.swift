//
//  LispKitCS.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 10/12/2026.
//

import Foundation
import LispKit

/// Options for parsing and evaluating LispKit CS code.
public struct CSOptions {

  /// Enables spreadsheet references such as `A1`, `B*` and `A1:C3` (F5)
  public var referencesEnabled: Bool

  public init(referencesEnabled: Bool = false) {
    self.referencesEnabled = referencesEnabled
  }

  public static let `default` = CSOptions()
}

///
/// `CSContext` connects LispKit CS to a LispKit context: it parses CS source code, translates
/// it into LispKit expressions and evaluates them.
///
/// Parsing never throws; it returns the syntax tree together with all diagnostics. The
/// `compile` and `eval` methods throw the first error as a LispKit `RuntimeError` of kind
/// "syntax error", with the position of the error in the CS source.
///
public final class CSContext {

  /// The LispKit context
  public let context: Context

  /// The CS core environment (D12)
  public let core: CSCoreEnvironment

  /// The options for parsing
  public let options: CSOptions

  /// Libraries imported by `makeEnvironment()` by default
  public static let defaultLibraries: [[String]] = [["lispkit", "base"],
                                                    ["lispkit", "date-time"],
                                                    ["lispkit", "cs"]]

  /// Creates a CS context on top of `context`; registers the prelude `(lispkit cs)` and
  /// creates the CS core environment.
  public init(context: Context, options: CSOptions = .default) throws {
    self.context = context
    self.options = options
    self.core = try CSCoreEnvironment(context: context)
    guard let native = try? context.libraries.lookup(CSNativeLibrary.self) else {
      throw RuntimeError.custom("error", "cannot load library (lispkit cs native)", [])
    }
    self.printer = native.printer
    self.printer.referencesEnabled = options.referencesEnabled
  }

  /// The CS printer used by `cs-write`, `cs-display` and `cs-string`. It is shared by all
  /// CS contexts of the LispKit context, and configured by the options of the CS context
  /// created last.
  public let printer: CSPrinter

  /// Creates a new environment for CS programs, importing `libraries`.
  public func makeEnvironment(importing libraries: [[String]] = CSContext.defaultLibraries)
                throws -> Env {
    let environment = Environment(in: self.context)
    let result = self.context.evaluator.execute { _ in
      for library in libraries {
        try environment.import(library)
      }
      return .void
    }
    if case .error(let error) = result {
      throw error
    }
    return Env(environment)
  }

  // MARK: - Parsing and translation

  /// Parses a CS program.
  public func parse(program: String) -> CSParseResult {
    let parser = CSParser(source: program,
                          symbols: self.context.symbols,
                          referencesEnabled: self.options.referencesEnabled)
    return parser.parseProgram()
  }

  /// Parses a single CS expression, e.g. a cell formula.
  public func parse(formula: String) -> (expr: CSExpr?, diagnostics: [CSDiagnostic]) {
    let parser = CSParser(source: formula,
                          symbols: self.context.symbols,
                          referencesEnabled: self.options.referencesEnabled)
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
                      sourceId: UInt16 = SourceManager.consoleSourceId) throws -> [Expr] {
    let (exprs, diagnostics) = self.translate(self.parse(program: program))
    if let error = diagnostics.first(where: { $0.isError }) {
      throw error.runtimeError(sourceId: sourceId)
    }
    return exprs
  }

  /// Compiles a CS formula into a LispKit expression; throws the first error.
  public func compile(formula: String,
                      sourceId: UInt16 = SourceManager.consoleSourceId) throws -> Expr {
    let (expr, parseDiagnostics) = self.parse(formula: formula)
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

  /// Evaluates a CS program in `env` and returns the value of its last top-level item.
  /// Syntax errors and uncaught runtime errors are thrown.
  public func eval(program: String,
                   sourceId: UInt16 = SourceManager.consoleSourceId,
                   in env: Env) throws -> Expr {
    let result = self.parse(program: program)
    let (exprs, diagnostics) = self.translate(result)
    if let error = diagnostics.first(where: { $0.isError }) {
      throw error.runtimeError(sourceId: sourceId)
    }
    var protected = Exprs()
    for (statement, expr) in zip(result.statements, exprs) {
      if case .expression(_) = statement {
        protected.append(self.protect(expr))
      } else {
        protected.append(expr)
      }
    }
    return try self.evaluate(.makeList(protected), in: env)
  }

  /// Evaluates a CS formula in `env`. Syntax errors and uncaught runtime errors are thrown.
  public func eval(formula: String,
                   sourceId: UInt16 = SourceManager.consoleSourceId,
                   in env: Env) throws -> Expr {
    let expr = try self.compile(formula: formula, sourceId: sourceId)
    return try self.evaluate(.makeList(self.protect(expr)), in: env)
  }

  /// LispKit returns a raised object that is not an error object and that no handler
  /// catches as the result of the evaluation. This wraps `expr` such that raising such an
  /// object results in an error.
  private func protect(_ expr: Expr) -> Expr {
    let obj = Expr.symbol(Symbol(uninterned: "obj"))
    let c = self.core.expr
    let clause = Expr.makeList(
      .makeList(c("not"), .makeList(c("error-object?"), obj)),
      .makeList(c("error"), .makeString("uncaught exception: $0"), obj))
    return .makeList(c("guard"), .makeList(obj, clause), expr)
  }

  private func evaluate(_ exprs: Expr, in env: Env) throws -> Expr {
    let result = self.context.evaluator.execute { machine in
      try machine.eval(exprs: exprs, in: env)
    }
    if case .error(let error) = result {
      throw error
    }
    return result
  }
}
