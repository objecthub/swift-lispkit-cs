//
//  CSToken.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import LispKit

///
/// The kinds of tokens produced by `CSScanner` (Part 1.2 of `Grammar.bnf`).
///
public enum CSTokenKind: Equatable, Hashable, CustomStringConvertible {
  /// End of input
  case eof
  /// A lexical error; the scanner reports a diagnostic and continues
  case error
  /// An identifier (a word or a verbatim identifier); `text` is its name
  case ident
  /// A reserved keyword; `text` is the keyword
  case keyword
  /// A number literal; `value` holds the number
  case number
  /// A string literal; `value` holds the string
  case string
  /// A character literal; `value` holds the character
  case char
  /// An R7RS boolean literal (`#t`, `#f`, `#true`, `#false`)
  case boolean
  /// A date literal `#date[...]`; `date` holds its components
  case date
  /// A spreadsheet reference or range; `reference` holds its coordinates
  case reference
  /// An operator or punctuation; `text` holds its canonical ASCII spelling
  case punct
  /// A quoted list `'( ... )`; `value` holds the datum
  case quotedList
  /// An s-expression `@( ... )`; `value` holds the datum
  case sexpr

  public var description: String {
    switch self {
      case .eof: return "end of input"
      case .error: return "invalid token"
      case .ident: return "identifier"
      case .keyword: return "keyword"
      case .number: return "number"
      case .string: return "string"
      case .char: return "character"
      case .boolean: return "boolean"
      case .date: return "date literal"
      case .reference: return "reference"
      case .punct: return "punctuation"
      case .quotedList: return "quoted list"
      case .sexpr: return "s-expression"
    }
  }
}

///
/// A position in CS source code. Lines and columns start at 1.
///
public struct CSPosition: Equatable, Hashable, Comparable, CustomStringConvertible {
  public let line: Int
  public let column: Int

  public init(line: Int, column: Int) {
    self.line = line
    self.column = column
  }

  public static func < (lhs: CSPosition, rhs: CSPosition) -> Bool {
    return lhs.line < rhs.line || (lhs.line == rhs.line && lhs.column < rhs.column)
  }

  public var description: String {
    return "\(self.line):\(self.column)"
  }

  /// Converts this position into a LispKit source position.
  public func sourcePosition(_ sourceId: UInt16) -> SourcePosition {
    return SourcePosition(sourceId, UInt(max(0, self.line)), UInt(max(0, self.column)))
  }
}

///
/// The components of a date literal [F13].
///
public struct CSDate: Equatable, Hashable {
  public var year: Int
  public var month: Int
  public var day: Int
  public var hour: Int? = nil
  public var minute: Int? = nil
  public var second: Int? = nil
  public var nanosecond: Int? = nil
  /// `nil` means the device's time zone at evaluation time; `"UTC"` is used for `Z`
  public var zone: String? = nil
}

///
/// A spreadsheet reference [F5]. Columns and rows are zero-based; `nil` stands for the
/// missing coordinate of a whole column or row. An *invalid reference*, written `#REF`,
/// replaces a reference to cells that were deleted or that a copied formula would place
/// off the sheet; it has no coordinates, and reading it is an error.
///
public struct CSReference: Equatable, Hashable, CustomStringConvertible {
  public enum Kind: Equatable, Hashable {
    case cell
    case column
    case row
    case invalid
  }

  /// The invalid reference `#REF`
  public static let invalid = CSReference(kind: .invalid,
                                          from: Coordinate(column: nil,
                                                           row: nil,
                                                           columnAbsolute: false,
                                                           rowAbsolute: false),
                                          to: nil,
                                          text: "#REF")

  public struct Coordinate: Equatable, Hashable {
    public var column: Int?
    public var row: Int?
    public var columnAbsolute: Bool
    public var rowAbsolute: Bool
  }

  public var kind: Kind
  public var from: Coordinate
  /// The end of a range; `nil` for a single cell, column or row
  public var to: Coordinate?
  /// The source text of the reference
  public var text: String

  public var isCell: Bool {
    return self.kind == .cell && self.to == nil
  }

  /// Is this the invalid reference `#REF`?
  public var isInvalid: Bool {
    return self.kind == .invalid
  }

  public var description: String {
    return self.text
  }
}

///
/// A comment of LispKit CS source code: a line comment `// ...` without the line break that
/// ends it, or a block comment `/* ... */`, which may be unterminated.
///
public struct CSComment: Equatable, Hashable {
  /// Start and end position (the end is exclusive)
  public var pos: CSPosition
  public var end: CSPosition
  public var isBlock: Bool
}

///
/// A token of LispKit CS source code.
///
public struct CSToken: CustomStringConvertible {
  public var kind: CSTokenKind
  /// The identifier name, the keyword, or the canonical spelling of an operator; for other
  /// tokens the source text
  public var text: String
  /// The source text of the token
  public var lexeme: String
  /// The value of literal tokens
  public var value: Expr? = nil
  public var date: CSDate? = nil
  public var reference: CSReference? = nil
  /// Start and end position (the end is exclusive)
  public var pos: CSPosition
  public var end: CSPosition
  /// Is this token preceded by intertoken space (or the start of the input)? [W1, W2]
  public var spaceBefore: Bool = false
  /// Is this token followed by intertoken space (or the end of the input)? [W1, W2]
  public var spaceAfter: Bool = false
  /// Does the intertoken space before this token contain a line break? [L11]
  public var newlineBefore: Bool = false

  /// Returns true if this token is the punctuation or operator `str`.
  public func isPunct(_ str: String) -> Bool {
    return self.kind == .punct && self.text == str
  }

  /// Returns true if this token is the reserved keyword `str`.
  public func isKeyword(_ str: String) -> Bool {
    return self.kind == .keyword && self.text == str
  }

  /// Returns true if this token is the identifier `str` (used for contextual keywords).
  public func isIdent(_ str: String) -> Bool {
    return self.kind == .ident && self.text == str
  }

  public var description: String {
    switch self.kind {
      case .eof:
        return "end of input"
      case .ident:
        return "identifier `\(self.text)`"
      case .keyword:
        return "keyword `\(self.text)`"
      case .punct:
        return "`\(self.lexeme)`"
      default:
        return "\(self.kind) `\(self.lexeme)`"
    }
  }
}
