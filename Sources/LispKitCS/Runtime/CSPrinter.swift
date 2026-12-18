//
//  CSPrinter.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import TabularData
import LispKit
import NumberKit

///
/// `CSPrinter` writes values in CS syntax [F9]. The written form of a value is a CS
/// expression that evaluates to an equal value (`cs-equal?`), wherever such an expression
/// exists. The display form differs from the written form only at the top level: strings,
/// characters and symbols are shown without quotes, void as the empty string, and
/// date-times in their readable form [F13].
///
/// Whether a symbol needs backquotes is decided by the CS scanner itself, so the printer
/// and the parser agree on what a plain identifier is.
///
public final class CSPrinter {

  /// The symbol table used by the scanner that checks identifiers
  public let symbols: SymbolTable

  /// Cache: names which are plain identifiers (true) or need backquotes (false)
  private var plainIdentifiers: [String: Bool] = [:]

  /// Returns the current sheet; cell identifiers and ranges of other sheets are written
  /// with the name of their sheet, e.g. `Data.A1` [F5]
  public var currentSheet: (() -> CSSheet?)? = nil

  public init(symbols: SymbolTable) {
    self.symbols = symbols
  }

  // MARK: - Entry points

  /// Returns the written form of `expr`.
  public func write(_ expr: Expr) -> String {
    var out = ""
    var path = Set<ObjectIdentifier>()
    self.write(expr, into: &out, path: &path)
    return out
  }

  /// Returns the written form of `expr` for a REPL [F9]: a table at the top level is written
  /// with one row per line, and only its first `maxTableRows` rows are written.
  public func replForm(_ expr: Expr, maxTableRows: Int = 20) -> String {
    if case .object(let obj) = expr, let table = obj as? NativeDataFrame {
      var out = ""
      self.writeTable(table.frame, into: &out, maxRows: maxTableRows, multiline: true)
      return out
    }
    return self.write(expr)
  }

  /// Returns the display form of `expr`.
  public func display(_ expr: Expr) -> String {
    switch expr {
      case .string(let str):
        return str as String
      case .char(let ch):
        return String(utf16CodeUnits: [ch], count: 1)
      case .symbol(let sym):
        return sym.identifier
      case .void:
        return ""
      case .object(let obj):
        if let dateTime = obj as? NativeDateTime {
          return self.dateTime(dateTime.value, literal: false)
        }
        return self.write(expr)
      default:
        return self.write(expr)
    }
  }

  // MARK: - Writing values

  private func write(_ expr: Expr, into out: inout String, path: inout Set<ObjectIdentifier>) {
    switch expr {
      case .true:
        out += "true"
      case .false:
        out += "false"
      case .void:
        out += "{}"
      case .null:
        out += "[]"
      case .fixnum(_), .bignum(_), .rational(_, _), .flonum(_), .complex(_):
        out += self.number(expr)
      case .char(_), .string(_):
        out += expr.description
      case .symbol(let sym):
        out += "'" + self.identifier(sym.identifier)
      case .pair(_, _):
        self.writeList(expr, into: &out, path: &path)
      case .bytes(let bytes):
        out += "#u8[" + bytes.value.map { String($0) }.joined(separator: ", ") + "]"
      case .vector(let coll):
        switch coll.kind {
          case .vector, .immutableVector, .growableVector:
            self.enter(coll, into: &out, path: &path) { out, path in
              out += "#["
              self.writeElements(coll.exprs, into: &out, path: &path)
              out += "]"
            }
          default:
            out += expr.description
        }
      case .record(let coll):
        guard case .record(let type) = coll.kind,
              case .symbol(let typeName) = type.exprs.first else {
          out += expr.description
          return
        }
        if let reference = self.reference(typeName.identifier, coll.exprs) {
          out += reference
          return
        }
        self.enter(coll, into: &out, path: &path) { out, path in
          out += self.identifier(CSPrinter.constructorName(typeName.identifier)) + "("
          self.writeElements(coll.exprs, into: &out, path: &path)
          out += ")"
        }
      case .table(let table):
        self.enter(table, into: &out, path: &path) { out, path in
          self.writeMap(table, into: &out, path: &path)
        }
      case .tagged(_, let payload):
        // Datatype values have the payload `(constructor arg ...)` [F9]
        guard case .pair(.symbol(let constr), let args) = payload, CSPrinter.isList(args) else {
          out += expr.description
          return
        }
        out += self.identifier(constr.identifier) + "("
        var first = true
        var current = args
        while case .pair(let arg, let next) = current {
          if !first {
            out += ", "
          }
          first = false
          self.write(arg, into: &out, path: &path)
          current = next
        }
        out += ")"
      case .values(let list):
        out += "("
        var first = true
        var current = list
        while case .pair(let value, let next) = current {
          if !first {
            out += ", "
          }
          first = false
          self.write(value, into: &out, path: &path)
          current = next
        }
        out += ")"
      case .object(let obj):
        if let dateTime = obj as? NativeDateTime {
          out += self.dateTime(dateTime.value, literal: true)
        } else if let table = obj as? NativeDataFrame {
          self.writeTable(table.frame, into: &out)
        } else if let sheet = obj as? CSSheet {
          out += self.identifier(sheet.name)
        } else {
          out += expr.description
        }
      default:
        out += expr.description
    }
  }

