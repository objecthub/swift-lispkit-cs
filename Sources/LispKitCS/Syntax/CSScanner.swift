//
//  CSScanner.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import LispKit

///
/// `CSScanner` implements the lexical syntax of LispKit CS (Part 1.2 of `Grammar.bnf`).
/// It turns the complete source text into an array of tokens. S-expressions following
/// `'(` and `@(` are read with LispKit's own parser and returned as single tokens [L7].
/// Number, string and character literals are converted by LispKit's reader, so that
/// their values match those of Scheme code exactly.
///
public final class CSScanner {

  /// The reserved keywords [L9]
  public static let keywords: Set<String> = [
    "import", "let", "in", "if", "then", "else", "while", "for", "do", "unless", "switch",
    "case", "default", "try", "catch", "finally", "throw", "record", "extends", "datatype",
    "match", "and", "or", "not", "mod", "rem", "true", "false"
  ]

  /// Operators and punctuation, longest first; maps source spellings to canonical ones
  private static let operators: [(String, String)] = [
    ("#table[", "#table["), ("#date[", "#date["), ("#u8[", "#u8["),
    ("...", "..."),
    ("#[", "#["), ("'(", "'("), ("@(", "@("),
    (":=", ":="), ("::", "::"), ("??", "??"), ("=>", "=>"), ("==", "=="), ("!=", "!="), ("<=", "<="),
    (">=", ">="), ("&&", "&&"), ("||", "||"), ("**", "**"),
    ("(", "("), (")", ")"), ("[", "["), ("]", "]"), ("{", "{"), ("}", "}"), (",", ","),
    (";", ";"), (":", ":"), (".", "."), ("'", "'"), ("=", "="), ("<", "<"), (">", ">"),
    ("!", "!"), ("&", "&"), ("+", "+"), ("-", "-"), ("*", "*"), ("/", "/"), ("%", "%"),
    ("^", "^"),
    ("≠", "!="), ("≤", "<="), ("≥", ">="), ("¬", "!"), ("∧", "&&"), ("∨", "||"),
    ("×", "*"), ("÷", "/"), ("−", "-")
  ]

  private let chars: [Unicode.Scalar]
  private let symbols: SymbolTable
  private let referencesEnabled: Bool
  private let diagnostics: CSDiagnostics

  /// Index of the next character
  private var index: Int = 0
  private var line: Int = 1
  private var column: Int = 1

  /// The tokens scanned so far
  public private(set) var tokens: [CSToken] = []

  /// The comments scanned so far, in order
  public private(set) var comments: [CSComment] = []

  public init(source: String,
              symbols: SymbolTable,
              referencesEnabled: Bool = false,
              diagnostics: CSDiagnostics) {
    self.chars = Array(source.unicodeScalars)
    self.symbols = symbols
    self.referencesEnabled = referencesEnabled
    self.diagnostics = diagnostics
  }

  /// Scans the whole input and returns the tokens; the last token is always `eof`.
  public func scan() -> [CSToken] {
    self.tokens = []
    self.comments = []
    var atStart = true
    while true {
      let (space, newline) = self.skipSpace()
      let start = self.position
      var token: CSToken
      if self.index >= self.chars.count {
        token = CSToken(kind: .eof, text: "", lexeme: "", pos: start, end: start)
        token.spaceBefore = true
        token.newlineBefore = newline || atStart
      } else {
        token = self.scanToken()
        token.spaceBefore = space || atStart
        token.newlineBefore = newline
      }
      if let last = self.tokens.indices.last {
        self.tokens[last].spaceAfter = token.spaceBefore
      }
      self.tokens.append(token)
      atStart = false
      if token.kind == .eof {
        break
      }
    }
    return self.tokens
  }

  // MARK: - Characters

  private var position: CSPosition {
    return CSPosition(line: self.line, column: self.column)
  }

  private func peek(_ offset: Int = 0) -> Unicode.Scalar? {
    let i = self.index + offset
    return i < self.chars.count ? self.chars[i] : nil
  }

  private func advance() {
    guard self.index < self.chars.count else {
      return
    }
    let ch = self.chars[self.index]
    self.index += 1
    if ch == "\n" || (ch == "\r" && self.peek() != "\n") {
      self.line += 1
      self.column = 1
    } else if ch != "\r" {
      self.column += 1
    }
  }

