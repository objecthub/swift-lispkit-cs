//
//  CSSourceAnalysis.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation
import LispKit

///
/// The analysis of a CS program or formula for an editor: syntax highlighting, errors and
/// warnings with ranges, bracket matching, indentation and whether the input is complete.
///
/// An analysis is computed for a complete text and does not change; an editor creates a new
/// one after the text was edited, typically after a short pause in typing. Analyzing a
/// program of a thousand lines takes about ten milliseconds. All ranges are available both as
/// lines and columns and as UTF-16 offsets (see `CSRange`).
///
/// The syntax of the text is given by `options.syntax`. Text in LispKit syntax, e.g. a
/// formula entered with `#=` (without the `#=`), is highlighted as Scheme code.
///
public final class CSSourceAnalysis {

  /// What the text is: a program, a sequence of statements, or a formula, a single
  /// expression
  public enum Kind: Equatable {
    case program
    case formula
  }

  /// The syntax classes of highlighted text. Editors map them to colors and fonts.
  public enum SyntaxClass: String, Equatable, Hashable, CaseIterable {
    /// Reserved keywords such as `if`, `for`, `match` and `and`, and the special forms of
    /// Scheme code
    case keyword
    /// Identifiers acting as keywords in specific positions, such as `from` in a for loop
    case contextualKeyword
    case identifier
    case number
    case string
    case character
    /// `true`, `false`, `#t` and `#f`
    case boolean
    /// Date literals
    case date
    /// Spreadsheet references such as `A1` or `B2:C9`
    case reference
    /// Operators such as `+`, `==` and `:=`
    case `operator`
    /// Brackets, separators and other punctuation
    case punctuation
    case comment
    /// Quoted symbols and data, e.g. `'red` and `'[a, b]`
    case symbol
    /// Malformed tokens
    case invalid
  }

  /// A highlighted range of the text
  public struct Highlight: Equatable, Hashable, CustomStringConvertible {
    public let range: CSRange
    public let syntaxClass: SyntaxClass

    public var description: String {
      return "\(self.range): \(self.syntaxClass.rawValue)"
    }
  }

  /// An error or warning with the range of the text it applies to
  public struct Diagnostic: Equatable, CustomStringConvertible {
    public let severity: CSDiagnostic.Severity
    public let message: String
    /// The range to mark; it is empty only at the end of the text
    public let range: CSRange
    /// True if the error is caused by the end of the text, i.e. the text is incomplete
    public let atEndOfInput: Bool

    public var isError: Bool {
      return self.severity == .error
    }

    public var description: String {
      return "\(self.range): \(self.isError ? "error" : "warning"): \(self.message)"
    }
  }

  /// A pair of matching brackets; `close` is `nil` for a bracket that is not closed
  public struct BracketPair: Equatable {
    public let open: CSRange
    public let close: CSRange?
  }

  /// A bracket of the text, in scalar indices
  private struct Bracket {
    let start: Int
    let end: Int
    let isOpen: Bool
    /// The closing character that matches this bracket: `)`, `]` or `}`
    let closer: Unicode.Scalar
    var partner: Int? = nil
  }

  /// The kind of the analyzed text
  public let kind: Kind

  /// The options of the text: its syntax and whether references are enabled
  public let options: CSOptions

  /// The source text and the conversion of its positions
  public let source: CSSourceMap

  /// The tokens of CS text, without the final `eof` token; empty for LispKit syntax
  public private(set) var tokens: [CSToken] = []

  /// The comments of CS text
  public private(set) var comments: [CSComment] = []

  /// The statements of a CS program
  public private(set) var statements: [CSStatement] = []

  /// The expression of a CS formula, if it could be parsed
  public private(set) var formula: CSExpr? = nil

  /// The highlighted ranges, ordered by position and not overlapping. Text that is not
  /// covered (spaces) has no syntax class.
  public private(set) var highlights: [Highlight] = []

  /// The errors and warnings, ordered by position
  public private(set) var diagnostics: [Diagnostic] = []

  /// The brackets, ordered by position
  private var brackets: [Bracket] = []

  /// Maps the scalar index of a bracket's start to the bracket
  private var bracketIndex: [Int: Int] = [:]

  /// Highlights in scalar indices, before sorting
  private var spans: [(start: Int, end: Int, syntaxClass: SyntaxClass)] = []