  /// Returns the written form of a cell identifier (`A1`, `Data.A1`) or a range (`A1:C3`,
  /// `Data.B*`) with the given fields, or nil if `typeName` and `fields` are not those of
  /// the prelude's `cell-id` and `cell-range` records [F5].
  private func reference(_ typeName: String, _ fields: Exprs) -> String? {
    func coordinate(_ expr: Expr) -> Int?? {
      switch expr {
        case .fixnum(let num) where num >= 0:
          return .some(Int(num))
        case .false:
          return .some(nil)
        default:
          return nil
      }
    }
    guard let first = fields.first, case .object(let obj) = first,
          let sheet = obj as? CSSheet else {
      return nil
    }
    let coordinates = fields.dropFirst().map(coordinate)
    guard coordinates.allSatisfy({ $0 != nil }) else {
      return nil
    }
    let coords = coordinates.map { $0! }
    let name: String
    if typeName == "<cell-id>" && coords.count == 2,
       let column = coords[0], let row = coords[1] {
      name = CSReferenceName.cell(column: column, row: row)
    } else if typeName == "<cell-range>" && coords.count == 4 {
      name = CSReferenceName.range(column1: coords[0], row1: coords[1],
                                   column2: coords[2], row2: coords[3])
    } else {
      return nil
    }
    if let current = self.currentSheet?(), current === sheet {
      return name
    }
    return self.identifier(sheet.name) + "." + name
  }

  /// Writes the contents of container `obj`, or `#<cycle>` if the container is already
  /// being written on the current path.
  private func enter(_ obj: AnyObject,
                     into out: inout String,
                     path: inout Set<ObjectIdentifier>,
                     _ body: (inout String, inout Set<ObjectIdentifier>) -> Void) {
    let id = ObjectIdentifier(obj)
    guard !path.contains(id) else {
      out += "#<cycle>"
      return
    }
    path.insert(id)
    body(&out, &path)
    path.remove(id)
  }

  private func writeElements(_ exprs: Exprs,
                             into out: inout String,
                             path: inout Set<ObjectIdentifier>) {
    for (i, elem) in exprs.enumerated() {
      if i > 0 {
        out += ", "
      }
      self.write(elem, into: &out, path: &path)
    }
  }

  /// Writes proper lists as `[a, b]` and improper lists as `a :: b :: c`.
  private func writeList(_ expr: Expr, into out: inout String, path: inout Set<ObjectIdentifier>) {
    if CSPrinter.isList(expr) {
      out += "["
      var first = true
      var current = expr
      while case .pair(let elem, let next) = current {
        if !first {
          out += ", "
        }
        first = false
        self.write(elem, into: &out, path: &path)
        current = next
      }
      out += "]"
      return
    }
    var current = expr
    while case .pair(let car, let cdr) = current {
      if case .pair(_, _) = car, !CSPrinter.isList(car) {
        // `::` is right-associative, so an improper list as car needs parentheses
        out += "("
        self.write(car, into: &out, path: &path)
        out += ")"
      } else {
        self.write(car, into: &out, path: &path)
      }
      out += " :: "
      current = cdr
    }
    self.write(current, into: &out, path: &path)
  }