  private func advance(_ n: Int) {
    for _ in 0..<n {
      self.advance()
    }
  }

  private func text(from start: Int) -> String {
    var str = String.UnicodeScalarView()
    str.append(contentsOf: self.chars[start..<self.index])
    return String(str)
  }

  private func matches(_ str: String) -> Bool {
    var i = 0
    for ch in str.unicodeScalars {
      guard self.peek(i) == ch else {
        return false
      }
      i += 1
    }
    return true
  }

  // MARK: - Character classes

  static func isWhitespace(_ ch: Unicode.Scalar) -> Bool {
    return ch.properties.isWhitespace
  }

  private static func isDigit(_ ch: Unicode.Scalar?) -> Bool {
    guard let ch = ch else {
      return false
    }
    return ch >= "0" && ch <= "9"
  }

  private static func isUpper(_ ch: Unicode.Scalar?) -> Bool {
    guard let ch = ch else {
      return false
    }
    return ch >= "A" && ch <= "Z"
  }

  static func isAlphabetic(_ ch: Unicode.Scalar?) -> Bool {
    guard let ch = ch else {
      return false
    }
    if (ch >= "a" && ch <= "z") || (ch >= "A" && ch <= "Z") || ch == "_" {
      return true
    }
    guard ch.value >= 128 else {
      return false
    }
    switch ch.properties.generalCategory {
      case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter,
           .otherLetter, .letterNumber:
        return true
      default:
        return false
    }
  }

  private static let wordOperatorChars: Set<Unicode.Scalar> =
    ["-", "+", "*", "/", "<", ">", "=", "!", "?", "$", "%", "&", "^", "~", "@"]

  private static let wordGraphicChars: Set<Unicode.Scalar> = ["$", "%", "*", "<"]

  /// Returns true if `name` can be written as a word, i.e. without backquotes.
  static func isPlainWord(_ name: String) -> Bool {
    let chars = Array(name.unicodeScalars)
    var i = 0
    while i < chars.count && CSScanner.wordGraphicChars.contains(chars[i]) {
      i += 1
    }
    guard i < chars.count && CSScanner.isAlphabetic(chars[i]) else {
      return false
    }
    return chars[(i + 1)...].allSatisfy { CSScanner.isWordSubsequent($0) } &&
           !name.contains("//") && !name.contains("/*") &&
           !CSScanner.keywords.contains(name)
  }

  /// Returns true if `ch` can continue a word (`word-subsequent`).
  static func isWordSubsequent(_ ch: Unicode.Scalar?) -> Bool {
    guard let ch = ch else {
      return false
    }
    if CSScanner.isAlphabetic(ch) || CSScanner.isDigit(ch) ||
       CSScanner.wordOperatorChars.contains(ch) {
      return true
    }
    guard ch.value >= 128 else {
      return false
    }
    switch ch.properties.generalCategory {
      case .nonspacingMark, .spacingMark, .decimalNumber, .connectorPunctuation:
        return true
      default:
        return false
    }
  }

  /// Returns true if a word starts at the current position: `word-graphic* alphabetic`.
  private func atWordStart() -> Bool {
    var i = 0
    while let ch = self.peek(i), CSScanner.wordGraphicChars.contains(ch) {
      i += 1
    }
    return CSScanner.isAlphabetic(self.peek(i))
  }

  /// Returns true if the character at `offset` is a `cs-delimiter` (or a comment start).
  private func isDelimiter(at offset: Int = 0) -> Bool {
    guard let ch = self.peek(offset) else {
      return true
    }
    switch ch {
      case "(", ")", "[", "]", "{", "}", ",", ";", ":", "\"":
        return true
      case "/":
        let next = self.peek(offset + 1)
        return next == "/" || next == "*"
      default:
        return CSScanner.isWhitespace(ch)
    }
  }

  // MARK: - Whitespace and comments

