//
//  CSLispKitTranslator.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation
import LispKit

///
/// `CSLispKitTranslator` prepares code written in plain LispKit syntax (`CSSyntax.lispkit`)
/// for evaluation. It removes the source positions that LispKit's parser attaches to every
/// datum and, if spreadsheet references are enabled, replaces *reference symbols* with the
/// calls that CS references translate to [F5]:
///
/// - `A1`, `$B$3` become `(cell-ref #f 0 0 #f #f)` and `(cell-ref #f 1 2 #t #t)`.
/// - `A1:C9`, `B*`, `*3`, `B*:D*` and `*1:*3` become `(range-ref #f …)`.
/// - `Data.A1` and `Data.A1:C9` refer to the sheet that the variable `Data` holds: the part
///   before the last period is a variable, and the part after it a reference. `self.A1`
///   refers to the current sheet.
///
/// - `|#REF|` and `Data.#REF` are invalid references, e.g. to deleted cells: reading them
///   is an error.
///
/// Symbols within quoted data (`'A1`, `(quote A1)`, and the parts of quasiquoted data that
/// are not unquoted) and within vector literals stay symbols. There is no binding analysis:
/// as in CS, a reference symbol always reads a cell, also where it is bound as a variable.
/// The names introduced by the translation are qualified with the CS core environment.
///
public final class CSLispKitTranslator {

  /// A reference found in the code: the reference, the name of its sheet (nil for the
  /// current sheet) and its position as given by LispKit's parser
  public struct Reference {
    public let reference: CSReference
    public let sheet: String?
    public let symbol: String
    public let position: SourcePosition
  }

  private let core: CSCoreEnvironment
  private let symbols: SymbolTable
  private let referencesEnabled: Bool

  /// The references found by the translation, in source order
  public private(set) var references: [Reference] = []

  public init(core: CSCoreEnvironment, referencesEnabled: Bool) {
    self.core = core
    self.symbols = core.context.symbols
    self.referencesEnabled = referencesEnabled
  }

  /// Returns `expr`, a datum returned by LispKit's parser, as code to evaluate.
  public func translate(_ expr: Expr) -> Expr {
    switch expr {
      case .syntax(let pos, .symbol(let sym)):
        return self.translate(symbol: sym, at: pos)
      case .syntax(_, let datum):
        return self.translate(datum)
      case .symbol(let sym):
        return self.translate(symbol: sym, at: nil)
      case .pair(let head, let tail):
        if case .symbol(let sym) = CSLispKitTranslator.strip(head) {
          if sym === self.symbols.quote {
            return CSLispKitTranslator.strip(expr)
          } else if sym === self.symbols.quasiquote {
            return .pair(.symbol(sym), self.quasiquoted(tail, depth: 1))
          }
        }
        return .pair(self.translate(head), self.translateList(tail))
      default:
        return CSLispKitTranslator.strip(expr)
    }
  }

  /// Translates the elements of a (possibly improper) list.
  private func translateList(_ expr: Expr) -> Expr {
    switch expr {
      case .syntax(_, let datum):
        return self.translateList(datum)
      case .pair(let head, let tail):
        return .pair(self.translate(head), self.translateList(tail))
      case .null:
        return .null
      default:
        return self.translate(expr)
    }
  }

  /// Translates quasiquoted data at nesting level `depth`: only unquoted parts at level 1
  /// are code.
  private func quasiquoted(_ expr: Expr, depth: Int) -> Expr {
    switch expr {
      case .syntax(_, let datum):
        return self.quasiquoted(datum, depth: depth)
      case .pair(let head, let tail):
        if case .symbol(let sym) = CSLispKitTranslator.strip(head) {
          if sym === self.symbols.unquote || sym === self.symbols.unquoteSplicing {
            if depth == 1 {
              return .pair(.symbol(sym), self.translateList(tail))
            }
            return .pair(.symbol(sym), self.quasiquoted(tail, depth: depth - 1))
          } else if sym === self.symbols.quasiquote {
            return .pair(.symbol(sym), self.quasiquoted(tail, depth: depth + 1))
          }
        }
        return .pair(self.quasiquoted(head, depth: depth), self.quasiquoted(tail, depth: depth))
      default:
        return CSLispKitTranslator.strip(expr)
    }
  }