  /// Analyzes the CS program `text` in the CS context `cs`.
  public convenience init(program text: String,
                          options: CSOptions = .program,
                          in cs: CSContext) {
    self.init(kind: .program, text: text, options: options, in: cs)
  }

  /// Analyzes the formula `text` in the CS context `cs`.
  public convenience init(formula text: String,
                          options: CSOptions = .formula,
                          in cs: CSContext) {
    self.init(kind: .formula, text: text, options: options, in: cs)
  }

  private init(kind: Kind, text: String, options: CSOptions, in cs: CSContext) {
    self.kind = kind
    self.options = options
    self.source = CSSourceMap(text)
    switch options.syntax {
      case .cs:
        self.analyzeCS(in: cs)
      case .lispkit:
        self.analyzeLispKit(in: cs)
    }
    self.matchBrackets()
    self.highlights = self.spans
      .filter { $0.start < $0.end }
      .sorted { $0.start < $1.start }
      .map { Highlight(range: self.source.range(scalars: $0.start, $0.end),
                       syntaxClass: $0.syntaxClass) }
    self.spans = []
    self.diagnostics.sort { $0.range.utf16.lowerBound < $1.range.utf16.lowerBound }
  }

  // MARK: - Public queries

  /// True if the text is complete. It is incomplete if it ends in the middle of a
  /// statement or expression, e.g. with an open bracket or after an operator; a REPL or
  /// formula bar can then wait for more input.
  public private(set) var isComplete: Bool = true

  /// True if there are errors
  public var hasErrors: Bool {
    return self.diagnostics.contains { $0.isError }
  }

  /// The syntax class of the text at UTF-16 offset `offset`, or `nil` for spaces
  public func syntaxClass(atUTF16Offset offset: Int) -> SyntaxClass? {
    var lo = 0
    var hi = self.highlights.count - 1
    while lo <= hi {
      let mid = (lo + hi) / 2
      let range = self.highlights[mid].range.utf16
      if offset < range.lowerBound {
        hi = mid - 1
      } else if offset >= range.upperBound {
        lo = mid + 1
      } else {
        return self.highlights[mid].syntaxClass
      }
    }
    return nil
  }

  /// All pairs of brackets, ordered by the position of the opening bracket. Opening
  /// brackets that are not closed have no `close` range.
  public var bracketPairs: [BracketPair] {
    return self.brackets.compactMap { bracket in
      guard bracket.isOpen else {
        return nil
      }
      return BracketPair(open: self.source.range(scalars: bracket.start, bracket.end),
                         close: bracket.partner.map {
                           self.source.range(scalars: self.brackets[$0].start,
                                             self.brackets[$0].end)
                         })
    }
  }

  /// The ranges of brackets without a matching bracket: opening brackets that are not
  /// closed and closing brackets that do not close anything
  public var unmatchedBrackets: [CSRange] {
    return self.brackets.filter { $0.partner == nil }
                        .map { self.source.range(scalars: $0.start, $0.end) }
  }

  /// Returns the range of the bracket matching the bracket at UTF-16 offset `offset`. The
  /// bracket starting at `offset` is preferred; otherwise the bracket ending at `offset`,
  /// i.e. the one before the cursor, is used. Returns `nil` if there is no bracket at
  /// `offset` or if the bracket is unmatched.
  public func matchingBracket(atUTF16Offset offset: Int) -> CSRange? {
    let index = self.source.scalarIndex(atUTF16Offset: offset)
    var candidates: [Int] = []
    if let b = self.bracketIndex[index] {
      candidates.append(b)
    }
    if index > 0, let b = self.bracketIndex[index - 1], self.brackets[b].end == index {
      candidates.append(b)
    }
    for b in candidates {
      if let partner = self.brackets[b].partner {
        return self.source.range(scalars: self.brackets[partner].start,
                                 self.brackets[partner].end)
      }
    }
    return nil
  }