  // MARK: - Maps

  /// Writes a hashtable as a map literal with sorted keys [F9].
  private func writeMap(_ table: HashTable, into out: inout String, path: inout Set<ObjectIdentifier>) {
    let entries = table.entries
    guard !entries.isEmpty else {
      out += "[:]"
      return
    }
    let keyed = entries.map { (key: $0.0, value: $0.1, sortKey: self.sortKey($0.0)) }
    let sorted = keyed.sorted { CSPrinter.precedes($0.sortKey, $1.sortKey) }
    out += "["
    for (i, entry) in sorted.enumerated() {
      if i > 0 {
        out += ", "
      }
      self.writeKey(entry.key, into: &out, path: &path)
      out += ": "
      self.write(entry.value, into: &out, path: &path)
    }
    out += "]"
  }

  /// Writes a map key: identifiers and literals as they are, everything else in
  /// parentheses [D10].
  private func writeKey(_ key: Expr, into out: inout String, path: inout Set<ObjectIdentifier>) {
    switch key {
      case .symbol(let sym):
        out += self.identifier(sym.identifier)
      case .true, .false, .char(_), .string(_), .fixnum(_), .bignum(_), .rational(_, _):
        self.write(key, into: &out, path: &path)
      case .flonum(let num) where num.isFinite:
        self.write(key, into: &out, path: &path)
      default:
        out += "("
        self.write(key, into: &out, path: &path)
        out += ")"
    }
  }

  /// Keys are sorted by kind (booleans, real numbers, characters, strings, symbols, other
  /// values) and then within each kind [F9].
  private enum SortKey {
    case boolean(Bool)
    case real(Double)
    case char([UInt32])
    case string([UInt32])
    case symbol([UInt32])
    case other(String)

    var rank: Int {
      switch self {
        case .boolean(_): return 0
        case .real(_): return 1
        case .char(_): return 2
        case .string(_): return 3
        case .symbol(_): return 4
        case .other(_): return 5
      }
    }
  }

  private func sortKey(_ key: Expr) -> SortKey {
    switch key {
      case .true:
        return .boolean(true)
      case .false:
        return .boolean(false)
      case .fixnum(_), .bignum(_), .rational(_, _), .flonum(_):
        return .real((try? key.asDouble(coerce: true)) ?? Double.nan)
      case .char(let ch):
        return .char(String(utf16CodeUnits: [ch], count: 1).unicodeScalars.map { $0.value })
      case .string(let str):
        return .string((str as String).unicodeScalars.map { $0.value })
      case .symbol(let sym):
        return .symbol(sym.identifier.unicodeScalars.map { $0.value })
      default:
        return .other(self.write(key))
    }
  }

  private static func precedes(_ lhs: SortKey, _ rhs: SortKey) -> Bool {
    switch (lhs, rhs) {
      case (.boolean(let x), .boolean(let y)):
        return !x && y
      case (.real(let x), .real(let y)):
        // NaN sorts last
        return x.isNaN ? false : (y.isNaN ? true : x < y)
      case (.char(let x), .char(let y)), (.string(let x), .string(let y)),
           (.symbol(let x), .symbol(let y)):
        return x.lexicographicallyPrecedes(y)
      case (.other(let x), .other(let y)):
        return x.unicodeScalars.map { $0.value }
                .lexicographicallyPrecedes(y.unicodeScalars.map { $0.value })
      default:
        return lhs.rank < rhs.rank
    }
  }

  // MARK: - Numbers