  /// Translates a symbol that is evaluated: a reference symbol becomes a call.
  private func translate(symbol sym: Symbol, at pos: SourcePosition?) -> Expr {
    guard self.referencesEnabled else {
      return .symbol(sym)
    }
    let name = sym.identifier
    var sheet: String? = nil
    var refName = name
    if let dot = name.lastIndex(of: "."), dot != name.startIndex {
      sheet = String(name[..<dot])
      refName = String(name[name.index(after: dot)...])
    }
    if refName == "#REF" {
      // An invalid reference, written `|#REF|` or `Data.#REF`
      return .makeList(self.core.expr("cs-invalid-reference"))
    }
    guard let ref = CSReferenceName.parse(refName) else {
      return .symbol(sym)
    }
    if sheet == "self" {
      sheet = nil
    }
    if let pos = pos {
      self.references.append(Reference(reference: ref, sheet: sheet, symbol: name,
                                       position: pos))
    }
    let sheetExpr: Expr = sheet.map { .symbol(self.symbols.intern($0)) } ?? .false
    func coordinate(_ value: Int?) -> Expr {
      return value.map { .fixnum(Int64($0)) } ?? .false
    }
    if ref.isCell {
      return .makeList(self.core.expr("cell-ref"), sheetExpr,
                       coordinate(ref.from.column), coordinate(ref.from.row),
                       .makeBoolean(ref.from.columnAbsolute), .makeBoolean(ref.from.rowAbsolute))
    }
    let to = ref.to ?? ref.from
    return .makeList(self.core.expr("range-ref"), sheetExpr,
                     coordinate(ref.from.column), coordinate(ref.from.row),
                     coordinate(to.column), coordinate(to.row),
                     .makeBoolean(ref.from.columnAbsolute), .makeBoolean(ref.from.rowAbsolute),
                     .makeBoolean(to.columnAbsolute), .makeBoolean(to.rowAbsolute))
  }

  /// Removes all source positions from `expr`.
  public static func strip(_ expr: Expr) -> Expr {
    switch expr {
      case .syntax(_, let datum):
        return self.strip(datum)
      case .pair(let head, let tail):
        return .pair(self.strip(head), self.strip(tail))
      default:
        return expr
    }
  }

  // MARK: - Parsing

  /// Parses `source` with LispKit's parser and returns its data; syntax errors are thrown.
  public static func parse(_ source: String,
                           symbols: SymbolTable,
                           sourceId: UInt16) throws -> [Expr] {
    let parser = Parser(symbols: symbols, input: TextInput(string: source), sourceId: sourceId)
    var data: [Expr] = []
    while !parser.finished {
      data.append(try parser.parse())
    }
    return data
  }

  /// Returns the references found by the translation as references of a formula, with
  /// their offsets in `source`, or nil if a reference cannot be located in the source,
  /// e.g. because its symbol is written with escapes.
  public func formulaReferences(in source: String) -> [CSFormulaReference]? {
    let units = Array(source.utf16)
    // UTF-16 offsets of the start of every line
    var lineStarts = [0]
    var i = 0
    while i < units.count {
      if units[i] == 13 {
        if i + 1 < units.count && units[i + 1] == 10 {
          i += 1
        }
        lineStarts.append(i + 1)
      } else if units[i] == 10 {
        lineStarts.append(i + 1)
      }
      i += 1
    }
    var res: [CSFormulaReference] = []
    for ref in self.references {
      let line = Int(ref.position.line) - 1
      guard line >= 0 && line < lineStarts.count else {
        return nil
      }
      // The column of LispKit's positions is not reliable across versions; search for the
      // symbol near it
      let approx = lineStarts[line] + max(Int(ref.position.column) - 2, 0)
      var found: Int? = nil
      for delta in [0, -1, 1, -2, 2] where approx + delta >= 0 && approx + delta <= units.count {
        let start = approx + delta
        if let offset = CSLispKitTranslator.referenceOffset(in: units, at: start, symbol: ref.symbol,
                                                            reference: ref.reference.text) {
          found = offset
          break
        }
      }
      guard let offset = found else {
        return nil
      }
      // Convert UTF-16 offsets into offsets in Unicode scalars
      let prefix = String(decoding: units[..<offset], as: UTF16.self).unicodeScalars.count
      res.append(CSFormulaReference(reference: ref.reference,
                                    offset: prefix,
                                    length: ref.reference.text.unicodeScalars.count,
                                    sheet: ref.sheet,
                                    sheetName: ref.sheet,
                                    inCurrentSheet: ref.sheet == nil))
    }
    return res
  }

  /// If `symbol` is written at `start`, plainly or within bars, returns the UTF-16 offset
  /// of its reference part `reference`.
  private static func referenceOffset(in units: [UInt16],
                                      at start: Int,
                                      symbol: String,
                                      reference: String) -> Int? {
    let sym = Array(symbol.utf16)
    let ref = Array(reference.utf16)
    // Delimiters of symbols: whitespace, `(`, `)`, `"`, `;`, `'`, `` ` ``, `,` and `|`
    func isDelimiter(_ index: Int) -> Bool {
      guard index >= 0 && index < units.count else {
        return true
      }
      return [9, 10, 13, 32, 40, 41, 34, 59, 39, 96, 44, 124].contains(units[index])
    }
    var begin = start
    let barred = begin < units.count && units[begin] == 124  // |
    if barred {
      begin += 1
    }
    let end = begin + sym.count
    guard end <= units.count,
          Array(units[begin..<end]) == sym,
          barred ? end < units.count && units[end] == 124
                 : isDelimiter(begin - 1) && isDelimiter(end) else {
      return nil
    }
    let offset = begin + sym.count - ref.count
    return Array(units[offset..<(offset + ref.count)]) == ref ? offset : nil
  }
}