  /// Returns the indentation level of line `line` (starting at 1): the number of brackets
  /// that are open at the start of the line, less one if the line starts with a closing
  /// bracket, plus one if the line continues a statement of a block or of the top level,
  /// e.g. after a binary operator. An editor multiplies the level by its indentation width
  /// to indent a new line or to re-indent existing lines.
  public func indentationLevel(ofLine line: Int) -> Int {
    let lineStart = self.source.lineStart(line)
    // The brackets that are open at the start of the line
    var stack: [Int] = []
    for (i, bracket) in self.brackets.enumerated() {
      guard bracket.start < lineStart else {
        break
      }
      if bracket.isOpen {
        stack.append(i)
      } else if let partner = bracket.partner, let j = stack.lastIndex(of: partner) {
        stack.removeSubrange(j...)
      }
    }
    var level = stack.count
    // The first token of the line, and the token before the line
    let first = self.tokens.first { self.source.scalarIndex(of: $0.pos) >= lineStart }
    let firstOnLine = first.map { $0.pos.line == line } ?? false
    if firstOnLine, let token = first, token.kind == .punct,
       [")", "]", "}"].contains(token.text) {
      level -= 1
    }
    let inBlock = stack.last.map { self.brackets[$0].closer == "}" } ?? true
    if inBlock && self.kind == .program && self.options.syntax == .cs {
      let previous = self.tokens.last { self.source.scalarIndex(of: $0.end) <= lineStart }
      if let previous = previous, CSSourceAnalysis.leavesUnfinished(previous) {
        level += 1
      } else if firstOnLine, let token = first, CSSourceAnalysis.continues(token) {
        level += 1
      }
    }
    return max(0, level)
  }

  // MARK: - CS syntax

  /// The binary and prefix operators, in their canonical spelling
  private static let operators: Set<String> = [
    ":=", "=", "=>", "||", "&&", "==", "!=", "<", "<=", ">", ">=", "::", "&",
    "+", "-", "*", "/", "%", "^", "**", "!"
  ]

  /// Opening brackets and the closing character that matches them
  private static let openers: [String: Unicode.Scalar] = [
    "(": ")", "[": "]", "{": "}", "#[": "]", "#u8[": "]", "#table[": "]"
  ]

  /// Keywords after which a statement continues on the next line
  private static let continuingKeywords: Set<String> = [
    "then", "else", "do", "in", "and", "or", "not", "mod", "rem", "throw", "unless"
  ]

  /// Returns true if a statement continues on the next line when `token` ends a line.
  private static func leavesUnfinished(_ token: CSToken) -> Bool {
    switch token.kind {
      case .punct:
        return token.text != "!" && (CSSourceAnalysis.operators.contains(token.text) ||
                                     token.text == ",")
      case .keyword:
        return CSSourceAnalysis.continuingKeywords.contains(token.text)
      default:
        return false
    }
  }

  /// Returns true if `token` at the start of a line continues the statement of the
  /// previous line [L11].
  private static func continues(_ token: CSToken) -> Bool {
    switch token.kind {
      case .punct:
        return token.text == "=>" || token.text == "." ||
               (token.spaceAfter && token.text != "!" &&
                CSSourceAnalysis.operators.contains(token.text))
      case .keyword:
        // `else`, `catch` and `finally` are aligned with the start of the statement
        return token.text == "extends"
      default:
        return false
    }
  }

  private func analyzeCS(in cs: CSContext) {
    let diagnostics = CSDiagnostics()
    let parser = CSParser(source: self.source.text,
                          symbols: cs.context.symbols,
                          referencesEnabled: self.options.referencesEnabled,
                          diagnostics: diagnostics)
    switch self.kind {
      case .program:
        let result = parser.parseProgram()
        self.statements = result.statements
        _ = CSTranslator(core: cs.core, diagnostics: diagnostics)
              .translate(program: result.statements)
      case .formula:
        let (expr, _) = parser.parseFormula()
        self.formula = expr
        if let expr = expr {
          _ = CSTranslator(core: cs.core, diagnostics: diagnostics).translate(expr)
        }
    }
    self.tokens = Array(parser.tokens.dropLast())
    self.comments = parser.comments
    self.isComplete = !diagnostics.all.contains { $0.isError && $0.atEndOfInput }
    for diagnostic in diagnostics.all {
      self.diagnostics.append(self.diagnostic(diagnostic))
    }
    for comment in self.comments {
      self.addSpan(comment.pos, comment.end, .comment)
    }
    self.highlightTokens(contextualKeywords: parser.contextualKeywords)
  }