  /// Skips intertoken space; returns whether there was any and whether it contained a line
  /// break.
  private func skipSpace() -> (Bool, Bool) {
    var space = false
    var newline = false
    while let ch = self.peek() {
      if CSScanner.isWhitespace(ch) {
        if ch == "\n" || ch == "\r" || ch == "\u{2028}" || ch == "\u{2029}" {
          newline = true
        }
        space = true
        self.advance()
      } else if ch == "/" && self.peek(1) == "/" {
        space = true
        let start = self.position
        while let c = self.peek(), c != "\n", c != "\r" {
          self.advance()
        }
        self.comments.append(CSComment(pos: start, end: self.position, isBlock: false))
      } else if ch == "/" && self.peek(1) == "*" {
        space = true
        let start = self.position
        self.advance(2)
        var depth = 1
        while depth > 0 {
          guard let c = self.peek() else {
            self.diagnostics.error("unterminated block comment", at: start,
                                   atEndOfInput: true)
            break
          }
          if c == "/" && self.peek(1) == "*" {
            depth += 1
            self.advance(2)
          } else if c == "*" && self.peek(1) == "/" {
            depth -= 1
            self.advance(2)
          } else {
            if c == "\n" || c == "\r" {
              newline = true
            }
            self.advance()
          }
        }
        self.comments.append(CSComment(pos: start, end: self.position, isBlock: true))
      } else {
        break
      }
    }
    return (space, newline)
  }

  // MARK: - Tokens

  private func makeToken(_ kind: CSTokenKind,
                         _ text: String,
                         from start: Int,
                         _ pos: CSPosition) -> CSToken {
    return CSToken(kind: kind, text: text, lexeme: self.text(from: start), pos: pos,
                   end: self.position)
  }

  private func errorToken(_ message: String, from start: Int, _ pos: CSPosition) -> CSToken {
    self.diagnostics.error(message, at: pos, to: self.position)
    return self.makeToken(.error, self.text(from: start), from: start, pos)
  }

  /// Skips the remaining characters of a malformed token up to the next delimiter.
  private func skipToDelimiter() {
    while self.index < self.chars.count && !self.isDelimiter() {
      self.advance()
    }
  }

  /// The previous token, if it ends immediately before the current position.
  private var adjacentPrevious: CSToken? {
    guard let last = self.tokens.last, last.end == self.position else {
      return nil
    }
    return last
  }

  private func scanToken() -> CSToken {
    let start = self.index
    let pos = self.position
    let ch = self.peek()!
    // Rows and row ranges: `*3`, `*$3` [F5]
    if self.referencesEnabled && ch == "*",
       let ref = self.scanRowReference(start: start, pos: pos) {
      return ref
    }
    // Words, keywords and cell references
    if self.atWordStart() {
      return self.scanWord(start: start, pos: pos)
    }
    // Verbatim identifiers
    if ch == "`" {
      return self.scanVerbatimIdent(start: start, pos: pos)
    }
    // Numbers
    if CSScanner.isDigit(ch) {
      return self.scanNumber(start: start, pos: pos)
    }
    if ch == "." && CSScanner.isDigit(self.peek(1)) && !self.dotIsMemberAccess() {
      return self.scanNumber(start: start, pos: pos)
    }
    // Strings
    if ch == "\"" {
      return self.scanString(start: start, pos: pos)
    }
    // Hash syntax
    if ch == "#" {
      if self.matches("#\\") {
        return self.scanChar(start: start, pos: pos)
      }
      if self.matches("#date[") {
        return self.scanDate(start: start, pos: pos)
      }
      if !self.matches("#table[") && !self.matches("#u8[") && !self.matches("#[") {
        return self.scanHashLiteral(start: start, pos: pos)
      }
    }
    // Quoted lists and s-expressions [L7]
    if self.matches("'(") || self.matches("@(") {
      return self.scanDatum(start: start, pos: pos)
    }
    // Operators and punctuation
    for (op, canonical) in CSScanner.operators where self.matches(op) {
      self.advance(op.unicodeScalars.count)
      return self.makeToken(.punct, canonical, from: start, pos)
    }
    self.advance()
    return self.errorToken("unexpected character `\(ch)`", from: start, pos)
  }

  /// A `.` directly following an identifier, a reference, `)`, `]` or `}` is always member
  /// access, never the start of a decimal.
  private func dotIsMemberAccess() -> Bool {
    guard let prev = self.adjacentPrevious else {
      return false
    }
    switch prev.kind {
      case .ident, .reference:
        return true
      case .punct:
        return prev.text == ")" || prev.text == "]" || prev.text == "}"
      default:
        return false
    }
  }

  // MARK: - Words and references

