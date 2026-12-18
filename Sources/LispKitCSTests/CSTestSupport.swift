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

/// Creates a fresh LispKit context for tests.
func makeTestContext() -> (Context, TestDelegate) {
  let delegate = TestDelegate()
  let context = LispKitContext(delegate: delegate,
                               commandLineArguments: [],
                               includeDocumentPath: nil)
  return (context, delegate)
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
  let (context, delegate) = makeTestContext()
  retain(delegate)
  return try! CSContext(context: context)
}()

/// A CS context with spreadsheet references enabled, for translation tests
let referenceTranslationContext: CSContext = {
  let (context, delegate) = makeTestContext()
  retain(delegate)
  return try! CSContext(context: context, options: CSOptions(referencesEnabled: true))
}()

/// Delegates must outlive their contexts; suites run in parallel, so access is locked
nonisolated(unsafe) private var retainedDelegates: [TestDelegate] = []
private let retainedDelegatesLock = NSLock()

/// Keeps `delegates` alive until the end of the test run.
func retain(_ delegates: TestDelegate...) {
  retainedDelegatesLock.withLock {
    retainedDelegates.append(contentsOf: delegates)
  }
}

/// Translates `source`; returns the s-expressions of the top-level items, one per line,
/// or the diagnostics if there are errors.
func translation(_ source: String, references: Bool = false) -> String {
  let cs = references ? referenceTranslationContext : translationContext
  let (exprs, diagnostics) = cs.translate(cs.parse(program: source))
  let errors = diagnostics.filter { $0.isError }
  if !errors.isEmpty {
    return "errors: " + errors.map { $0.message }.joined(separator: "; ")
  }
  return exprs.map { sexpr($0, cs.context.symbols) }.joined(separator: "\n")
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