  /// Converts `diagnostic` into a diagnostic with a range. A diagnostic without an end
  /// covers the token at its position, or the character there.
  private func diagnostic(_ diagnostic: CSDiagnostic) -> Diagnostic {
    let start = self.source.scalarIndex(of: diagnostic.pos)
    var end = self.source.scalarIndex(of: diagnostic.end)
    if end <= start {
      if let token = self.tokens.first(where: { $0.pos == diagnostic.pos }) {
        end = self.source.scalarIndex(of: token.end)
      } else if start < self.source.lineEnd(diagnostic.pos.line) {
        end = start + 1
      }
    }
    return Diagnostic(severity: diagnostic.severity,
                      message: diagnostic.message,
                      range: self.source.range(scalars: start, end),
                      atEndOfInput: diagnostic.atEndOfInput)
  }

  private func addSpan(_ start: CSPosition, _ end: CSPosition, _ syntaxClass: SyntaxClass) {
    self.spans.append((self.source.scalarIndex(of: start), self.source.scalarIndex(of: end),
                       syntaxClass))
  }

  private func addBracket(_ start: Int, _ end: Int, isOpen: Bool, closer: Unicode.Scalar) {
    self.brackets.append(Bracket(start: start, end: end, isOpen: isOpen, closer: closer))
  }

  private func highlightTokens(contextualKeywords: Set<Int>) {
    // For every open bracket, whether it contains quoted data
    var quoted: [Bool] = []
    // True after a quote that is directly followed by a collection
    var quoteNext = false
    for (i, token) in self.tokens.enumerated() {
      let start = self.source.scalarIndex(of: token.pos)
      let end = self.source.scalarIndex(of: token.end)
      let inData = quoted.last ?? false
      let afterQuote = i > 0 && self.tokens[i - 1].isPunct("'") && !token.spaceBefore
      var syntaxClass: SyntaxClass
      switch token.kind {
        case .eof:
          continue
        case .error:
          syntaxClass = .invalid
        case .ident:
          syntaxClass = contextualKeywords.contains(i) ? .contextualKeyword
                      : (inData || afterQuote) ? .symbol : .identifier
        case .keyword:
          syntaxClass = (token.text == "true" || token.text == "false") ? .boolean : .keyword
        case .number:
          syntaxClass = .number
        case .string:
          syntaxClass = .string
        case .char:
          syntaxClass = .character
        case .boolean:
          syntaxClass = .boolean
        case .date:
          syntaxClass = .date
        case .reference:
          if inData || afterQuote {
            syntaxClass = .symbol
          } else if i >= 2, !token.spaceBefore, self.tokens[i - 1].isPunct("."),
                    !self.tokens[i - 1].spaceBefore,
                    self.tokens[i - 2].kind == .ident || self.tokens[i - 2].isKeyword("self"),
                    self.spans.count >= 2 {
            // A reference to a cell of another sheet, e.g. `Data.A1`: one reference
            self.spans.removeLast(2)
            self.spans.append((self.source.scalarIndex(of: self.tokens[i - 2].pos), end,
                               .reference))
            continue
          } else {
            syntaxClass = .reference
          }
        case .quotedList, .sexpr:
          // The first character (`'` or `@`), then the s-expression
          self.spans.append((start, start + 1, token.kind == .quotedList ? .symbol
                                                                          : .punctuation))
          self.lexScheme(from: start + 1, to: end,
                         data: token.kind == .quotedList,
                         references: false)
          continue
        case .punct:
          if let closer = CSSourceAnalysis.openers[token.text] {
            self.addBracket(start, end, isOpen: true, closer: closer)
            quoted.append(inData || quoteNext)
            quoteNext = false
            syntaxClass = .punctuation
          } else if [")", "]", "}"].contains(token.text) {
            self.addBracket(start, end, isOpen: false, closer: token.text.unicodeScalars.first!)
            if !quoted.isEmpty {
              quoted.removeLast()
            }
            syntaxClass = .punctuation
          } else if token.text == "'" {
            let next = i + 1 < self.tokens.count ? self.tokens[i + 1] : nil
            quoteNext = next.map { !$0.spaceBefore && ($0.isPunct("[") || $0.isPunct("#[")) }
                          ?? false
            syntaxClass = .symbol
          } else if CSSourceAnalysis.operators.contains(token.text) {
            syntaxClass = .operator
          } else {
            syntaxClass = .punctuation
          }
      }
      self.spans.append((start, end, syntaxClass))
    }
  }

  // MARK: - LispKit syntax