  private func scanWord(start: Int, pos: CSPosition) -> CSToken {
    while CSScanner.isWordSubsequent(self.peek()) {
      // A word never contains `//` or `/*`
      if self.peek() == "/" && (self.peek(1) == "/" || self.peek(1) == "*") {
        break
      }
      self.advance()
    }
    let word = self.text(from: start)
    if self.referencesEnabled && word == "self" {
      return self.makeToken(.keyword, word, from: start, pos)
    }
    if CSScanner.keywords.contains(word) {
      return self.makeToken(.keyword, word, from: start, pos)
    }
    if self.referencesEnabled && self.isDelimiter(),
       let coord = CSScanner.parseCellOrColumn(word) {
      return self.finishReference(coord, start: start, pos: pos)
    }
    return self.makeToken(.ident, word, from: start, pos)
  }

  private func scanVerbatimIdent(start: Int, pos: CSPosition) -> CSToken {
    self.advance()
    var name = String.UnicodeScalarView()
    while true {
      guard let ch = self.peek(), ch != "\n", ch != "\r" else {
        return self.errorToken("unterminated verbatim identifier", from: start, pos)
      }
      if ch == "`" {
        self.advance()
        break
      }
      if ch == "\\" {
        self.advance()
        if self.peek() == "`" || self.peek() == "\\" {
          name.append(self.peek()!)
          self.advance()
        } else if self.peek() == "x" || self.peek() == "X" {
          self.advance()
          var hex = ""
          while let c = self.peek(), c != ";", c != "`" {
            hex.unicodeScalars.append(c)
            self.advance()
          }
          guard self.peek() == ";", let code = UInt32(hex, radix: 16),
                let scalar = Unicode.Scalar(code) else {
            self.skipVerbatimRest()
            return self.errorToken("invalid escape in verbatim identifier", from: start, pos)
          }
          self.advance()
          name.append(scalar)
        } else {
          self.skipVerbatimRest()
          return self.errorToken("invalid escape in verbatim identifier", from: start, pos)
        }
      } else {
        name.append(ch)
        self.advance()
      }
    }
    if name.isEmpty {
      return self.errorToken("empty verbatim identifier", from: start, pos)
    }
    return self.makeToken(.ident, String(name), from: start, pos)
  }

  private func skipVerbatimRest() {
    while let ch = self.peek(), ch != "`", ch != "\n", ch != "\r" {
      self.advance()
    }
    if self.peek() == "`" {
      self.advance()
    }
  }

  /// Parses a cell reference (`$A$1`) or a column reference (`$B*`).
  private static func parseCellOrColumn(_ word: String) -> (CSReference.Kind,
                                                            CSReference.Coordinate)? {
    var chars = Array(word.unicodeScalars)[...]
    var colAbs = false
    var rowAbs = false
    if chars.first == "$" {
      colAbs = true
      chars = chars.dropFirst()
    }
    var col = 0
    var letters = 0
    while let ch = chars.first, CSScanner.isUpper(ch) {
      col = col * 26 + Int(ch.value - 64)
      letters += 1
      chars = chars.dropFirst()
    }
    guard letters >= 1 && letters <= 3 else {
      return nil
    }
    if chars.count == 1 && chars.first == "*" {
      return (.column, CSReference.Coordinate(column: col - 1, row: nil,
                                              columnAbsolute: colAbs, rowAbsolute: false))
    }
    if chars.first == "$" {
      rowAbs = true
      chars = chars.dropFirst()
    }
    guard let row = CSScanner.parseRow(chars) else {
      return nil
    }
    return (.cell, CSReference.Coordinate(column: col - 1, row: row,
                                          columnAbsolute: colAbs, rowAbsolute: rowAbs))
  }

  /// Parses a row number (`nonzero-digit digit*`) and returns it zero-based.
  private static func parseRow(_ chars: ArraySlice<Unicode.Scalar>) -> Int? {
    guard let first = chars.first, first >= "1" && first <= "9",
          chars.allSatisfy({ CSScanner.isDigit($0) }), chars.count <= 9 else {
      return nil
    }
    var str = String.UnicodeScalarView()
    str.append(contentsOf: chars)
    return Int(String(str)).map { $0 - 1 }
  }

