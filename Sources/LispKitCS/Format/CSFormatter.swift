//
//  CSFormatter.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation
import LispKit

///
/// The result of formatting or converting source code: the new text, or nil if the code
/// has syntax errors, together with the diagnostics. Warnings point out parts of a
/// conversion that could not be expressed in the target syntax as one would write them,
/// e.g. Scheme code that is embedded in CS code with `@( … )`.
///
public struct CSFormatResult {
  /// The formatted or converted code, or nil if there are errors
  public let text: String?
  /// The errors and warnings
  public let diagnostics: [CSDiagnostic]

  public init(text: String?, diagnostics: [CSDiagnostic]) {
    self.text = text
    self.diagnostics = diagnostics
  }

  /// True if there is at least one error.
  public var hasErrors: Bool {
    return self.diagnostics.contains { $0.isError }
  }
}

extension CSContext {

  // MARK: - Formatting

  /// Formats a CS program: it is laid out with consistent indentation, spacing and line
  /// breaks, keeping its comments, the spelling of its literals and operators, and single
  /// blank lines between statements. Programs with syntax errors are not formatted.
  public func format(program source: String,
                     options: CSOptions = .program,
                     format: CSFormatOptions = .default) -> CSFormatResult {
    let parser = CSParser(source: source,
                          symbols: self.context.symbols,
                          referencesEnabled: options.referencesEnabled)
    let result = parser.parseProgram()
    guard !result.hasErrors else {
      return CSFormatResult(text: nil, diagnostics: result.diagnostics)
    }
    let printer = CSSourcePrinter(printer: self.printer, options: format,
                                  tokens: parser.tokens, comments: parser.comments)
    printer.setSource(source)
    return CSFormatResult(text: printer.program(result.statements),
                          diagnostics: result.diagnostics)
  }

  /// Formats a CS formula, an expression with spreadsheet references by default.
  public func format(formula source: String,
                     options: CSOptions = .formula,
                     format: CSFormatOptions = .default) -> CSFormatResult {
    let parser = CSParser(source: source,
                          symbols: self.context.symbols,
                          referencesEnabled: options.referencesEnabled)
    let (expr, diagnostics) = parser.parseFormula()
    guard let formula = expr, !diagnostics.contains(where: { $0.isError }) else {
      return CSFormatResult(text: nil, diagnostics: diagnostics)
    }
    let printer = CSSourcePrinter(printer: self.printer, options: format,
                                  tokens: parser.tokens, comments: parser.comments)
    printer.setSource(source)
    return CSFormatResult(text: printer.formula(formula), diagnostics: diagnostics)
  }

  // MARK: - Conversion

  /// Converts a program between CS syntax and LispKit syntax. The result contains the
  /// converted program, or nil if the program has errors, and the diagnostics, including
  /// warnings about code that is converted into its expansion.
  public func convert(program source: String,
                      from: CSSyntax,
                      to: CSSyntax,
                      options: CSOptions = .program,
                      format: CSFormatOptions = .default) -> CSFormatResult {
    switch (from, to) {
      case (.cs, .cs):
        return self.format(program: source, options: options, format: format)
      case (.lispkit, .lispkit):
        return CSFormatResult(text: source, diagnostics: [])
      case (.cs, .lispkit):
        return self.toLispKit(source, formula: false, options: options, format: format)
      case (.lispkit, .cs):
        return self.fromLispKit(source, formula: false, options: options, format: format)
    }
  }

  /// Converts a formula between CS syntax and LispKit syntax; the formula is given and
  /// returned without the leading `=` or `#=`.
  public func convert(formula source: String,
                      from: CSSyntax,
                      to: CSSyntax,
                      options: CSOptions = .formula,
                      format: CSFormatOptions = .default) -> CSFormatResult {
    switch (from, to) {
      case (.cs, .cs):
        return self.format(formula: source, options: options, format: format)
      case (.lispkit, .lispkit):
        return CSFormatResult(text: source, diagnostics: [])
      case (.cs, .lispkit):
        return self.toLispKit(source, formula: true, options: options, format: format)
      case (.lispkit, .cs):
        return self.fromLispKit(source, formula: true, options: options, format: format)
    }
  }

  private func fromLispKit(_ source: String,
                           formula: Bool,
                           options: CSOptions,
                           format: CSFormatOptions) -> CSFormatResult {
    let data: [Expr]
    do {
      data = try CSLispKitTranslator.parse(source, symbols: self.context.symbols,
                                           sourceId: SourceManager.unknownSourceId)
    } catch let error as RuntimeError {
      let message = error.printableDescription(context: self.context, typeOpen: "",
                                               typeClose: "", irritantSeparator: ", ",
                                               positionHeader: nil, stackTraceHeader: nil)
      return CSFormatResult(text: nil, diagnostics: [
        CSDiagnostic(.error, message, at: CSPosition(line: 1, column: 1))
      ])
    } catch {
      return CSFormatResult(text: nil, diagnostics: [
        CSDiagnostic(.error, error.localizedDescription, at: CSPosition(line: 1, column: 1))
      ])
    }
    let shape = CSLispKitShape(source: source)
    let converter = CSFromLispKit(cs: self, referencesEnabled: options.referencesEnabled)
    let printer = CSSourcePrinter(printer: self.printer, options: format, tokens: [],
                                  comments: [])
    let text: String
    if formula {
      guard data.count == 1 else {
        return CSFormatResult(text: nil, diagnostics: [
          CSDiagnostic(.error, "a formula consists of one expression",
                       at: CSPosition(line: 1, column: 1))
        ])
      }
      let expr = converter.formula(data[0], shape: shape)
      printer.external = converter.external
      text = printer.formula(expr)
    } else {
      let statements = converter.program(data, shape: shape)
      printer.external = converter.external
      text = printer.program(statements)
    }
    return CSFormatResult(text: text, diagnostics: converter.diagnostics.all)
  }

  private func toLispKit(_ source: String,
                         formula: Bool,
                         options: CSOptions,
                         format: CSFormatOptions) -> CSFormatResult {
    let parser = CSParser(source: source,
                          symbols: self.context.symbols,
                          referencesEnabled: options.referencesEnabled)
    var statements: [CSStatement] = []
    var expr: CSExpr? = nil
    var diagnostics: [CSDiagnostic]
    if formula {
      (expr, diagnostics) = parser.parseFormula()
    } else {
      let result = parser.parseProgram()
      statements = result.statements
      diagnostics = result.diagnostics
    }
    guard !diagnostics.contains(where: { $0.isError }), !formula || expr != nil else {
      return CSFormatResult(text: nil, diagnostics: diagnostics)
    }
    let collected = CSDiagnostics()
    let translator = CSTranslator(core: self.core, diagnostics: collected)
    let positions = CSSourcePrinter(printer: self.printer, options: format,
                                    tokens: parser.tokens, comments: parser.comments)
    let converter = CSToLispKit(context: self.context, options: format,
                                tokens: parser.tokens, comments: parser.comments,
                                source: source)
    converter.core = self.core
    converter.prepare(translator, positions: positions)
    let text: String
    if let expr = expr {
      let code = translator.translate(expr)
      text = collected.hasErrors ? "" : converter.formula(code)
    } else {
      let code = translator.readableProgram(statements)
      text = collected.hasErrors ? "" : converter.program(code, core: self.core)
    }
    diagnostics.append(contentsOf: collected.all)
    return CSFormatResult(text: collected.hasErrors ? nil : text, diagnostics: diagnostics)
  }
}
