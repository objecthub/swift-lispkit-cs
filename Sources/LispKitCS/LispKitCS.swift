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
    // Errors that primitives throw only reach `try`/`catch` (and other exception handlers)
    // once the context is bootstrapped; bootstrap it unless the host has done so already.
    if context.evaluator.raiseProc == nil {
      try context.bootstrap()
    }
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
    return try self.evaluate(exprs, in: env)
  }

  /// Evaluates a CS formula in `env`. Syntax errors and uncaught runtime errors are thrown.
  public func eval(formula: String,
                   sourceId: UInt16 = SourceManager.consoleSourceId,
                   in env: Env) throws -> Expr {
    let expr = try self.compile(formula: formula, sourceId: sourceId)
    return try self.evaluate([expr], in: env)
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
  private func evaluate(_ exprs: [Expr], in env: Env) throws -> Expr {
    guard let evaluator = self.context.evaluator else {
      throw RuntimeError.custom("error", "the LispKit context has no evaluator", [])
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