  /// Scans `*3` or `*$3`; returns nil if the input is not a row reference.
  private func scanRowReference(start: Int, pos: CSPosition) -> CSToken? {
    guard let coord = self.rowReference(at: 0) else {
      return nil
    }
    self.advance(coord.1)
    return self.finishReference((.row, coord.0), start: start, pos: pos)
  }

  /// Checks for a row reference at `offset`; returns its coordinate and length.
  private func rowReference(at offset: Int) -> (CSReference.Coordinate, Int)? {
    guard self.peek(offset) == "*" else {
      return nil
    }
    var i = offset + 1
    var abs = false
    if self.peek(i) == "$" {
      abs = true
      i += 1
    }
    let digitsStart = i
    while CSScanner.isDigit(self.peek(i)) {
      i += 1
    }
    guard i > digitsStart, self.isDelimiter(at: i) else {
      return nil
    }
    guard let row = CSScanner.parseRow(self.chars[(self.index + digitsStart)..<(self.index + i)])
    else {
      return nil
    }
    return (CSReference.Coordinate(column: nil, row: row, columnAbsolute: false,
                                   rowAbsolute: abs), i - offset)
  }

  /// Completes a reference; if a `:` and a reference of the same kind follow without any
  /// space, the result is a range.
  private func finishReference(_ first: (CSReference.Kind, CSReference.Coordinate),
                               start: Int,
                               pos: CSPosition) -> CSToken {
    var reference = CSReference(kind: first.0, from: first.1, to: nil, text: "")
    if self.peek() == ":" {
      if first.0 == .row {
        if let (coord, len) = self.rowReference(at: 1) {
          self.advance(1 + len)
          reference.to = coord
        }
      } else {
        // Scan a candidate word after the colon
        var i = 1
        while CSScanner.isWordSubsequent(self.peek(i)) {
          i += 1
        }
        if i > 1 && self.isDelimiter(at: i) {
          var word = String.UnicodeScalarView()
          word.append(contentsOf: self.chars[(self.index + 1)..<(self.index + i)])
          if let (kind, coord) = CSScanner.parseCellOrColumn(String(word)), kind == first.0 {
            self.advance(i)
            reference.to = coord
          }
        }
      }
    }
    reference.text = self.text(from: start)
    var token = self.makeToken(.reference, reference.text, from: start, pos)
    token.reference = reference
    return token
  }

  // MARK: - Numbers

  /// Scans an unprefixed number per `cs-number` [L2, L3, L4].
  private func scanNumber(start: Int, pos: CSPosition) -> CSToken {
    var isDecimal = false
    var imaginary = false
    // Integer part
    while CSScanner.isDigit(self.peek()) {
      self.advance()
    }
    if self.peek() == "/" && CSScanner.isDigit(self.peek(1)) && self.index > start {
      // Rational
      self.advance()
      while CSScanner.isDigit(self.peek()) {
        self.advance()
      }
    } else {
      if self.peek() == "." && !(self.peek(1) == "." && self.peek(2) == ".") {
        isDecimal = true
        self.advance()
        while CSScanner.isDigit(self.peek()) {
          self.advance()
        }
      }
      if self.peek() == "e" || self.peek() == "E" {
        var i = 1
        if self.peek(1) == "+" || self.peek(1) == "-" {
          i = 2
        }
        if CSScanner.isDigit(self.peek(i)) {
          isDecimal = true
          self.advance(i)
          while CSScanner.isDigit(self.peek()) {
            self.advance()
          }
        }
      }
    }
    if self.peek() == "i" && self.isDelimiter(at: 1) {
      imaginary = true
      self.advance()
    }
    guard self.isDelimiter() || self.matches("...") else {
      self.skipToDelimiter()
      return self.errorToken("invalid number `\(self.text(from: start))`; a number must be " +
                             "followed by a delimiter", from: start, pos)
    }
    let lexeme = self.text(from: start)
    let scheme = imaginary ? "+" + lexeme : lexeme
    guard let value = self.numberValue(scheme) else {
      return self.errorToken("invalid number `\(lexeme)`", from: start, pos)
    }
    _ = isDecimal
    var token = self.makeToken(.number, lexeme, from: start, pos)
    token.value = value
    return token
  }

  /// Converts a number in R7RS syntax with LispKit's reader.
  func numberValue(_ str: String) -> Expr? {
    guard let expr = self.readDatum(str) else {
      return nil
    }
    switch expr {
      case .fixnum(_), .bignum(_), .rational(_, _), .flonum(_), .complex(_):
        return expr
      default:
        return nil
    }
  }