  private func number(_ expr: Expr) -> String {
    switch expr {
      case .flonum(let num):
        return CSPrinter.flonum(num)
      case .complex(let num):
        let re = num.value.re
        let im = num.value.im
        guard re.isFinite && im.isFinite else {
          // Not expressible as a CS literal; use an s-expression
          return "@(make-rectangular \(Expr.flonum(re)) \(Expr.flonum(im)))"
        }
        // Complex numbers are always inexact, so parts are written without a trailing `.0`
        let imag = CSPrinter.complexPart(abs(im)) + "i"
        if re == 0 && re.sign == .plus {
          return im.sign == .minus ? "-" + imag : imag
        }
        return CSPrinter.complexPart(re) + (im.sign == .minus ? " - " : " + ") + imag
      default:
        return expr.description
    }
  }

  private static func complexPart(_ num: Double) -> String {
    let str = CSPrinter.flonum(num)
    return str.hasSuffix(".0") ? String(str.dropLast(2)) : str
  }

  private static func flonum(_ num: Double) -> String {
    if num.isNaN {
      return "nan"
    } else if num.isInfinite {
      return num > 0 ? "inf" : "-inf"
    }
    return Expr.flonum(num).description
  }

  // MARK: - Tables

  /// Writes `frame` as a table literal [F11]. Column types are written only where the
  /// literal would infer a different type; missing values are written as `{}`. If
  /// `maxRows` is given, later rows are omitted and replaced by a comment. With `multiline`,
  /// every row starts a new line.
  private func writeTable(_ frame: DataFrame,
                          into out: inout String,
                          maxRows: Int? = nil,
                          multiline: Bool = false) {
    out += "#table["
    var first = true
    for column in frame.columns {
      if !first {
        out += ", "
      }
      first = false
      out += self.isPlainIdentifier(column.name) ? column.name
                                                 : Expr.makeString(column.name).description
      if let type = self.declaredType(of: column) {
        out += ": " + type
      }
    }
    let count = frame.rows.count
    let shown = min(count, maxRows ?? count)
    let separator = multiline ? ";\n       " : "; "
    var path = Set<ObjectIdentifier>()
    for i in 0..<shown {
      out += separator
      var first = true
      for column in frame.columns {
        if !first {
          out += ", "
        }
        first = false
        self.write(self.tableValue(column[i]), into: &out, path: &path)
      }
    }
    if shown < count {
      out += multiline ? "\n       " : " "
      out += "/* \(count - shown) more row\(count - shown == 1 ? "" : "s") */"
    }
    out += "]"
  }

  /// Returns the type of `column` if a table literal has to declare it, i.e. if inferring
  /// the type from the written values yields a different type. Values of object columns
  /// are written as lists of pairs, which are inferred as arrays; columns without values
  /// are inferred as boolean columns.
  private func declaredType(of column: AnyColumn) -> String? {
    let type = column.wrappedElementType
    if type == [String : Any?].self {
      return "object"
    } else if type == Bool.self || column.missingCount < column.count {
      return nil
    } else if type == Int.self {
      return "integer"
    } else if type == Double.self {
      return "double"
    } else if type == String.self {
      return "string"
    } else if type == Date.self {
      return "date"
    } else if type == Data.self {
      return "data"
    } else if type == [Any?].self {
      return "array"
    }
    return nil
  }

  /// Converts a value of a data frame into the value CS reads from the table; missing
  /// values are void.
  private func tableValue(_ value: Any?) -> Expr {
    guard let value else {
      return .void
    }
    switch value {
      case let x as Int:
        return .makeNumber(x)
      case let x as Double:
        return .makeNumber(x)
      case let x as Bool:
        return .makeBoolean(x)
      case let x as String:
        return .makeString(x)
      case let x as Date:
        return .object(NativeDateTime(Calendar(identifier: .gregorian)
                                        .dateComponents(in: TimeZone.current, from: x)))
      case let x as Data:
        return .bytes(MutableBox([UInt8](x)))
      case let x as [Any?]:
        return .makeList(Exprs(x.map(self.tableValue)))
      case let x as [String : Any?]:
        return .makeList(Exprs(x.sorted(by: { $0.key < $1.key }).map {
          .pair(.symbol(self.symbols.intern($0.key)), self.tableValue($0.value))
        }))
      case let x as Int64:
        return .makeNumber(x)
      case let x as Int32:
        return .makeNumber(Int(x))
      default:
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .optional {
          if let child = mirror.children.first {
            return self.tableValue(child.value)
          }
          return .void
        }
        return .makeString(String(describing: value))
    }
  }

