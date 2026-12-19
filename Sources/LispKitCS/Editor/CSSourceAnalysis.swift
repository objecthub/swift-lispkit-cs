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
/// warnings with ranges, bracket matching, indentation and whether the input is complete;
/// and for CS syntax, the names defined in the text and where they are visible, which
/// give semantic highlighting, go to definition, the occurrences of a name and completion.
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
    /// The defining occurrence of a name, e.g. `f` in `f(x) := ...` or `x` in `for x in xs`
    case definition
    /// Parameters of functions, lambdas and patterns
    case parameter
    /// Records, variants of datatypes, derived patterns and types used in the text
    case constructor
  }

  /// The kinds of names, for bindings and completions
  public enum SymbolKind: String, Equatable, Hashable, CaseIterable {
    case keyword
    case variable
    case function
    case parameter
    /// The constructor of a record or a variant of a datatype
    case constructor
    /// A derived pattern
    case pattern
    /// The type of a record or a datatype, e.g. `<Point>`
    case type
    /// A special form or macro of the environment
    case syntax
    case library
    /// A sheet of a spreadsheet
    case sheet
    /// A named table of a sheet
    case table
  }

  /// A name defined in the analyzed text
  public struct Binding: Equatable, CustomStringConvertible {
    public let name: String
    public let kind: SymbolKind
    /// The range of the defining occurrence of the name
    public let range: CSRange
    /// The signature of a function, constructor or pattern, e.g. `greet(name, n = 1)`
    public internal(set) var signature: String?
    /// True for top-level definitions of a program
    public let isTopLevel: Bool

    public var description: String {
      return "\(self.signature ?? self.name): \(self.kind.rawValue) at \(self.range)"
    }
  }

  /// A completion candidate
  public struct Completion: Equatable, CustomStringConvertible {
    /// The name, as shown to the user
    public let name: String
    /// The text to insert; names that are no plain words are enclosed in backquotes
    public let insertText: String
    public let kind: SymbolKind
    /// The signature, if known
    public let detail: String?
    /// The documentation of a definition of the environment, if any
    public let documentation: String?

    public var description: String {
      return "\(self.insertText): \(self.kind.rawValue)"
    }
  }

  /// The completions at a position: the candidates for the text in `range`, the prefix of
  /// a name the user is typing, which the selected candidate replaces
  public struct Completions {
    public let range: CSRange
    public let prefix: String
    public let items: [Completion]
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

  /// The CS context of the analysis
  private let cs: CSContext

  /// The scopes of CS code
  private var scopes: CSScopeAnalysis? = nil

  /// For every token, whether the text after it is quoted data
  private var dataAfter: [Bool] = []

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
    self.cs = cs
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

  // MARK: - Names

  /// The names defined in the text, in the order of the analysis: top-level definitions
  /// first, then the local bindings. Empty for text in LispKit syntax.
  public var bindings: [Binding] {
    return self.scopes?.bindings ?? []
  }

  /// The names of the top-level definitions of a program, in order, e.g. for an outline
  public var topLevelBindings: [Binding] {
    return self.scopes.map { s in s.globals.map { s.bindings[$0] } } ?? []
  }

  /// The scalar index of the start and end of every token
  private lazy var tokenBounds: [(start: Int, end: Int)] = self.tokens.map {
    (self.source.scalarIndex(of: $0.pos), self.source.scalarIndex(of: $0.end))
  }

  /// Returns the index of the last token that starts before scalar index `c`, if any.
  private func tokenBefore(scalar c: Int) -> Int? {
    var lo = 0
    var hi = self.tokenBounds.count - 1
    var result: Int? = nil
    while lo <= hi {
      let mid = (lo + hi) / 2
      if self.tokenBounds[mid].start < c {
        result = mid
        lo = mid + 1
      } else {
        hi = mid - 1
      }
    }
    return result
  }

  /// Returns the index of the identifier token at UTF-16 offset `offset`: the token that
  /// contains the offset, or the token that ends there.
  private func identifierToken(atUTF16Offset offset: Int) -> Int? {
    let c = self.source.scalarIndex(atUTF16Offset: offset)
    let after = self.tokenBefore(scalar: c + 1)
    for i in [after, after.map { $0 - 1 }].compactMap({ $0 }) where i >= 0 {
      let token = self.tokens[i]
      let bounds = self.tokenBounds[i]
      if token.kind == .ident && bounds.start <= c && c <= bounds.end {
        return i
      }
    }
    return nil
  }

  /// The binding of the name at UTF-16 offset `offset`, whether it is the defining
  /// occurrence or a use of the name. Returns nil if there is no name at the offset or if
  /// the name is not defined in the text, e.g. because it is defined by a library.
  public func binding(atUTF16Offset offset: Int) -> Binding? {
    guard let scopes = self.scopes,
          let i = self.identifierToken(atUTF16Offset: offset),
          let b = scopes.occurrences[i] else {
      return nil
    }
    return scopes.bindings[b]
  }

  /// The range of the definition of the name at UTF-16 offset `offset` (go to definition)
  public func definition(atUTF16Offset offset: Int) -> CSRange? {
    return self.binding(atUTF16Offset: offset)?.range
  }

  /// The ranges of all occurrences of the name at UTF-16 offset `offset` that refer to the
  /// same binding, including the definition. For a name that is not defined in the text,
  /// these are the occurrences of the name that are not defined in the text either.
  public func occurrences(atUTF16Offset offset: Int) -> [CSRange] {
    guard let scopes = self.scopes, let i = self.identifierToken(atUTF16Offset: offset) else {
      return []
    }
    let binding = scopes.occurrences[i]
    let name = self.tokens[i].text
    return self.tokens.indices.filter { j in
      guard self.tokens[j].kind == .ident else {
        return false
      }
      if let binding = binding {
        return scopes.occurrences[j] == binding
      }
      return scopes.occurrences[j] == nil && self.tokens[j].text == name &&
             !self.dataAfter(j - 1) &&
             !(j > 0 && self.tokens[j - 1].isPunct("'") && !self.tokens[j].spaceBefore)
    }.map { self.source.range(from: self.tokens[$0].pos, to: self.tokens[$0].end) }
  }

  /// The names defined in the text that are visible at UTF-16 offset `offset`, innermost
  /// first; shadowed names are left out.
  public func visibleBindings(atUTF16Offset offset: Int) -> [Binding] {
    let c = self.source.scalarIndex(atUTF16Offset: offset)
    return self.visibleBindingIndices(atScalar: c).map { self.scopes!.bindings[$0] }
  }

  private func visibleBindingIndices(atScalar c: Int, excludingToken token: Int? = nil) -> [Int] {
    guard let scopes = self.scopes else {
      return []
    }
    let regions = scopes.regions.filter { region in
      guard region.lo < self.tokenBounds.count else {
        return false
      }
      let start = self.tokenBounds[region.lo].start
      let last = self.tokens.indices.contains(region.hi) ? self.tokens[region.hi] : nil
      let end = region.hi >= self.tokenBounds.count
        ? self.source.scalars.count
        : (last.map { $0.kind == .punct && [")", "]", "}"].contains($0.text) } ?? false)
          ? self.tokenBounds[region.hi].start
          : self.tokenBounds[region.hi].end
      return start <= c && c <= end
    }.sorted { ($0.hi - $0.lo) < ($1.hi - $1.lo) }
    var seen: Set<String> = []
    var result: [Int] = []
    for b in regions.flatMap({ $0.bindings }) + scopes.globals
        where scopes.bindingTokens[b] != token || scopes.bindings[b].name != self.tokens[token!].text {
      if seen.insert(scopes.bindings[b].name).inserted {
        result.append(b)
      }
    }
    return result
  }

  /// True if the text after token `i` is quoted data
  private func dataAfter(_ i: Int) -> Bool {
    return i >= 0 && i < self.dataAfter.count && self.dataAfter[i]
  }

  // MARK: - Completion

  /// Returns the completions at UTF-16 offset `offset`: the names defined in the text that
  /// are visible there, innermost first, the names of environment `env` (by default, the
  /// environment of the CS context), including the procedures of imported libraries, and
  /// the keywords. Only candidates that start with the prefix before the offset are
  /// returned, ignoring case.
  ///
  /// After `import`, the candidates are the names of the available libraries; after the
  /// name of a sheet and `.`, the names of the sheet's tables. There are no candidates in
  /// comments, strings and other literals, in quoted data and after other member accesses.
  ///
  /// The first use of the environment of the CS context imports `(lispkit cs)` into it, so
  /// this method must not run concurrently with the evaluation of code in the context.
  public func completions(atUTF16Offset offset: Int, in env: Env? = nil) -> Completions {
    let c = self.source.scalarIndex(atUTF16Offset: offset)
    let environment = Lazy { (try? (env ?? self.cs.environment).environment) ?? nil }
    switch self.options.syntax {
      case .cs:
        return self.csCompletions(atScalar: c, environment: environment)
      case .lispkit:
        return self.lispKitCompletions(atScalar: c, environment: environment)
    }
  }

  private func noCompletions(at c: Int) -> Completions {
    return Completions(range: self.source.range(scalars: c, c), prefix: "", items: [])
  }

  private func csCompletions(atScalar c: Int, environment: Lazy<Environment?>) -> Completions {
    // No completions in comments
    for comment in self.comments {
      let start = self.source.scalarIndex(of: comment.pos)
      let end = self.source.scalarIndex(of: comment.end)
      if start < c && (c < end || (c == end && !comment.isBlock) ||
                       (c == end && end == self.source.scalars.count)) {
        return self.noCompletions(at: c)
      }
    }
    var prefixStart = c
    var prefixToken: Int? = nil
    var previous = self.tokenBefore(scalar: c)
    if let t = previous, self.tokenBounds[t].end >= c {
      switch self.tokens[t].kind {
        case .ident, .keyword, .reference:
          prefixStart = self.tokenBounds[t].start
          prefixToken = t
          previous = t - 1
        case .punct:
          if self.tokenBounds[t].end > c {
            return self.noCompletions(at: c)
          }
        case .error where self.tokens[t].lexeme.hasPrefix("`"):
          // An unterminated verbatim identifier
          prefixStart = self.tokenBounds[t].start
          prefixToken = t
          previous = t - 1
        default:
          return self.noCompletions(at: c)
      }
    }
    if let p = previous, p >= 0 {
      // Quoted data
      if self.dataAfter(p) || (self.tokens[p].isPunct("'") &&
                               self.tokenBounds[p].end == prefixStart) {
        return self.noCompletions(at: c)
      }
      // Library names
      if let start = self.libraryContext(previous: p, prefixStart: prefixStart) {
        return self.libraryCompletions(from: start, to: c)
      }
      // Member access
      if self.tokens[p].isPunct(".") && self.tokenBounds[p].end == prefixStart {
        return self.memberCompletions(after: p, from: prefixStart, to: c,
                                      environment: environment)
      }
    }
    let prefix = String(self.text(scalars: prefixStart, c))
    var items: [Completion] = []
    var seen: Set<String> = []
    func add(_ completion: Completion) {
      if self.matches(completion.name, prefix) && seen.insert(completion.name).inserted {
        items.append(completion)
      }
    }
    if let scopes = self.scopes {
      for b in self.visibleBindingIndices(atScalar: c, excludingToken: prefixToken) {
        let binding = scopes.bindings[b]
        add(Completion(name: binding.name, insertText: self.insertText(binding.name),
                       kind: binding.kind, detail: binding.signature, documentation: nil))
      }
    }
    // Names of the environment that are keywords of CS, e.g. `if`, are only reachable in
    // backquotes; CS code uses the keywords instead
    for completion in self.environmentCompletions(environment.value)
        where !CSScanner.keywords.contains(completion.name) {
      add(completion)
    }
    for keyword in CSScanner.keywords.sorted() {
      add(Completion(name: keyword, insertText: keyword, kind: .keyword, detail: nil,
                     documentation: nil))
    }
    return Completions(range: self.source.range(scalars: prefixStart, c),
                       prefix: prefix, items: items)
  }

  /// Returns true if `name` starts with `prefix`, ignoring case and a leading backquote.
  private func matches(_ name: String, _ prefix: String) -> Bool {
    let prefix = prefix.hasPrefix("`") ? prefix.dropFirst() : prefix[...]
    return prefix.isEmpty || name.lowercased().hasPrefix(prefix.lowercased())
  }

  /// The text to insert for `name`
  private func insertText(_ name: String) -> String {
    if self.options.syntax == .lispkit || CSScanner.isPlainWord(name) {
      return name
    }
    return "`\(name)`"
  }

  private func text(scalars start: Int, _ end: Int) -> String.UnicodeScalarView {
    var text = String.UnicodeScalarView()
    text.append(contentsOf: self.source.scalars[start..<max(start, end)])
    return text
  }

  /// The completions for the names bound in `environment`, sorted by name
  private func environmentCompletions(_ environment: Environment?) -> [Completion] {
    guard let environment = environment else {
      return []
    }
    return environment.boundSymbols.map { sym in
      let name = sym.identifier
      let kind: SymbolKind
      switch environment[sym] {
        case .some(.procedure(_)):
          kind = .function
        case .some(.special(_)):
          kind = .syntax
        case .some(.object(let obj)) where obj is CSSheet:
          kind = .sheet
        default:
          kind = .variable
      }
      return Completion(name: name, insertText: self.insertText(name), kind: kind,
                        detail: nil, documentation: environment.documentation(sym))
    }.sorted { $0.name < $1.name }
  }

  /// The completions after `sheet.`: the names of the tables of the sheet
  private func memberCompletions(after dot: Int,
                                 from start: Int,
                                 to c: Int,
                                 environment: Lazy<Environment?>) -> Completions {
    let prefix = String(self.text(scalars: start, c))
    guard dot > 0, self.tokens[dot - 1].kind == .ident,
          self.scopes?.occurrences[dot - 1] == nil,
          let sheet = self.sheet(named: self.tokens[dot - 1].text, in: environment.value) else {
      return Completions(range: self.source.range(scalars: start, c), prefix: prefix,
                         items: [])
    }
    return Completions(range: self.source.range(scalars: start, c), prefix: prefix,
                       items: self.tableCompletions(sheet, prefix))
  }

  private func sheet(named name: String, in environment: Environment?) -> CSSheet? {
    guard let environment = environment,
          case .some(.object(let obj)) = environment[self.cs.context.symbols.intern(name)] else {
      return nil
    }
    return obj as? CSSheet
  }

  private func tableCompletions(_ sheet: CSSheet, _ prefix: String) -> [Completion] {
    return sheet.tableNames.filter { self.matches($0, prefix) }.map {
      Completion(name: $0, insertText: self.insertText($0), kind: .table,
                 detail: "\(sheet.name).\($0)", documentation: nil)
    }
  }

  /// Determines whether a library name is expected after token `previous`; returns the
  /// start of the library name typed so far, including its dotted parts.
  private func libraryContext(previous: Int, prefixStart: Int) -> Int? {
    var p = previous
    var start = prefixStart
    // The parts of a dotted name before the prefix, e.g. `lispkit.` in `lispkit.ba`
    while p >= 0, self.tokenBounds[p].end == start,
          self.tokens[p].kind == .ident || self.tokens[p].kind == .number ||
          self.tokens[p].isPunct(".") {
      start = self.tokenBounds[p].start
      p -= 1
    }
    guard p >= 0 else {
      return nil
    }
    let token = self.tokens[p]
    if token.isKeyword("import") {
      return start
    }
    if token.isPunct("(") {
      // The first element of an import set, e.g. `import (srfi.1 only fold)`
      var k = p - 1
      while k >= 0 && self.tokens[k].isPunct("(") {
        k -= 1
      }
      if k >= 0 && (self.tokens[k].isKeyword("import") ||
                    (self.tokens[k].isPunct(",") && self.isImportComma(k))) {
        return start
      }
    } else if token.isPunct(",") && self.isImportComma(p) {
      return start
    }
    return nil
  }

  /// Returns true if the comma with token index `comma` separates the import sets of an
  /// import statement.
  private func isImportComma(_ comma: Int) -> Bool {
    var depth = 0
    var k = comma - 1
    while k >= 0 {
      let t = self.tokens[k]
      if t.isKeyword("import") {
        return depth == 0
      }
      if t.kind == .punct && [")", "]", "}"].contains(t.text) {
        depth += 1
      } else if t.kind == .punct && CSSourceAnalysis.openers[t.text] != nil {
        if depth == 0 {
          return false
        }
        depth -= 1
      } else if t.kind == .keyword || t.isPunct(":=") || t.isPunct(";") {
        return false
      }
      // A line break ends the statement, unless the line before ends with a comma
      if depth == 0 && t.newlineBefore && !(k > 0 && self.tokens[k - 1].isPunct(",")) {
        return false
      }
      k -= 1
    }
    return false
  }

  /// The names of the available libraries, in CS syntax, e.g. `lispkit.base`
  private lazy var libraryNames: [String] = {
    var names: Set<String> = []
    for name in self.cs.context.libraries.libraries.keys {
      var parts: [String] = []
      var expr = name
      while case .pair(let head, let tail) = expr {
        switch head {
          case .symbol(let sym):
            parts.append(sym.identifier)
          case .fixnum(let n):
            parts.append(String(n))
          default:
            parts.append(head.description)
        }
        expr = tail
      }
      names.insert(parts.joined(separator: "."))
    }
    for url in self.cs.context.fileHandler.librarySearchUrls {
      // The enumerator returns paths relative to the search path, e.g. `srfi/1.sld`
      guard let files = FileManager.default.enumerator(atPath: url.path) else {
        continue
      }
      for case let file as String in files where file.hasSuffix(".sld") {
        names.insert(file.dropLast(4).split(separator: "/").joined(separator: "."))
      }
    }
    return names.sorted()
  }()

  private func libraryCompletions(from start: Int, to c: Int) -> Completions {
    let prefix = String(self.text(scalars: start, c))
    return Completions(range: self.source.range(scalars: start, c), prefix: prefix,
                       items: self.libraryNames.filter { self.matches($0, prefix) }.map {
                         Completion(name: $0, insertText: $0, kind: .library, detail: nil,
                                    documentation: nil)
                       })
  }

  private func lispKitCompletions(atScalar c: Int, environment: Lazy<Environment?>) -> Completions {
    if c > 0, let syntaxClass = self.syntaxClass(atUTF16Offset: self.source.utf16Offset(
                ofScalar: c - 1)),
       [.comment, .string, .character, .number, .boolean].contains(syntaxClass) {
      return self.noCompletions(at: c)
    }
    var start = c
    while start > 0 && !CSSourceAnalysis.isSchemeDelimiter(self.source.scalars[start - 1]) &&
          self.source.scalars[start - 1] != "(" {
      start -= 1
    }
    let prefix = String(self.text(scalars: start, c))
    let range = self.source.range(scalars: start, c)
    if prefix.hasPrefix("#") {
      return self.noCompletions(at: c)
    }
    // Tables of a sheet, e.g. `Data.Sa`
    if let dot = prefix.lastIndex(of: "."), dot != prefix.startIndex,
       let sheet = self.sheet(named: String(prefix[..<dot]), in: environment.value) {
      let tablePrefix = String(prefix[prefix.index(after: dot)...])
      return Completions(range: range, prefix: prefix,
                         items: self.tableCompletions(sheet, tablePrefix).map {
                           Completion(name: $0.detail!, insertText: $0.detail!, kind: .table,
                                      detail: nil, documentation: nil)
                         })
    }
    return Completions(range: range, prefix: prefix,
                       items: self.environmentCompletions(environment.value).filter {
                         self.matches($0.name, prefix)
                       })
  }

  // MARK: - CS syntax

  /// The binary and prefix operators, in their canonical spelling
  private static let operators: Set<String> = [
    ":=", "=", "=>", "||", "&&", "==", "!=", "<", "<=", ">", ">=", "::", "??", "&",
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
    self.scopes = self.isComplete
      ? CSScopeAnalysis(tokens: parser.tokens, source: self.source,
                        statements: self.statements, formula: self.formula)
      : self.repairedScopes(in: cs)
    self.highlightTokens(contextualKeywords: parser.contextualKeywords)
  }

  /// The placeholder for a missing expression at the end of incomplete code
  static let hole = "__cs_editor_hole__"

  /// Analyzes the scopes of incomplete code. The parser drops a statement that it cannot
  /// complete, so the scopes are computed for a repaired copy of the text, which ends with a
  /// placeholder for a missing expression and the missing closing brackets. The tokens of
  /// the copy begin with the tokens of the text.
  private func repairedScopes(in cs: CSContext) -> CSScopeAnalysis {
    var stack: [String] = []
    for token in self.tokens where token.kind == .punct {
      if let closer = CSSourceAnalysis.openers[token.text] {
        stack.append(String(closer))
      } else if [")", "]", "}"].contains(token.text),
                let i = stack.lastIndex(of: token.text) {
        stack.removeSubrange(i...)
      }
    }
    let endsWithDot = self.tokens.last.map {
      $0.isPunct(".") && self.source.scalarIndex(of: $0.end) == self.source.scalars.count
    } ?? false
    let repaired = self.source.text + (endsWithDot ? "" : "\n") + CSSourceAnalysis.hole +
                   stack.reversed().map { "\n" + $0 }.joined()
    let parser = CSParser(source: repaired,
                          symbols: cs.context.symbols,
                          referencesEnabled: self.options.referencesEnabled,
                          diagnostics: CSDiagnostics())
    switch self.kind {
      case .program:
        let statements = parser.parseProgram().statements
        return CSScopeAnalysis(tokens: parser.tokens, source: CSSourceMap(repaired),
                               statements: statements, formula: nil)
      case .formula:
        let formula = parser.parseFormula().0
        return CSScopeAnalysis(tokens: parser.tokens, source: CSSourceMap(repaired),
                               statements: [], formula: formula)
    }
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

  /// The syntax class of the identifier token with index `i`, given by its binding
  private func semanticClass(ofToken i: Int) -> SyntaxClass {
    guard let scopes = self.scopes, let b = scopes.occurrences[i] else {
      return .identifier
    }
    switch scopes.bindings[b].kind {
      case .parameter:
        return .parameter
      case _ where scopes.bindingTokens[b] == i:
        return .definition
      case .constructor, .pattern, .type:
        return .constructor
      default:
        return .identifier
    }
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
      defer {
        self.dataAfter.append((quoted.last ?? false) || quoteNext)
      }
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
                      : (inData || afterQuote) ? .symbol : self.semanticClass(ofToken: i)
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
          let invalid = token.reference?.isInvalid ?? false
          if !(inData || afterQuote) && invalid {
            self.diagnostics.append(Diagnostic(
              severity: .warning,
              message: "invalid reference #REF: the referenced cells were deleted or lie " +
                       "off the sheet",
              range: self.source.range(scalars: start, end),
              atEndOfInput: false))
          }
          if inData || afterQuote {
            syntaxClass = .symbol
          } else if i >= 2, !token.spaceBefore, self.tokens[i - 1].isPunct("."),
                    !self.tokens[i - 1].spaceBefore,
                    self.tokens[i - 2].kind == .ident || self.tokens[i - 2].isKeyword("self"),
                    self.spans.count >= 2 {
            // A reference to a cell of another sheet, e.g. `Data.A1`: one reference
            self.spans.removeLast(2)
            self.spans.append((self.source.scalarIndex(of: self.tokens[i - 2].pos), end,
                               invalid ? .invalid : .reference))
            continue
          } else {
            syntaxClass = invalid ? .invalid : .reference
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
          // A symbol within bars may be a reference, e.g. `|Q1 Data.A1|` or `|#REF|`
          var syntaxClass: SyntaxClass = inData ? .symbol : .identifier
          if terminated && !inData && references && i - s > 2 {
            let inner = String(String.UnicodeScalarView(chars[(s + 1)..<(i - 1)]))
            if !inner.contains("\\") {
              let atom = self.schemeAtomClass(inner, data: false, references: true)
              if atom == .reference || atom == .invalid {
                syntaxClass = atom
              }
            }
          }
          span(s, i, syntaxClass)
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
      if name == "#REF" {
        return .invalid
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

/// A value that is computed when it is first needed
final class Lazy<T> {
  private var computed: T? = nil
  private let compute: () -> T

  init(_ compute: @escaping () -> T) {
    self.compute = compute
  }

  var value: T {
    if let value = self.computed {
      return value
    }
    let value = self.compute()
    self.computed = value
    return value
  }
}