  /// Returns the negation of a number literal given in CS syntax.
  func negatedNumber(_ lexeme: String) -> Expr? {
    if lexeme.hasPrefix("#") {
      // Prefixed numbers: insert the sign after the prefixes
      var chars = Array(lexeme.unicodeScalars)[...]
      var prefix = String.UnicodeScalarView()
      while chars.first == "#" && chars.count >= 2 {
        prefix.append(contentsOf: chars.prefix(2))
        chars = chars.dropFirst(2)
      }
      var rest = String.UnicodeScalarView()
      if chars.first == "+" {
        rest.append("-")
        rest.append(contentsOf: chars.dropFirst())
      } else if chars.first == "-" {
        rest.append("+")
        rest.append(contentsOf: chars.dropFirst())
      } else {
        rest.append("-")
        rest.append(contentsOf: chars)
      }
      return self.numberValue(String(prefix) + String(rest))
    } else if lexeme.hasSuffix("i") {
      return self.numberValue("-" + lexeme)
    } else {
      return self.numberValue("-" + lexeme)
    }
  }

  /// Reads a single datum with LispKit's reader; returns nil if `str` is not exactly one
  /// datum.
  private func readDatum(_ str: String) -> Expr? {
    let parser = LispKit.Parser(symbols: self.symbols, input: TextInput(string: str))
    guard let expr = try? parser.parse().datum, parser.finished else {
      return nil
    }
    return expr
  }

  /// Returns the message of the lexical error that LispKit's reader reports for `str`.
  private func lexicalError(_ str: String) -> String {
    let parser = LispKit.Parser(symbols: self.symbols, input: TextInput(string: str))
    do {
      _ = try parser.parse()
    } catch let error as RuntimeError {
      if case .lexical(let lexicalError) = error.descriptor {
        return lexicalError.message
      }
    } catch {}
    return "malformed string literal"
  }

  // MARK: - Strings, characters and hash literals

  /// Scans a string literal. A string literal ends at the end of its line: LispKit's reader
  /// does not accept line breaks in strings, and stopping there keeps a missing closing
  /// quote from swallowing the following lines. As in R7RS, a `\` followed by intraline
  /// whitespace, a line ending and more intraline whitespace continues the string on the
  /// next line and contributes nothing to it. The scanner removes such continuations
  /// before LispKit's reader converts the literal, since that reader keeps the whitespace
  /// at the start of the next line and rejects whitespace before the line ending.
  private func scanString(start: Int, pos: CSPosition) -> CSToken {
    self.advance()
    var literal = String.UnicodeScalarView()
    literal.append("\"")
    while true {
      guard let ch = self.peek() else {
        self.diagnostics.error("unterminated string", at: pos, atEndOfInput: true)
        return self.makeToken(.error, self.text(from: start), from: start, pos)
      }
      if ch == "\n" || ch == "\r" {
        return self.errorToken("unterminated string: a string literal cannot contain a " +
                               "line break; write `\\n` for a line break, or end the " +
                               "line with `\\` to continue the string on the next line",
                               from: start, pos)
      }
      self.advance()
      if ch == "\\" {
        var k = 0
        while let c = self.peek(k), c == " " || c == "\t" {
          k += 1
        }
        if let c = self.peek(k), c == "\n" || c == "\r" {
          // Line continuation: skip the whitespace around the line ending
          self.advance(k + (c == "\r" && self.peek(k + 1) == "\n" ? 2 : 1))
          while let c = self.peek(), c == " " || c == "\t" {
            self.advance()
          }
        } else if let next = self.peek() {
          literal.append(ch)
          literal.append(next)
          self.advance()
        } else {
          literal.append(ch)
        }
      } else {
        literal.append(ch)
        if ch == "\"" {
          break
        }
      }
    }
    let content = String(literal)
    guard let value = self.readDatum(content), case .string(_) = value else {
      return self.errorToken("invalid string literal: " + self.lexicalError(content),
                             from: start, pos)
    }
    var token = self.makeToken(.string, self.text(from: start), from: start, pos)
    token.value = value
    return token
  }