  // MARK: - Identifiers

  /// Returns `name` as a CS identifier: unchanged if it is a plain identifier, otherwise
  /// in backquotes.
  public func identifier(_ name: String) -> String {
    if self.isPlainIdentifier(name) {
      return name
    }
    guard !name.isEmpty else {
      // There is no CS identifier for the empty symbol
      return "@(string->symbol \"\")"
    }
    var res = "`"
    for scalar in name.unicodeScalars {
      switch scalar {
        case "`":
          res += "\\`"
        case "\\":
          res += "\\\\"
        case "\n", "\r", "\u{85}", "\u{2028}", "\u{2029}":
          res += "\\x" + String(scalar.value, radix: 16) + ";"
        default:
          res.unicodeScalars.append(scalar)
      }
    }
    return res + "`"
  }

  /// Returns true if `name` is scanned as a single plain identifier, with and without
  /// spreadsheet references: names shaped like references (`A1`, `Self`) are written with
  /// backquotes, since the written form must read back in code with references, too.
  public func isPlainIdentifier(_ name: String) -> Bool {
    if let res = self.plainIdentifiers[name] {
      return res
    }
    var res = false
    if !name.isEmpty && !name.hasPrefix("`") {
      let diagnostics = CSDiagnostics()
      let tokens = CSScanner(source: name,
                             symbols: self.symbols,
                             referencesEnabled: true,
                             diagnostics: diagnostics).scan()
      res = !diagnostics.hasErrors && tokens.count == 2 && tokens[0].kind == .ident &&
            tokens[0].text == name && tokens[0].lexeme == name
    }
    self.plainIdentifiers[name] = res
    return res
  }

  /// Returns true if `expr` is a proper list.
  static func isList(_ expr: Expr) -> Bool {
    var current = expr
    while case .pair(_, let next) = current {
      current = next
    }
    return current.isNull
  }

  /// The constructor of a record type `<Point>` is `Point`.
  static func constructorName(_ typeName: String) -> String {
    if typeName.count > 2 && typeName.hasPrefix("<") && typeName.hasSuffix(">") {
      return String(typeName.dropFirst().dropLast())
    }
    return typeName
  }

  // MARK: - Date-times [F13]

  /// Writes a date-time as a literal `#date[2024-01-15T10:30 Europe/Zurich]`, or in the
  /// readable form `2024-01-15 10:30` without zone.
  private func dateTime(_ components: DateComponents, literal: Bool) -> String {
    let year = components.year ?? 0
    let month = components.month ?? 1
    let day = components.day ?? 1
    let hour = components.hour ?? 0
    let minute = components.minute ?? 0
    let second = components.second ?? 0
    let nano = components.nanosecond ?? 0
    var res = String(format: "%04d-%02d-%02d", year, month, day)
    let hasTime = hour != 0 || minute != 0 || second != 0 || nano != 0
    if hasTime {
      res += String(format: literal ? "T%02d:%02d" : " %02d:%02d", hour, minute)
      if second != 0 || nano != 0 {
        res += String(format: ":%02d", second)
        if nano != 0 {
          var fraction = String(format: "%09d", nano)
          while fraction.hasSuffix("0") {
            fraction.removeLast()
          }
          res += "." + fraction
        }
      }
    }
    guard literal else {
      return res
    }
    if let zone = components.timeZone {
      let id = zone.identifier
      if hasTime && (id == "UTC" || id == "GMT") {
        res += "Z"
      } else {
        res += " " + id
      }
    }
    return "#date[" + res + "]"
  }
}
