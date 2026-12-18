//
//  CSTestSupport.swift
//  LispKitCSTests
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import LispKit
@testable import LispKitCS

/// A context delegate that collects console output.
final class TestDelegate: ContextDelegate {
  var output = ""

  func print(_ str: String) {
    self.output += str
  }

  func read() -> String? {
    return nil
  }
}

/// Creates a fresh, bootstrapped LispKit context for tests, set up like a host would. Like a
/// host, the tests keep the context alive while its CS context is used (it refers to the
/// LispKit context with `unowned`), and keep the delegate alive as long as the context.
func makeTestContext() -> (Context, TestDelegate) {
  let delegate = TestDelegate()
  let context = LispKitContext(delegate: delegate,
                               commandLineArguments: [],
                               includeDocumentPath: nil)
  #if SWIFT_PACKAGE
  // LispKit does not bundle its libraries when it is built with the Swift Package Manager
  if let root = CSPackageResources.lispKitResources() {
    CSPackageResources.addSearchPaths(for: root, to: context)
  }
  #endif
  try! context.bootstrap()
  retain(context, delegate)
  return (context, delegate)
}

/// Returns the default environment of `cs` after importing the libraries that a host such
/// as the REPL tool imports: `(lispkit base)` and `(lispkit date-time)`.
func hostEnvironment(of cs: CSContext) throws -> Env {
  let env = try cs.environment
  try cs.importLibraries(CSContext.defaultLibraries, into: env)
  return env
}

/// Shared symbol table for tests that only scan and parse.
let testSymbols: SymbolTable = makeTestContext().0.symbols

/// Scans `source` and returns the tokens (without the final `eof` token) and diagnostics.
func scan(_ source: String, references: Bool = false) -> ([CSToken], [CSDiagnostic]) {
  let diagnostics = CSDiagnostics()
  let scanner = CSScanner(source: source,
                          symbols: testSymbols,
                          referencesEnabled: references,
                          diagnostics: diagnostics)
  var tokens = scanner.scan()
  tokens.removeLast()
  return (tokens, diagnostics.all)
}

/// Returns the token kinds and texts of `source` in a compact form, e.g. `id:x p:+ n:1`.
func tokenSummary(_ source: String, references: Bool = false) -> String {
  let (tokens, _) = scan(source, references: references)
  return tokens.map { token -> String in
    switch token.kind {
      case .ident: return "id:\(token.text)"
      case .keyword: return "kw:\(token.text)"
      case .punct: return "p:\(token.text)"
      case .number: return "n:\(token.value!)"
      case .string: return "s:\(token.value!)"
      case .char: return "c:\(token.value!)"
      case .boolean: return "b:\(token.value!)"
      case .date: return "date:\(token.lexeme)"
      case .reference: return "ref:\(token.text)"
      case .quotedList: return "q:\(token.value!)"
      case .sexpr: return "sx:\(token.value!)"
      case .error: return "err:\(token.lexeme)"
      case .eof: return "eof"
    }
  }.joined(separator: " ")
}

/// Parses `source` and returns its diagnostics as strings `line:column: message`, errors
/// only unless `warnings` is true.
func parseDiagnostics(_ source: String,
                      warnings: Bool = false,
                      references: Bool = false) -> [String] {
  let parser = CSParser(source: source, symbols: testSymbols, referencesEnabled: references)
  let result = parser.parseProgram()
  return result.diagnostics.filter { warnings || $0.isError }.map {
    "\($0.pos.line):\($0.pos.column): \($0.message)"
  }
}

/// Writes `expr` as an s-expression in which lexically qualified symbols are written as
/// their plain names and uninterned symbols are prefixed with `%`.
func sexpr(_ expr: Expr, _ symbols: SymbolTable) -> String {
  switch expr {
    case .symbol(let sym):
      let root = sym.root
      if root === symbols.intern(root.identifier) {
        return root.description
      }
      return "%" + root.identifier
    case .null:
      return "()"
    case .pair(_, _):
      var parts: [String] = []
      var current = expr
      while case .pair(let car, let cdr) = current {
        parts.append(sexpr(car, symbols))
        current = cdr
      }
      if current.isNull {
        return "(" + parts.joined(separator: " ") + ")"
      }
      return "(" + parts.joined(separator: " ") + " . " + sexpr(current, symbols) + ")"
    default:
      return expr.description
  }
}

/// A CS context for translation tests (no evaluation happens in it)
let translationContext: CSContext = {
  return try! CSContext.shared(in: makeTestContext().0)
}()

/// Test contexts and their delegates; suites run in parallel, so access is locked
nonisolated(unsafe) private var retainedObjects: [AnyObject] = []
private let retainedObjectsLock = NSLock()

/// Keeps `objects` alive until the end of the test run.
private func retain(_ objects: AnyObject...) {
  retainedObjectsLock.withLock {
    retainedObjects.append(contentsOf: objects)
  }
}

/// Translates `source`; returns the s-expressions of the top-level items, one per line,
/// or the diagnostics if there are errors.
func translation(_ source: String, references: Bool = false) -> String {
  let cs = translationContext
  let (exprs, diagnostics) = cs.translate(
    cs.parse(program: source, options: CSOptions(referencesEnabled: references)))
  let errors = diagnostics.filter { $0.isError }
  if !errors.isEmpty {
    return "errors: " + errors.map { $0.message }.joined(separator: "; ")
  }
  return exprs.map { sexpr($0, cs.context.symbols) }.joined(separator: "\n")
}

/// Translates `source`, code in LispKit syntax, into s-expressions
func lispkitTranslation(_ source: String, references: Bool = true) -> String {
  let cs = translationContext
  do {
    let exprs = try cs.compile(program: source,
                               options: CSOptions(syntax: .lispkit,
                                                  referencesEnabled: references))
    return exprs.map { sexpr($0, cs.context.symbols) }.joined(separator: "\n")
  } catch let error as RuntimeError {
    return "error: " + error.message
  } catch {
    return "error: \(error)"
  }
}

/// Parses and translates `source`; returns the errors of both as strings
/// `line:column: message`.
func translationDiagnostics(_ source: String) -> [String] {
  let cs = translationContext
  let (_, diagnostics) = cs.translate(cs.parse(program: source))
  return diagnostics.filter { $0.isError }.map {
    "\($0.pos.line):\($0.pos.column): \($0.message)"
  }
}