  private func scanChar(start: Int, pos: CSPosition) -> CSToken {
    self.advance(2)
    guard self.peek() != nil else {
      return self.errorToken("incomplete character literal", from: start, pos)
    }
    self.advance()
    while let ch = self.peek(), CSScanner.isAlphabetic(ch) || CSScanner.isDigit(ch) ||
                                ch == "+" || ch == "-" {
      self.advance()
    }
    let lexeme = self.text(from: start)
    guard let value = self.readDatum(lexeme), case .char(_) = value else {
      self.skipToDelimiter()
      return self.errorToken("invalid character literal `\(lexeme)`", from: start, pos)
    }
    var token = self.makeToken(.char, lexeme, from: start, pos)
    token.value = value
    return token
  }

  /// Scans booleans (`#t`, `#false`, ...) and prefixed numbers (`#x1F`, `#e1.5`, ...).
  private func scanHashLiteral(start: Int, pos: CSPosition) -> CSToken {
    self.advance()
    while self.index < self.chars.count && !self.isDelimiter() {
      self.advance()
    }
    let lexeme = self.text(from: start)
    switch lexeme {
      case "#t", "#true":
        var token = self.makeToken(.boolean, lexeme, from: start, pos)
        token.value = .true
        return token
      case "#f", "#false":
        var token = self.makeToken(.boolean, lexeme, from: start, pos)
        token.value = .false
        return token
      case "#REF" where self.referencesEnabled:
        // An invalid reference, e.g. to deleted cells
        var token = self.makeToken(.reference, lexeme, from: start, pos)
        token.reference = .invalid
        return token
      default:
        let prefixes: Set<Unicode.Scalar> = ["x", "X", "b", "B", "o", "O", "d", "D",
                                              "e", "E", "i", "I"]
        if let p = lexeme.unicodeScalars.dropFirst().first, prefixes.contains(p),
           let value = self.numberValue(lexeme) {
          var token = self.makeToken(.number, lexeme, from: start, pos)
          token.value = value
          return token
        }
        return self.errorToken("invalid token `\(lexeme)`", from: start, pos)
    }
  }

  // MARK: - Date literals

  private func scanDigits(_ n: Int) -> Int? {
    var value = 0
    for _ in 0..<n {
      guard let ch = self.peek(), CSScanner.isDigit(ch) else {
        return nil
      }
      value = value * 10 + Int(ch.value - 48)
      self.advance()
    }
    return value
  }

  private func expect(_ ch: Unicode.Scalar) -> Bool {
    guard self.peek() == ch else {
      return false
    }
    self.advance()
    return true
  }

  /// Scans a date literal [F13]: `#date[2024-01-15T10:30:05.25 Europe/Zurich]`.
  private func scanDate(start: Int, pos: CSPosition) -> CSToken {
    self.advance(6)
    func fail(_ message: String) -> CSToken {
      while let ch = self.peek(), ch != "]", ch != "\n", ch != "\r" {
        self.advance()
      }
      _ = self.expect("]")
      return self.errorToken(message, from: start, pos)
    }
    guard let year = self.scanDigits(4), self.expect("-"),
          let month = self.scanDigits(2), self.expect("-"),
          let day = self.scanDigits(2) else {
      return fail("invalid date literal; expected the format `#date[YYYY-MM-DD]`")
    }
    var date = CSDate(year: year, month: month, day: day)
    guard month >= 1 && month <= 12 else {
      return fail("invalid month \(month) in date literal")
    }
    guard day >= 1 && day <= CSScanner.daysIn(month: month, year: year) else {
      return fail("invalid day \(day) in date literal")
    }
    if self.expect("T") {
      guard let hour = self.scanDigits(2), self.expect(":"),
            let minute = self.scanDigits(2) else {
        return fail("invalid time in date literal; expected the format `hh:mm`")
      }
      guard hour <= 23 else {
        return fail("invalid hour \(hour) in date literal")
      }
      guard minute <= 59 else {
        return fail("invalid minute \(minute) in date literal")
      }
      date.hour = hour
      date.minute = minute
      if self.expect(":") {
        guard let second = self.scanDigits(2) else {
          return fail("invalid seconds in date literal")
        }
        guard second <= 59 else {
          return fail("invalid second \(second) in date literal")
        }
        date.second = second
        if self.expect(".") {
          var digits = ""
          while let ch = self.peek(), CSScanner.isDigit(ch) {
            digits.unicodeScalars.append(ch)
            self.advance()
          }
          guard !digits.isEmpty else {
            return fail("invalid fraction of a second in date literal")
          }
          let padded = String((digits + "000000000").prefix(9))
          date.nanosecond = Int(padded)
        }
      }
    }
    if self.expect("Z") {
      date.zone = "UTC"
    } else if self.peek() == " " {
      while self.peek() == " " {
        self.advance()
      }
      var zone = ""
      while let ch = self.peek(), CSScanner.isAlphabetic(ch) || CSScanner.isDigit(ch) ||
                                  ch == "/" || ch == "-" || ch == "+" {
        zone.unicodeScalars.append(ch)
        self.advance()
      }
      guard !zone.isEmpty else {
        return fail("missing time zone in date literal")
      }
      // The same lookup as LispKit's `date-time` for a time zone given as a string
      guard TimeZone(identifier: zone) != nil || TimeZone(abbreviation: zone) != nil else {
        return fail("unknown time zone `\(zone)` in date literal")
      }
      date.zone = zone
    }
    guard self.expect("]") else {
      return fail("invalid date literal; expected `]`")
    }
    var token = self.makeToken(.date, self.text(from: start), from: start, pos)
    token.date = date
    return token
  }