  private func analyzeLispKit(in cs: CSContext) {
    self.lexScheme(from: 0, to: self.source.scalars.count, data: false,
                   references: self.options.referencesEnabled)
    do {
      switch self.kind {
        case .program:
          _ = try cs.compile(program: self.source.text, options: self.options)
        case .formula:
          _ = try cs.compile(formula: self.source.text, options: self.options)
      }
    } catch let error as RuntimeError {
      let pos = error.pos.isUnknown
        ? CSPosition(line: 1, column: 1)
        : CSPosition(line: Int(error.pos.line), column: max(1, Int(error.pos.column)))
      let start = self.source.scalarIndex(of: pos)
      let end = start < self.source.lineEnd(pos.line) ? start + 1 : start
      self.diagnostics.append(Diagnostic(severity: .error,
                                         message: error.message,
                                         range: self.source.range(scalars: start, end),
                                         atEndOfInput: false))
    } catch {
      self.diagnostics.append(Diagnostic(severity: .error,
                                         message: "\(error)",
                                         range: self.source.range(scalars: 0, 0),
                                         atEndOfInput: false))
    }
    self.isComplete = !self.schemeUnterminated && self.unclosedSchemeBrackets == 0
  }

  /// True if the last Scheme string, symbol or block comment is not terminated
  private var schemeUnterminated = false

  /// The number of Scheme brackets that are open at the end of the text
  private var unclosedSchemeBrackets: Int {
    var depth = 0
    for bracket in self.brackets {
      depth += bracket.isOpen ? 1 : (depth > 0 ? -1 : 0)
    }
    return depth
  }

  /// The special forms of Scheme, highlighted as keywords in Scheme code
  private static let specialForms: Set<String> = [
    "define", "define-values", "define-record-type", "define-syntax", "define-library",
    "define-datatype", "lambda", "case-lambda", "let", "let*", "letrec", "letrec*",
    "let-values", "let*-values", "let-syntax", "letrec-syntax", "if", "cond", "case",
    "when", "unless", "do", "begin", "set!", "quote", "quasiquote", "unquote",
    "unquote-splicing", "and", "or", "else", "=>", "guard", "delay", "delay-force",
    "parameterize", "syntax-rules", "import", "export", "match"
  ]

  private static func isSchemeDelimiter(_ ch: Unicode.Scalar) -> Bool {
    return CSScanner.isWhitespace(ch) ||
           "()[]\";'`,".unicodeScalars.contains(ch)
  }

  /// Highlights the Scheme code between the scalar indices `start` and `end`. In `data`
  /// mode, identifiers are symbols; otherwise they are identifiers, special forms are
  /// keywords and, if `references` is true, symbols shaped like spreadsheet references
  /// are references.
  private func lexScheme(from start: Int, to end: Int, data: Bool, references: Bool) {
    let chars = self.source.scalars
    var i = start
    // Whether each open bracket contains data
    var modes: [Bool] = []
    // True after a quote, until the next datum
    var quoteNext = false
    func peek(_ j: Int) -> Unicode.Scalar? {
      return j < end ? chars[j] : nil
    }
    func span(_ s: Int, _ e: Int, _ c: SyntaxClass) {
      self.spans.append((s, e, c))
    }
    while i < end {
      let ch = chars[i]
      let s = i
      let inData = data || (modes.last ?? false) || quoteNext
      if CSScanner.isWhitespace(ch) {
        i += 1
        continue
      }
      switch ch {
        case ";":
          while i < end && chars[i] != "\n" && chars[i] != "\r" {
            i += 1
          }
          span(s, i, .comment)
        case "(", "[":
          i += 1
          self.addBracket(s, i, isOpen: true, closer: ch == "(" ? ")" : "]")
          modes.append(inData)
          quoteNext = false
          span(s, i, .punctuation)
        case ")", "]":
          i += 1
          self.addBracket(s, i, isOpen: false, closer: ch)
          if !modes.isEmpty {
            modes.removeLast()
          }
          span(s, i, .punctuation)
        case "'", "`":
          i += 1
          quoteNext = true
          span(s, i, .symbol)
        case ",":
          i += 1
          if peek(i) == "@" {
            i += 1
          }
          quoteNext = false
          span(s, i, .punctuation)
        case "\"":
          i += 1
          var terminated = false
          while i < end {
            if chars[i] == "\\" {
              i += 2
            } else if chars[i] == "\"" {
              i += 1
              terminated = true
              break
            } else {
              i += 1
            }
          }
          i = min(i, end)
          self.schemeUnterminated = !terminated
          quoteNext = false
          span(s, i, .string)
        case "|":
          i += 1
          var terminated = false
          while i < end {
            if chars[i] == "\\" {
              i += 2
            } else if chars[i] == "|" {
              i += 1
              terminated = true
              break
            } else {
              i += 1
            }
          }
          i = min(i, end)
          self.schemeUnterminated = !terminated
          quoteNext = false
          span(s, i, inData ? .symbol : .identifier)
        case "#" where peek(i + 1) == "|":
          i += 2
          var depth = 1
          while i < end && depth > 0 {
            if chars[i] == "#" && peek(i + 1) == "|" {
              depth += 1
              i += 2
            } else if chars[i] == "|" && peek(i + 1) == "#" {
              depth -= 1
              i += 2
            } else {
              i += 1
            }
          }
          self.schemeUnterminated = depth > 0
          span(s, i, .comment)
        case "#" where peek(i + 1) == ";":
          i += 2
          span(s, i, .comment)
        case "#" where peek(i + 1) == "\\":
          i += 2
          if let c = peek(i) {
            i += 1
            if c.properties.isAlphabetic {
              while let n = peek(i), !CSSourceAnalysis.isSchemeDelimiter(n) {
                i += 1
              }
            }
          }
          quoteNext = false
          span(s, i, .character)
        case "#" where peek(i + 1) == "(":
          i += 2
          self.addBracket(s, i, isOpen: true, closer: ")")
          modes.append(inData)
          quoteNext = false
          span(s, i, .punctuation)
        default:
          // An atom: everything up to the next delimiter
          i += 1
          while let n = peek(i), !CSSourceAnalysis.isSchemeDelimiter(n) {
            if n == "(" {
              break
            }
            i += 1
          }
          var atom = String.UnicodeScalarView()
          atom.append(contentsOf: chars[s..<i])
          let text = String(atom)
          // Bytevector and other prefixed brackets, e.g. `#u8(`
          if text.hasPrefix("#"), peek(i) == "(" {
            i += 1
            self.addBracket(s, i, isOpen: true, closer: ")")
            modes.append(inData)
            quoteNext = false
            span(s, i, .punctuation)
            continue
          }
          span(s, i, self.schemeAtomClass(text, data: inData, references: references))
          quoteNext = false
      }
    }
  }