  static func daysIn(month: Int, year: Int) -> Int {
    switch month {
      case 2:
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        return leap ? 29 : 28
      case 4, 6, 9, 11:
        return 30
      default:
        return 31
    }
  }

  // MARK: - S-expressions [L7]

  /// Scans `'( ... )` or `@( ... )` with the lexical rules of R7RS (Part 1.1) and reads the
  /// list with LispKit's reader.
  private func scanDatum(start: Int, pos: CSPosition) -> CSToken {
    let quoted = self.peek() == "'"
    self.advance()
    let listStart = self.index
    let listPos = self.position
    var depth = 0
    scan: while true {
      guard let ch = self.peek() else {
        self.diagnostics.error("unterminated s-expression; `)` missing", at: pos,
                               atEndOfInput: true)
        return self.makeToken(.error, self.text(from: start), from: start, pos)
      }
      switch ch {
        case "(":
          depth += 1
          self.advance()
        case ")":
          depth -= 1
          self.advance()
          if depth == 0 {
            break scan
          }
        case "\"", "|":
          self.advance()
          while let c = self.peek(), c != ch {
            if c == "\\" {
              self.advance()
            }
            self.advance()
          }
          self.advance()
        case ";":
          while let c = self.peek(), c != "\n", c != "\r" {
            self.advance()
          }
        case "#":
          if self.peek(1) == "|" {
            self.advance(2)
            var level = 1
            while level > 0, self.peek() != nil {
              if self.matches("#|") {
                level += 1
                self.advance(2)
              } else if self.matches("|#") {
                level -= 1
                self.advance(2)
              } else {
                self.advance()
              }
            }
          } else if self.peek(1) == "\\" {
            self.advance(3)
            while let c = self.peek(), CSScanner.isAlphabetic(c) || CSScanner.isDigit(c) {
              self.advance()
            }
          } else {
            self.advance()
          }
        default:
          self.advance()
      }
    }
    let text = self.text(from: listStart)
    let parser = LispKit.Parser(symbols: self.symbols, input: TextInput(string: text))
    do {
      let datum = try parser.parse().datum
      guard parser.finished else {
        return self.errorToken("invalid s-expression", from: start, pos)
      }
      var token = self.makeToken(quoted ? .quotedList : .sexpr, self.text(from: start),
                                 from: start, pos)
      token.value = datum
      return token
    } catch let error as RuntimeError {
      // Map the position of the error into the CS source
      let p = error.pos
      var errPos = listPos
      if !p.lineIsUnknown && p.line > 0 {
        errPos = p.line == 1 ? CSPosition(line: listPos.line,
                                          column: listPos.column + Int(p.column) - 1)
                             : CSPosition(line: listPos.line + Int(p.line) - 1,
                                          column: Int(p.column))
      }
      self.diagnostics.error("invalid s-expression: \(error.message)", at: errPos)
      return self.makeToken(.error, self.text(from: start), from: start, pos)
    } catch {
      return self.errorToken("invalid s-expression", from: start, pos)
    }
  }
}