  /// The syntax class of the Scheme atom `text`.
  private func schemeAtomClass(_ text: String, data: Bool, references: Bool) -> SyntaxClass {
    let chars = Array(text.unicodeScalars)
    func isDigit(_ j: Int) -> Bool {
      return j < chars.count && chars[j].properties.numericType == .decimal
    }
    if ["#t", "#f", "#true", "#false"].contains(text) {
      return .boolean
    }
    if text.hasPrefix("#!") {
      return .keyword
    }
    if chars.first == "#" {
      if chars.count > 1 && "xXbBoOdDeEiI".unicodeScalars.contains(chars[1]) {
        return .number
      }
      return .invalid
    }
    if isDigit(0) ||
       ((chars.first == "+" || chars.first == "-") &&
        (isDigit(1) || (chars.count > 2 && chars[1] == "." && isDigit(2)))) ||
       (chars.first == "." && isDigit(1)) ||
       ["+inf.0", "-inf.0", "+nan.0", "-nan.0", "+i", "-i"].contains(text) {
      return .number
    }
    if text == "." {
      return .punctuation
    }
    if data {
      return .symbol
    }
    if CSSourceAnalysis.specialForms.contains(text) {
      return .keyword
    }
    if references {
      var name = Substring(text)
      if let dot = text.lastIndex(of: "."), dot != text.startIndex {
        name = text[text.index(after: dot)...]
      }
      if CSReferenceName.parse(String(name)) != nil {
        return .reference
      }
    }
    return .identifier
  }

  // MARK: - Brackets

  /// Matches the brackets: a closing bracket matches the innermost open bracket of the
  /// same kind; open brackets in between remain unmatched. A closing bracket without an
  /// open bracket of its kind is unmatched.
  private func matchBrackets() {
    var stack: [Int] = []
    for i in self.brackets.indices {
      self.bracketIndex[self.brackets[i].start] = i
      if self.brackets[i].isOpen {
        stack.append(i)
      } else if let j = stack.lastIndex(where: {
                  self.brackets[$0].closer == self.brackets[i].closer
                }) {
        let open = stack[j]
        stack.removeSubrange(j...)
        self.brackets[open].partner = i
        self.brackets[i].partner = open
      }
    }
  }
}
