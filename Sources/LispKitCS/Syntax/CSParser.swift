//
//  CSParser.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import LispKit

///
/// `CSParser` implements the syntax of LispKit CS (Part 2 of `Grammar.bnf`). It parses
/// statements by recursive descent and operators by precedence climbing; parenthesized
/// lists and calls are parsed with cover grammars and reinterpreted when `=>`, `:=` or `=`
/// follows [P1, P2]. Syntax errors are collected as diagnostics; after an error, the parser
/// skips to the end of the statement and continues [P5].
///
public final class CSParser {

  /// Thrown to abandon the current statement after an error has been reported.
  private struct Abort: Error {}

  /// An open bracket: line breaks only separate statements in `{ }` and at the top level
  /// [L11, N1], and not inside unfinished constructs [N2].
  private struct Frame {
    let isBrace: Bool
    var unfinished: Int = 0
  }

  /// The tokens of the source code; the last token is always `eof`
  public private(set) var tokens: [CSToken]
  /// The indices of the identifier tokens that the parser used as contextual keywords,
  /// e.g. `from` in a for loop or `as` in a pattern
  public private(set) var contextualKeywords: Set<Int> = []
  private var index: Int = 0
  private var frames: [Frame] = []
  private let symbols: SymbolTable
  private let scanner: CSScanner
  public let diagnostics: CSDiagnostics
  /// Constructors of datatypes defined so far (for warnings about `case Empty:`)
  private var constructors: Set<String> = []

  public init(source: String,
              symbols: SymbolTable,
              referencesEnabled: Bool = false,
              diagnostics: CSDiagnostics = CSDiagnostics()) {
    self.symbols = symbols
    self.diagnostics = diagnostics
    self.scanner = CSScanner(source: source,
                             symbols: symbols,
                             referencesEnabled: referencesEnabled,
                             diagnostics: diagnostics)
    self.tokens = self.scanner.scan()
  }

  // MARK: - Entry points

  /// Parses a program: a sequence of top-level items [D14].
  public func parseProgram() -> CSParseResult {
    self.index = 0
    self.frames = [Frame(isBrace: true)]
    let statements = self.parseStatements(topLevel: true) { _ in false }
    if self.current.kind != .eof && !self.diagnostics.limitReached {
      self.error("unexpected \(self.current)")
    }
    return CSParseResult(statements: statements, diagnostics: self.diagnostics.all)
  }

  /// Parses a single expression, e.g. a spreadsheet cell formula.
  public func parseFormula() -> (CSExpr?, [CSDiagnostic]) {
    self.index = 0
    self.frames = [Frame(isBrace: false)]
    do {
      let expr = try self.parseExpression()
      if self.current.kind != .eof {
        self.error("unexpected \(self.current) after the end of the formula")
      }
      return (expr, self.diagnostics.all)
    } catch {
      return (nil, self.diagnostics.all)
    }
  }

  // MARK: - Tokens

  private var current: CSToken {
    return self.tokens[self.index]
  }

  private func peek(_ n: Int = 1) -> CSToken {
    return self.tokens[min(self.index + n, self.tokens.count - 1)]
  }

  /// The comments of the source code, in order
  public var comments: [CSComment] {
    return self.scanner.comments
  }

  /// Consumes the current token, an identifier used as a contextual keyword.
  @discardableResult private func advanceContextual() -> CSToken {
    self.contextualKeywords.insert(self.index)
    return self.advance()
  }

  @discardableResult private func advance() -> CSToken {
    let token = self.tokens[self.index]
    if self.index < self.tokens.count - 1 {
      self.index += 1
    }
    return token
  }

  /// True if the line break before the current token separates statements [L11].
  private var separatesHere: Bool {
    guard self.current.newlineBefore, let frame = self.frames.last else {
      return false
    }
    return frame.isBrace && frame.unfinished == 0
  }

  /// Parses `body` as part of an unfinished construct, in which line breaks never
  /// separate statements [N2].
  private func unfinished<T>(_ body: () throws -> T) rethrows -> T {
    let i = self.frames.count - 1
    self.frames[i].unfinished += 1
    defer {
      if i < self.frames.count {
        self.frames[i].unfinished -= 1
      }
    }
    return try body()
  }

  private func open(_ isBrace: Bool) {
    self.frames.append(Frame(isBrace: isBrace))
  }

  private func close() {
    if self.frames.count > 1 {
      self.frames.removeLast()
    }
  }

  // MARK: - Diagnostics

  private func error(_ message: String, at token: CSToken? = nil) {
    let token = token ?? self.current
    self.diagnostics.error(message, at: token.pos, to: token.end,
                           atEndOfInput: token.kind == .eof)
  }

  private func error(_ message: String, at pos: CSPosition) {
    self.diagnostics.error(message, at: pos)
  }

  private func warning(_ message: String, at pos: CSPosition) {
    self.diagnostics.warning(message, at: pos)
  }

  /// Reports an error at the current token and abandons the statement.
  private func fail(_ message: String) -> Abort {
    if self.current.kind == .error {
      // The scanner has already reported this token
      return Abort()
    }
    self.error(message)
    return Abort()
  }

  private func expected(_ what: String) -> Abort {
    if self.current.kind == .eof {
      return self.fail("expected \(what), but reached the end of the input")
    }
    return self.fail("expected \(what), found \(self.current)")
  }

  private func expectPunct(_ str: String) throws {
    guard self.current.isPunct(str) else {
      throw self.expected("`\(str)`")
    }
    self.advance()
  }

  private func expectKeyword(_ str: String) throws {
    guard self.current.isKeyword(str) else {
      if self.current.isPunct("=") && (str == "then" || str == "do") {
        throw self.fail("an assignment cannot be used as a condition; use `==` to compare")
      }
      throw self.expected("`\(str)`")
    }
    self.advance()
  }

  private func expectIdent(_ what: String = "an identifier") throws -> CSName {
    guard self.current.kind == .ident else {
      throw self.expected(what)
    }
    let token = self.advance()
    return CSName(token.text, token.pos)
  }

  /// Consumes a closing bracket and closes its frame.
  private func closeBracket(_ str: String) throws {
    guard self.current.isPunct(str) else {
      throw self.expected("`\(str)`")
    }
    self.advance()
    self.close()
  }

  /// Checks rule W1 for the binary operator `token`.
  private func checkW1(_ token: CSToken) {
    if !token.spaceBefore || !token.spaceAfter {
      self.error("binary operator `\(token.lexeme)` must be surrounded by spaces", at: token)
    }
  }

  // MARK: - Error recovery [P5]

  /// Skips tokens up to the end of the current statement. `open` is the number of brackets
  /// that were opened within the statement and are still open.
  private func synchronize(open: Int) {
    var depth = open
    while self.current.kind != .eof {
      let token = self.current
      if depth == 0 && (token.isPunct(";") || (token.newlineBefore && self.separatesHere)) {
        return
      }
      if token.kind == .punct {
        switch token.text {
          case "(", "[", "{", "#[", "#u8[", "#table[":
            depth += 1
          case ")", "]", "}":
            if depth == 0 {
              return
            }
            depth -= 1
          default:
            break
        }
      }
      self.advance()
    }
  }

  // MARK: - Statements and bodies

  private static let closers: Set<String> = [")", "]", "}"]

  /// Parses a sequence of statements separated by `;` or line breaks [L11], up to a token
  /// for which `isEnd` is true (not consumed) or the end of the input.
  private func parseStatements(topLevel: Bool,
                               isEnd: (CSToken) -> Bool) -> [CSStatement] {
    var statements: [CSStatement] = []
    var afterLineBreak = false
    while !self.diagnostics.limitReached {
      while self.current.isPunct(";") {
        self.advance()
        afterLineBreak = false
      }
      let token = self.current
      if token.kind == .eof || isEnd(token) {
        break
      }
      // N4: a line starting with `-` or `+` after a complete statement
      if afterLineBreak && !statements.isEmpty && (token.isPunct("-") || token.isPunct("+")) {
        self.error("a line starting with `\(token.lexeme)` after a complete statement is " +
                   "ambiguous; write `\(token.lexeme) x` to continue the previous line, or " +
                   "`(\(token.lexeme)x)` or a `;` at the end of the previous line to start " +
                   "a new statement", at: token)
      }
      let depth = self.frames.count
      let start = self.index
      do {
        statements.append(try self.parseStatement(topLevel: topLevel))
      } catch {
        let open = max(0, self.frames.count - depth)
        if self.frames.count > depth {
          self.frames.removeLast(self.frames.count - depth)
        }
        // A statement that fails at its first token skips that token before synchronizing;
        // otherwise, a token that starts a line (e.g. a stray `case`) would be taken as the
        // end of the statement and the rest of its line would be reported a second time.
        if self.index == start && !isEnd(self.current) && self.current.kind != .eof {
          self.advance()
        }
        self.synchronize(open: open)
        statements.append(.expression(.error(token.pos)))
        if !isEnd(self.current) && self.current.kind != .eof &&
           self.current.kind == .punct && CSParser.closers.contains(self.current.text) {
          // Make progress on an unexpected closing bracket, which was already reported
          self.advance()
        }
      }
      // Separator
      if self.current.isPunct(";") {
        afterLineBreak = false
        continue
      }
      if self.current.kind == .eof || isEnd(self.current) {
        break
      }
      if self.current.newlineBefore && self.separatesHere {
        afterLineBreak = true
        continue
      }
      if self.current.kind == .punct && CSParser.closers.contains(self.current.text) {
        self.error("unexpected \(self.current)")
        self.advance()
      } else if self.current.kind != .error {
        self.error("expected `;` or a line break before \(self.current)")
        let depth = self.frames.count
        self.synchronize(open: max(0, self.frames.count - depth))
      } else {
        self.synchronize(open: 0)
      }
      afterLineBreak = false
    }
    return statements
  }

  private func parseStatement(topLevel: Bool) throws -> CSStatement {
    let token = self.current
    if token.isKeyword("import") {
      if !topLevel {
        self.error("`import` is only allowed at the top level")
      }
      return try self.parseImport()
    }
    if let definition = try self.parseKeywordDefinition() {
      return .definition(definition)
    }
    let expr = try self.parseExpression()
    if self.current.isPunct(":=") {
      return .definition(try self.parseDefinition(expr))
    }
    return .expression(expr)
  }

  /// Parses record, datatype and pattern definitions.
  private func parseKeywordDefinition() throws -> CSDefinition? {
    let token = self.current
    if token.isKeyword("record") {
      return try self.parseRecord()
    } else if token.isKeyword("datatype") {
      return try self.parseDatatype()
    } else if token.isIdent("pattern") && self.peek().kind == .ident &&
              self.peek(2).isPunct("(") {
      return try self.parsePatternDefinition()
    }
    return nil
  }

  /// Completes a definition whose left-hand side `lhs` has been parsed as an expression
  /// [P1]; the current token is `:=`.
  private func parseDefinition(_ lhs: CSExpr) throws -> CSDefinition {
    let assign = self.advance()
    self.checkW1(assign)
    switch lhs {
      case .ident(let name):
        return .variable(name, try self.parseExpression(), lhs.pos)
      case .call(.ident(let name), let args, let pos):
        let params = self.parameters(args)
        return .function(name, params, try self.parseExpression(), pos)
      case .call(let fun, _, _):
        self.error("invalid function name in definition", at: fun.pos)
        _ = try self.parseExpression()
        throw Abort()
      case .tuple(let elems, let pos):
        let vars = self.variables(elems)
        return .values(vars, try self.parseExpression(), pos)
      default:
        self.error("cannot define this expression; expected a name, a function header " +
                   "or a list of variables before `:=`", at: lhs.pos)
        _ = try self.parseExpression()
        throw Abort()
    }
  }

  /// Converts arguments into parameters [P1, D1].
  private func parameters(_ elems: [CSElement]) -> CSParameters {
    var params = CSParameters()
    var seen: Set<String> = []
    func add(_ name: CSName) {
      if seen.contains(name.name) && name.name != "_" {
        self.error("parameter `\(name.name)` occurs twice", at: name.pos)
      }
      seen.insert(name.name)
    }
    for (i, elem) in elems.enumerated() {
      switch (elem.expr, elem.spread) {
        case (.ident(let name), false):
          add(name)
          if !params.optional.isEmpty {
            self.error("required parameter `\(name.name)` follows an optional parameter",
                       at: name.pos)
          }
          params.required.append(name)
        case (.assign(.variable(let name), let value, _), false):
          add(name)
          params.optional.append((name, value))
        case (.ident(let name), true):
          add(name)
          if i != elems.count - 1 {
            self.error("only the last parameter can be a rest parameter", at: name.pos)
          }
          params.rest = name
        default:
          self.error("invalid parameter; expected an identifier, `x = default` or `rest...`",
                     at: elem.expr.pos)
      }
    }
    return params
  }

  /// Converts the elements of a parenthesized list into variables [F3].
  private func variables(_ elems: [CSElement]) -> CSVariables {
    var vars = CSVariables()
    var seen: Set<String> = []
    for (i, elem) in elems.enumerated() {
      switch (elem.expr, elem.spread) {
        case (.ident(let name), let spread):
          if seen.contains(name.name) && name.name != "_" {
            self.error("variable `\(name.name)` occurs twice", at: name.pos)
          }
          seen.insert(name.name)
          if spread {
            if i != elems.count - 1 {
              self.error("only the last variable can be a rest variable", at: name.pos)
            }
            vars.rest = name
          } else {
            vars.names.append(name)
          }
        case (.assign(.variable(_), _, let pos), _):
          self.error("multiple values cannot have default values", at: pos)
        default:
          self.error("invalid variable; expected an identifier or `rest...`",
                     at: elem.expr.pos)
      }
    }
    return vars
  }

  // MARK: - Imports [D14]

  private func parseImport() throws -> CSStatement {
    let pos = self.advance().pos
    var sets = [try self.parseImportSet()]
    while self.current.isPunct(",") {
      self.advance()
      if self.current.kind == .ident || self.current.isPunct("(") {
        sets.append(try self.parseImportSet())
      } else {
        break
      }
    }
    return .importDecl(sets, pos)
  }

  private static let importModifiers: Set<String> = ["only", "except", "prefix", "rename"]

  private func parseImportSet() throws -> CSImportSet {
    let pos = self.current.pos
    if self.current.isPunct("(") {
      self.advance()
      self.open(false)
      var set = try self.parseImportSet()
      guard self.current.kind == .ident && CSParser.importModifiers.contains(self.current.text)
      else {
        throw self.expected("an import modifier (`only`, `except`, `prefix` or `rename`)")
      }
      while self.current.kind == .ident {
        let modifier = self.current
        guard CSParser.importModifiers.contains(modifier.text) else {
          throw self.fail("`\(modifier.text)` is not an import modifier")
        }
        self.advanceContextual()
        switch modifier.text {
          case "only", "except":
            let names = try self.parseImportNames()
            set = modifier.text == "only" ? .only(set, names, modifier.pos)
                                          : .except(set, names, modifier.pos)
          case "prefix":
            set = .prefix(set, try self.expectIdent("a prefix").name, modifier.pos)
          default:
            var renamings: [(String, String)] = []
            repeat {
              let from = try self.expectIdent()
              guard self.current.isIdent("as") else {
                throw self.expected("`as`")
              }
              self.advanceContextual()
              let to = try self.expectIdent()
              renamings.append((from.name, to.name))
            } while try self.importComma()
            set = .rename(set, renamings, modifier.pos)
        }
      }
      try self.closeBracket(")")
      return set
    }
    var parts: [Expr] = [try self.parseLibraryNamePart()]
    while self.current.isPunct(".") {
      self.advance()
      parts.append(try self.parseLibraryNamePart())
    }
    return .library(parts, pos)
  }

  /// Parses the names of an `only` or `except` modifier.
  private func parseImportNames() throws -> [String] {
    var names: [String] = []
    repeat {
      names.append(try self.expectIdent().name)
    } while try self.importComma()
    return names
  }

  /// Consumes a comma between names of an import modifier; returns false at the end of
  /// the list. A trailing comma is only allowed directly before `)`.
  private func importComma() throws -> Bool {
    guard self.current.isPunct(",") else {
      return false
    }
    self.advance()
    return !self.current.isPunct(")")
  }

  private func parseLibraryNamePart() throws -> Expr {
    let token = self.current
    switch token.kind {
      case .ident, .keyword:
        // Keywords are valid parts, e.g. `lispkit.datatype`
        self.advance()
        return .symbol(self.symbols.intern(token.text))
      case .number:
        self.advance()
        return token.value!
      default:
        throw self.expected("a library name")
    }
  }

  // MARK: - Records, datatypes and patterns [F4, F10]

  private func parseRecord() throws -> CSDefinition {
    let pos = self.advance().pos
    let name = try self.expectIdent("a record name")
    try self.expectPunct("(")
    self.open(false)
    var fields: [CSField] = []
    var seen: Set<String> = []
    while !self.current.isPunct(")") {
      var mutable = false
      if self.current.isIdent("mutable") && self.peek().kind == .ident {
        self.advanceContextual()
        mutable = true
      }
      let field = try self.expectIdent("a field name")
      if seen.contains(field.name) {
        self.error("field `\(field.name)` occurs twice", at: field.pos)
      }
      seen.insert(field.name)
      fields.append(CSField(name: field, mutable: mutable))
      guard self.current.isPunct(",") else {
        break
      }
      self.advance()
    }
    try self.closeBracket(")")
    var parent: CSName? = nil
    if self.current.isKeyword("extends") {
      self.advance()
      parent = try self.expectIdent("a record type")
    }
    return .record(name, fields, parent, pos)
  }

  private func parseDatatype() throws -> CSDefinition {
    let pos = self.advance().pos
    let name = try self.expectIdent("a datatype name")
    try self.expectPunct("{")
    self.open(true)
    var variants: [CSVariant] = []
    var variantNames: Set<String> = []
    while self.current.isPunct(";") {
      self.advance()
    }
    while self.current.isKeyword("case") {
      self.advance()
      let (vname, params) = try self.unfinished { () throws -> (CSName, [CSName]) in
        let vname = try self.expectIdent("a variant name")
        try self.expectPunct("(")
        self.open(false)
        let params = try self.parseIdentifiers(")")
        try self.closeBracket(")")
        return (vname, params)
      }
      var invariant: CSExpr? = nil
      if self.current.isIdent("where") {
        self.advanceContextual()
        invariant = try self.parseDisjunction()
      }
      if !variantNames.insert(vname.name).inserted {
        self.error("variant `\(vname.name)` is defined twice", at: vname.pos)
      }
      variants.append(CSVariant(name: vname, params: params, invariant: invariant))
      self.constructors.insert(vname.name)
      while self.current.isPunct(";") {
        self.advance()
      }
    }
    if variants.isEmpty {
      self.error("a datatype needs at least one variant `case Name(...)`")
    }
    try self.closeBracket("}")
    return .datatype(name, variants, pos)
  }

  private func parsePatternDefinition() throws -> CSDefinition {
    let pos = self.advanceContextual().pos
    let name = try self.expectIdent()
    try self.expectPunct("(")
    self.open(false)
    let params = try self.parseIdentifiers(")")
    try self.closeBracket(")")
    let assign = self.current
    try self.expectPunct(":=")
    self.checkW1(assign)
    let pattern = try self.parseSimplePattern()
    guard case .variant(_, _, _) = pattern else {
      self.error("the right-hand side of a pattern definition must be a variant pattern",
                 at: pattern.pos)
      throw Abort()
    }
    self.checkDistinct(pattern.variableNames) { "pattern variable `\($0)` occurs twice" }
    return .pattern(name, params, pattern, pos)
  }

  /// Reports every repeated occurrence of a name in `names`, ignoring the wildcard `_`.
  private func checkDistinct(_ names: [CSName], _ message: (String) -> String) {
    var seen: Set<String> = []
    for name in names where name.name != "_" {
      if !seen.insert(name.name).inserted {
        self.error(message(name.name), at: name.pos)
      }
    }
  }

  /// Parses `Identifiers?` up to the closing bracket `end` (not consumed).
  private func parseIdentifiers(_ end: String) throws -> [CSName] {
    var names: [CSName] = []
    var seen: Set<String> = []
    while !self.current.isPunct(end) {
      let name = try self.expectIdent()
      if seen.contains(name.name) {
        self.error("`\(name.name)` occurs twice", at: name.pos)
      }
      seen.insert(name.name)
      names.append(name)
      guard self.current.isPunct(",") else {
        break
      }
      self.advance()
    }
    return names
  }

  // MARK: - Expressions [D2]

  private func parseExpression() throws -> CSExpr {
    let token = self.current
    if token.kind == .keyword {
      switch token.text {
        case "let":
          return try self.parseLet()
        case "if":
          return try self.parseIf()
        case "while":
          return try self.parseWhile()
        case "for":
          return try self.parseForLoop()
        case "try":
          return try self.parseTry()
        case "throw":
          self.advance()
          return .throwExpr(try self.parseExpression(), token.pos)
        default:
          break
      }
    }
    if token.isPunct("=>") {
      // `=> e` is a thunk
      self.advance()
      return .lambda(CSParameters(), try self.parseExpression(), token.pos)
    }
    let lhs = try self.parseDisjunction()
    let op = self.current
    if op.isPunct("=>") {
      self.advance()
      self.checkW1(op)
      let params = self.formals(lhs)
      return .lambda(params, try self.parseExpression(), lhs.pos)
    }
    if op.isPunct("=") && !(self.separatesHere && !op.spaceAfter) {
      self.advance()
      self.checkW1(op)
      let target = self.target(lhs)
      return .assign(target, try self.parseExpression(), lhs.pos)
    }
    return lhs
  }

  /// Converts the left-hand side of `=>` into parameters [P2, D1].
  private func formals(_ lhs: CSExpr) -> CSParameters {
    switch lhs {
      case .ident(let name):
        var params = CSParameters()
        params.required = [name]
        return params
      case .tuple(let elems, _):
        return self.parameters(elems)
      case .call(_, _, _):
        self.error("a call cannot be followed by `=>`; to define a function, use `:=`",
                   at: lhs.pos)
        return CSParameters()
      default:
        self.error("invalid lambda parameters; expected an identifier or a parenthesized " +
                   "parameter list", at: lhs.pos)
        return CSParameters()
    }
  }

  /// Converts the left-hand side of `=` into an assignment target [P1, D9].
  private func target(_ lhs: CSExpr) -> CSTarget {
    switch lhs {
      case .ident(let name):
        return .variable(name)
      case .index(let obj, let sel, let pos):
        return .index(obj, sel, pos)
      case .member(let obj, let name, let pos):
        return .member(obj, name, pos)
      case .tuple(let elems, let pos):
        return .values(self.variables(elems), pos)
      case .call(_, _, _):
        self.error("cannot assign to a call", at: lhs.pos)
      case .reference(_, _), .sheetReference(_, _, _):
        self.error("references are read-only and cannot be assigned", at: lhs.pos)
      default:
        self.error("invalid assignment target", at: lhs.pos)
    }
    return .variable(CSName("_", lhs.pos))
  }

  private func parseLet() throws -> CSExpr {
    let pos = self.advance().pos
    let definitions = try self.unfinished { () throws -> [CSDefinition] in
      var definitions: [CSDefinition] = []
      repeat {
        if let definition = try self.parseKeywordDefinition() {
          definitions.append(definition)
        } else {
          let lhs = try self.parseExpression()
          guard self.current.isPunct(":=") else {
            throw self.expected("`:=` in a `let` definition")
          }
          definitions.append(try self.parseDefinition(lhs))
        }
        guard self.current.isPunct(",") else {
          break
        }
        self.advance()
      } while true
      try self.expectKeyword("in")
      return definitions
    }
    return .letExpr(definitions, try self.parseExpression(), pos)
  }

  private func parseIf() throws -> CSExpr {
    let pos = self.advance().pos
    let cond = try self.unfinished { () throws -> CSExpr in
      let cond = try self.parseDisjunction()
      try self.expectKeyword("then")
      return cond
    }
    let thenExpr = try self.parseExpression()
    var elseExpr: CSExpr? = nil
    if self.current.isKeyword("else") {
      self.advance()
      elseExpr = try self.parseExpression()
    }
    return .ifExpr(cond, thenExpr, elseExpr, pos)
  }

  private func parseWhile() throws -> CSExpr {
    let pos = self.advance().pos
    let (cond, brk) = try self.unfinished { () throws -> (CSExpr, CSName?) in
      let cond = try self.parseDisjunction()
      let brk = try self.parseUnless()
      try self.expectKeyword("do")
      return (cond, brk)
    }
    return .whileLoop(cond, brk, try self.parseExpression(), pos)
  }

  private func parseUnless() throws -> CSName? {
    guard self.current.isKeyword("unless") else {
      return nil
    }
    self.advance()
    return try self.expectIdent("the name of a break procedure")
  }

  private func parseForLoop() throws -> CSExpr {
    let pos = self.current.pos
    let (header, brk) = try self.unfinished { () throws -> (CSForHeader, CSName?) in
      let header = try self.parseForHeader()
      let brk = try self.parseUnless()
      try self.expectKeyword("do")
      return (header, brk)
    }
    return .forLoop(header, brk, try self.parseExpression(), pos)
  }

  /// Parses a for header [F2]; the current token is `for`.
  private func parseForHeader() throws -> CSForHeader {
    let pos = self.advance().pos
    var clauses = [try self.parseForClause()]
    while self.current.isPunct(",") {
      self.advance()
      clauses.append(try self.parseForClause())
    }
    self.checkDistinct(clauses.flatMap { clause -> [CSName] in
      switch clause {
        case .collection(.single(let name), _, _), .numeric(let name, _, _, _, _, _),
             .step(let name, _, _, _):
          return [name]
        case .collection(.pair(let first, let second), _, _):
          return [first, second]
      }
    }) { "loop variable `\($0)` occurs twice" }
    var header = CSForHeader(clauses: clauses, test: nil, filter: nil, pos: pos)
    if self.current.isKeyword("while") {
      self.advance()
      header.test = (true, try self.parseDisjunction())
    } else if self.current.isIdent("until") {
      self.advanceContextual()
      header.test = (false, try self.parseDisjunction())
    }
    if self.current.isKeyword("if") {
      self.advance()
      header.filter = try self.parseDisjunction()
    }
    return header
  }

  private func parseForClause() throws -> CSForClause {
    let pos = self.current.pos
    if self.current.isPunct("(") {
      self.advance()
      self.open(false)
      let first = try self.expectIdent()
      try self.expectPunct(",")
      let second = try self.expectIdent()
      try self.closeBracket(")")
      try self.expectIn()
      return .collection(.pair(first, second), try self.parseDisjunction(), pos)
    }
    let name = try self.expectIdent("a loop variable")
    let token = self.current
    if token.isKeyword("in") {
      try self.expectIn()
      return .collection(.single(name), try self.parseDisjunction(), pos)
    } else if token.isIdent("from") {
      self.advanceContextual()
      let start = try self.parseDisjunction()
      var kind: CSForBound? = nil
      var bound: CSExpr? = nil
      if self.current.kind == .ident, let k = CSForBound(rawValue: self.current.text) {
        self.advanceContextual()
        kind = k
        bound = try self.parseDisjunction()
      }
      var step: CSExpr? = nil
      if self.current.isIdent("by") {
        self.advanceContextual()
        step = try self.parseDisjunction()
      }
      return .numeric(name, start, kind, bound, step, pos)
    } else if token.isPunct("=") {
      self.advance()
      self.checkW1(token)
      let initial = try self.parseDisjunction()
      try self.expectKeyword("then")
      return .step(name, initial, try self.parseDisjunction(), pos)
    }
    throw self.expected("`in`, `from` or `=` in a for clause")
  }

  private func expectIn() throws {
    let token = self.current
    try self.expectKeyword("in")
    self.checkW1(token)
  }

  private func parseTry() throws -> CSExpr {
    let pos = self.advance().pos
    let body = try self.unfinished { try self.parseExpression() }
    var catches: [CSCatch] = []
    while self.current.isKeyword("catch") {
      self.advance()
      let (variable, condition) = try self.unfinished { () throws -> (CSName, CSExpr?) in
        let variable = try self.expectIdent("a variable for the caught object")
        var condition: CSExpr? = nil
        if self.current.isKeyword("if") {
          self.advance()
          condition = try self.parseDisjunction()
        }
        let arrow = self.current
        try self.expectPunct("=>")
        self.checkW1(arrow)
        return (variable, condition)
      }
      catches.append(CSCatch(variable: variable, condition: condition,
                             handler: try self.parseExpression()))
    }
    var finally: CSExpr? = nil
    if self.current.isKeyword("finally") {
      self.advance()
      finally = try self.parseExpression()
    }
    if catches.isEmpty && finally == nil {
      throw self.expected("`catch` or `finally`")
    }
    return .tryExpr(body, catches, finally, pos)
  }

  // MARK: - Operators [D3-D6]

  /// Returns the current token if it is a binary operator for which `isOp` holds and that
  /// continues the current expression [W1, N3]; consumes it.
  private func binaryOperator(_ isOp: (CSToken) -> Bool) -> CSToken? {
    let token = self.current
    guard isOp(token) else {
      return nil
    }
    if self.separatesHere && !token.spaceAfter {
      // A line starting with e.g. `-b` starts a new statement [N3, N4]
      return nil
    }
    self.advance()
    self.checkW1(token)
    return token
  }

  private func parseDisjunction() throws -> CSExpr {
    var lhs = try self.parseConjunction()
    while let op = self.binaryOperator({ $0.isPunct("||") || $0.isKeyword("or") }) {
      lhs = .binary("or", lhs, try self.parseConjunction(), op.pos)
    }
    return lhs
  }

  private func parseConjunction() throws -> CSExpr {
    var lhs = try self.parseNegation()
    while let op = self.binaryOperator({ $0.isPunct("&&") || $0.isKeyword("and") }) {
      lhs = .binary("and", lhs, try self.parseNegation(), op.pos)
    }
    return lhs
  }

  private func parseNegation() throws -> CSExpr {
    if self.current.isKeyword("not") {
      let pos = self.advance().pos
      return .unary("not", try self.parseNegation(), pos)
    }
    return try self.parseEquality()
  }

  private func parseEquality() throws -> CSExpr {
    let lhs = try self.parseComparison()
    guard let op = self.binaryOperator({ $0.isPunct("==") || $0.isPunct("!=") }) else {
      return lhs
    }
    let result = CSExpr.binary(op.text, lhs, try self.parseComparison(), op.pos)
    if self.current.isPunct("==") || self.current.isPunct("!=") {
      self.error("`==` and `!=` cannot be chained; use parentheses or `&&`")
      while self.binaryOperator({ $0.isPunct("==") || $0.isPunct("!=") }) != nil {
        _ = try self.parseComparison()
      }
    }
    return result
  }

  private static let comparisonOperators: Set<String> = ["<", "<=", ">", ">="]

  private func parseComparison() throws -> CSExpr {
    let first = try self.parseDefault()
    var operands = [first]
    var ops: [String] = []
    while let op = self.binaryOperator({ $0.kind == .punct &&
                                         CSParser.comparisonOperators.contains($0.text) }) {
      ops.append(op.text)
      operands.append(try self.parseDefault())
    }
    return ops.isEmpty ? first : .comparison(operands, ops, first.pos)
  }

  /// `a ?? b`: the value of `a`, or of `b` if `a` is void; right-associative
  private func parseDefault() throws -> CSExpr {
    let lhs = try self.parseCons()
    if let op = self.binaryOperator({ $0.isPunct("??") }) {
      return .binary("??", lhs, try self.parseDefault(), op.pos)
    }
    return lhs
  }

  private func parseCons() throws -> CSExpr {
    let lhs = try self.parseConcatenation()
    if let op = self.binaryOperator({ $0.isPunct("::") }) {
      return .binary("::", lhs, try self.parseCons(), op.pos)
    }
    return lhs
  }

  private func parseConcatenation() throws -> CSExpr {
    var lhs = try self.parseSum()
    while let op = self.binaryOperator({ $0.isPunct("&") }) {
      lhs = .binary("&", lhs, try self.parseSum(), op.pos)
    }
    return lhs
  }

  private func parseSum() throws -> CSExpr {
    var lhs = try self.parseProduct()
    while let op = self.binaryOperator({ $0.isPunct("+") || $0.isPunct("-") }) {
      lhs = .binary(op.text, lhs, try self.parseProduct(), op.pos)
    }
    return lhs
  }

  private func parseProduct() throws -> CSExpr {
    var lhs = try self.parseUnary()
    while let op = self.binaryOperator({ $0.isPunct("*") || $0.isPunct("/") ||
                                         $0.isPunct("%") || $0.isKeyword("mod") ||
                                         $0.isKeyword("rem") }) {
      lhs = .binary(op.text, lhs, try self.parseUnary(), op.pos)
    }
    return lhs
  }

  private func parseUnary() throws -> CSExpr {
    let token = self.current
    guard token.isPunct("-") || token.isPunct("+") || token.isPunct("!") else {
      return try self.parsePower()
    }
    self.advance()
    // Fold a sign into a numeric literal, unless a power or suffix follows [D4]
    if token.text != "!" && self.current.kind == .number {
      let next = self.peek()
      let continues = next.isPunct("^") || next.isPunct("**") ||
                      ((next.isPunct("(") || next.isPunct("[") || next.isPunct(".")) &&
                       !next.spaceBefore)
      if !continues {
        let number = self.advance()
        if token.text == "+" {
          return .literal(number.value!, token.pos)
        } else if let value = self.scanner.negatedNumber(number.lexeme) {
          return .literal(value, token.pos)
        }
        return .unary("-", .literal(number.value!, number.pos), token.pos)
      }
    }
    return .unary(token.text, try self.parseUnary(), token.pos)
  }

  private func parsePower() throws -> CSExpr {
    let base = try self.parsePostfix()
    if let op = self.binaryOperator({ $0.isPunct("^") || $0.isPunct("**") }) {
      return .binary("^", base, try self.parseUnary(), op.pos)
    }
    return base
  }

  // MARK: - Postfix expressions [D9, F4, F5]

  private func parsePostfix() throws -> CSExpr {
    var expr = try self.parsePrimary()
    while true {
      let token = self.current
      if token.isPunct("(") && !self.separatesHere {
        expr = try self.parseCall(expr)
      } else if token.isPunct("[") && !self.separatesHere {
        self.advance()
        self.open(false)
        let selector = try self.parseExpression()
        try self.closeBracket("]")
        expr = .index(expr, selector, token.pos)
      } else if token.isPunct(".") {
        // W2: no space before `.` except a line break; no space after
        if token.spaceBefore && !token.newlineBefore {
          self.error("no space is allowed before the member access `.`", at: token)
        }
        if token.spaceAfter {
          self.error("no space is allowed after the member access `.`", at: token)
        }
        self.advance()
        let member = self.current
        if member.kind == .ident {
          self.advance()
          expr = .member(expr, CSName(member.text, member.pos), token.pos)
        } else if member.kind == .reference, let ref = member.reference {
          self.advance()
          expr = .sheetReference(expr, ref, token.pos)
        } else {
          throw self.expected("a member name after `.`")
        }
      } else {
        return expr
      }
    }
  }

  private func parseCall(_ fun: CSExpr) throws -> CSExpr {
    let pos = self.advance().pos
    self.open(false)
    var args: [CSElement] = []
    if !self.current.isPunct(")") {
      let first = try self.parseElement()
      if self.current.isKeyword("for") {
        // Generator argument [F7]
        if first.spread {
          self.error("the element of a generator argument cannot be spread", at: first.expr.pos)
        }
        var headers: [CSForHeader] = []
        while self.current.isKeyword("for") {
          headers.append(try self.parseForHeader())
        }
        if self.current.isPunct(",") {
          self.error("a generator argument must be the only argument; write the " +
                     "comprehension in brackets: `f([x for x in xs], y)`")
          while !self.current.isPunct(")") && self.current.kind != .eof {
            self.advance()
          }
        }
        try self.closeBracket(")")
        return .generatorCall(fun, first, headers, pos)
      }
      args.append(first)
      while self.current.isPunct(",") {
        self.advance()
        if self.current.isPunct(")") {
          break
        }
        args.append(try self.parseElement())
      }
    }
    try self.closeBracket(")")
    // Assignments in argument lists are only valid in function headers [P1]
    if !self.current.isPunct(":=") {
      for arg in args {
        if case .assign(.variable(let name), _, let p) = arg.expr {
          self.error("`\(name.name) = ...` is not allowed as an argument; there are no " +
                     "keyword arguments; write `((\(name.name) = ...))` to pass the value " +
                     "of an assignment", at: p)
        }
      }
    }
    return .call(fun, args, pos)
  }

  /// Parses an argument or element: `Expression` or `Expression '...'`.
  private func parseElement() throws -> CSElement {
    let expr = try self.parseExpression()
    if self.current.isPunct("...") {
      let token = self.advance()
      if token.spaceBefore {
        self.error("no space is allowed before `...`", at: token)
      }
      return CSElement(expr, spread: true)
    }
    return CSElement(expr)
  }

  // MARK: - Primary expressions

  private func parsePrimary() throws -> CSExpr {
    let token = self.current
    switch token.kind {
      case .number, .string, .char, .boolean:
        self.advance()
        return .literal(token.value!, token.pos)
      case .ident:
        self.advance()
        return .ident(CSName(token.text, token.pos))
      case .reference:
        self.advance()
        return .reference(token.reference!, token.pos)
      case .date:
        self.advance()
        return .date(token.date!, token.pos)
      case .quotedList:
        self.advance()
        return .quote(token.value!, token.pos)
      case .sexpr:
        self.advance()
        return .sexpr(token.value!, token.pos)
      case .keyword:
        switch token.text {
          case "true":
            self.advance()
            return .literal(.true, token.pos)
          case "false":
            self.advance()
            return .literal(.false, token.pos)
          case "self":
            self.advance()
            return .selfSheet(token.pos)
          case "switch":
            return try self.parseSwitch()
          case "match":
            return try self.parseMatch()
          case "if", "let", "while", "for", "try", "throw":
            self.error("`\(token.text)` must be parenthesized when used as an operand")
            return try self.parseExpression()
          case "not":
            self.error("`not` must be parenthesized when used as an operand")
            return try self.parseNegation()
          default:
            throw self.expected("an expression")
        }
      case .punct:
        switch token.text {
          case "(":
            return try self.parseParenthesized()
          case "{":
            return try self.parseBlock()
          case "[":
            return try self.parseBracket()
          case "#[":
            return try self.parseCollection(.vector)
          case "#u8[":
            return try self.parseCollection(.bytevector)
          case "#table[":
            return try self.parseTable()
          case "'":
            return try self.parseQuote()
          case "=>":
            self.error("a lambda must be parenthesized when used as an operand")
            return try self.parseExpression()
          default:
            throw self.expected("an expression")
        }
      case .error:
        self.advance()
        throw Abort()
      default:
        throw self.expected("an expression")
    }
  }

  private func parseQuote() throws -> CSExpr {
    let quote = self.advance()
    if quote.spaceAfter {
      self.error("no space is allowed after the quote `'`", at: quote)
    }
    let token = self.current
    switch token.kind {
      case .ident:
        self.advance()
        return .quote(.symbol(self.symbols.intern(token.text)), quote.pos)
      case .number, .string, .char, .boolean:
        self.advance()
        return .literal(token.value!, quote.pos)
      case .keyword where token.text == "true" || token.text == "false":
        self.advance()
        return .literal(token.text == "true" ? .true : .false, quote.pos)
      case .punct where token.text == "[" || token.text == "#[":
        return .quotedData(try self.parseDatum(), quote.pos)
      default:
        throw self.expected("a symbol, a literal, `[` or `#[` after `'`")
    }
  }

  /// Parses a datum of a quoted list or map literal [D11]: identifiers are symbols, and
  /// lists, maps and vectors contain data. `::` builds pairs, as in expressions.
  private func parseDatum() throws -> CSDatum {
    let head = try self.parseSimpleDatum()
    if self.current.isPunct("::") {
      self.checkW1(self.advance())
      return .pair(head, try self.parseDatum())
    }
    return head
  }

  private func parseSimpleDatum() throws -> CSDatum {
    let token = self.current
    switch token.kind {
      case .ident:
        self.advance()
        return .constant(.symbol(self.symbols.intern(token.text)))
      case .reference:
        // With references enabled, `A1` in data is the symbol `A1`
        self.advance()
        return .constant(.symbol(self.symbols.intern(token.lexeme)))
      case .number, .string, .char, .boolean:
        self.advance()
        return .constant(token.value!)
      case .keyword where token.text == "true" || token.text == "false":
        self.advance()
        return .constant(token.text == "true" ? .true : .false)
      case .quotedList:
        // A quote within quoted data is almost certainly a mistake [D11]
        self.error("quoted data cannot contain a quote; write the list as `[...]`", at: token)
        self.advance()
        return .constant(token.value!)
      case .punct:
        switch token.text {
          case "-", "+":
            self.advance()
            guard self.current.kind == .number, !token.spaceAfter else {
              throw self.expected("a number after `\(token.text)` in quoted data")
            }
            let number = self.advance()
            if token.text == "+" {
              return .constant(number.value!)
            }
            guard let value = self.scanner.negatedNumber(number.lexeme) else {
              throw self.expected("a number after `-` in quoted data")
            }
            return .constant(value)
          case "'":
            // A quote within quoted data is almost certainly a mistake [D11]
            self.advance()
            let next = self.current
            if next.kind == .ident || next.kind == .reference {
              self.error("`\(next.lexeme)` is already a symbol in quoted data; remove the `'`",
                         at: token)
            } else {
              self.error("quoted data cannot contain a quote; remove the `'`", at: token)
            }
            return try self.parseSimpleDatum()
          case "[":
            self.advance()
            self.open(false)
            if self.current.isPunct("]") {
              self.advance()
              self.close()
              return .list([])
            }
            if self.current.isPunct(":") && self.peek().isPunct("]") {
              self.advance()
              self.advance()
              self.close()
              return .map([])
            }
            let first = try self.parseDatum()
            if self.current.isPunct(":") {
              self.advance()
              var entries = [(first, try self.parseDatum())]
              while self.current.isPunct(",") {
                self.advance()
                if self.current.isPunct("]") {
                  break
                }
                let key = try self.parseDatum()
                try self.expectPunct(":")
                entries.append((key, try self.parseDatum()))
              }
              try self.closeBracket("]")
              return .map(entries)
            }
            return .list(try self.parseData(first, end: "]"))
          case "(":
            self.advance()
            self.open(false)
            let datum = try self.parseDatum()
            try self.closeBracket(")")
            return datum
          case "#[":
            self.advance()
            self.open(false)
            if self.current.isPunct("]") {
              self.advance()
              self.close()
              return .vector([])
            }
            let first = try self.parseDatum()
            return .vector(try self.parseData(first, end: "]"))
          default:
            break
        }
      default:
        break
    }
    throw self.expected("a symbol, a literal, a list, a map or a vector in quoted data")
  }

  /// Parses the remaining data of a list or vector after `first`, and its closing bracket.
  private func parseData(_ first: CSDatum, end: String) throws -> [CSDatum] {
    var data = [first]
    while self.current.isPunct(",") {
      self.advance()
      if self.current.isPunct(end) {
        break
      }
      data.append(try self.parseDatum())
    }
    try self.closeBracket(end)
    return data
  }

  /// Parses `'(' Arguments? ')'` and decides between grouping, multiple values, lambda
  /// parameters and definition patterns [P2].
  private func parseParenthesized() throws -> CSExpr {
    let pos = self.advance().pos
    self.open(false)
    var elems: [CSElement] = []
    if !self.current.isPunct(")") {
      repeat {
        let elem = try self.parseElement()
        if self.current.isKeyword("for") {
          self.error("a comprehension must be written in brackets: `[x for x in xs]`")
          while self.current.isKeyword("for") {
            _ = try self.parseForHeader()
          }
        }
        elems.append(elem)
        guard self.current.isPunct(",") else {
          break
        }
        self.advance()
      } while !self.current.isPunct(")")
    }
    try self.closeBracket(")")
    let next = self.current
    if next.isPunct("=>") || next.isPunct(":=") || next.isPunct("=") {
      return .tuple(elems, pos)
    }
    if elems.isEmpty {
      self.error("`()` must be followed by `=>`, `:=` or `=`", at: pos)
      return .tuple([], pos)
    }
    if elems.count == 1 && !elems[0].spread {
      return .group(elems[0].expr, pos)
    }
    for elem in elems {
      if case .assign(.variable(_), _, let p) = elem.expr {
        self.error("default values are only allowed in parameter lists followed by `=>`",
                   at: p)
      }
    }
    return .tuple(elems, pos)
  }

  private func parseBlock() throws -> CSExpr {
    let pos = self.advance().pos
    self.open(true)
    let statements = self.parseStatements(topLevel: false) { $0.isPunct("}") }
    try self.closeBracket("}")
    return .block(statements, pos)
  }

  /// Parses lists, maps and comprehensions starting with `[` [F7, D10].
  private func parseBracket() throws -> CSExpr {
    let pos = self.advance().pos
    self.open(false)
    if self.current.isPunct("]") {
      self.advance()
      self.close()
      return .list([], pos)
    }
    if self.current.isPunct(":") && self.peek().isPunct("]") {
      self.advance()
      self.advance()
      self.close()
      return .map([], pos)
    }
    let first = try self.parseElement()
    if self.current.isPunct(":") && !first.spread {
      return try self.parseMap(first.expr, pos)
    }
    if self.current.isKeyword("for") {
      let headers = try self.parseComprehensionHeaders(first)
      try self.closeBracket("]")
      return .comprehension(.list, first, headers, pos)
    }
    let elems = try self.parseElements(first, end: "]")
    try self.closeBracket("]")
    return .list(elems, pos)
  }

  private func parseCollection(_ kind: CSCollectionKind) throws -> CSExpr {
    let pos = self.advance().pos
    self.open(false)
    if self.current.isPunct("]") {
      self.advance()
      self.close()
      return kind == .vector ? .vector([], pos) : .bytevector([], pos)
    }
    let first = try self.parseElement()
    if self.current.isKeyword("for") {
      let headers = try self.parseComprehensionHeaders(first)
      try self.closeBracket("]")
      return .comprehension(kind, first, headers, pos)
    }
    let elems = try self.parseElements(first, end: "]")
    try self.closeBracket("]")
    return kind == .vector ? .vector(elems, pos) : .bytevector(elems, pos)
  }

  /// Parses the remaining elements after `first`, up to `end` (not consumed).
  private func parseElements(_ first: CSElement, end: String) throws -> [CSElement] {
    var elems = [first]
    self.checkElement(first)
    while self.current.isPunct(",") {
      self.advance()
      if self.current.isPunct(end) {
        break
      }
      let elem = try self.parseElement()
      self.checkElement(elem)
      elems.append(elem)
    }
    return elems
  }

  private func checkElement(_ elem: CSElement) {
    if case .forLoop(_, _, _, let p) = elem.expr {
      self.error("a for loop is not a collection element; use a comprehension such as " +
                 "`[f(x) for x in xs]`", at: p)
    }
  }

  private func parseComprehensionHeaders(_ element: CSElement) throws -> [CSForHeader] {
    self.checkElement(element)
    var headers: [CSForHeader] = []
    while self.current.isKeyword("for") {
      headers.append(try self.parseForHeader())
    }
    return headers
  }

  /// Parses a map or map comprehension after its first key [D10]. Keys are expressions;
  /// symbol keys are quoted: `['width: 3]`.
  private func parseMap(_ key: CSExpr, _ pos: CSPosition) throws -> CSExpr {
    try self.expectPunct(":")
    let value = try self.parseExpression()
    if self.current.isKeyword("for") {
      var headers: [CSForHeader] = []
      while self.current.isKeyword("for") {
        headers.append(try self.parseForHeader())
      }
      try self.closeBracket("]")
      return .mapComprehension(key, value, headers, pos)
    }
    var entries = [(key, value)]
    while self.current.isPunct(",") {
      self.advance()
      if self.current.isPunct("]") {
        break
      }
      let key = try self.parseExpression()
      try self.expectPunct(":")
      entries.append((key, try self.parseExpression()))
    }
    try self.closeBracket("]")
    return .map(entries, pos)
  }

  /// The column types of tables [F11]
  static let columnTypes = ["integer", "double", "boolean", "string", "date", "data", "array",
                            "object"]

  /// Parses a table literal [F11].
  private func parseTable() throws -> CSExpr {
    let pos = self.advance().pos
    self.open(false)
    var columns: [CSColumnSpec] = []
    repeat {
      let token = self.current
      var name: String
      if token.kind == .ident {
        name = token.text
      } else if token.kind == .string, case .string(let str) = token.value! {
        name = str as String
      } else {
        throw self.expected("a column name")
      }
      self.advance()
      var type: CSName? = nil
      if self.current.isPunct(":") {
        self.advance()
        let ident = try self.expectIdent("a column type")
        if !CSParser.columnTypes.contains(ident.name) {
          self.error("unknown column type \(ident.name); the column types are " +
                     CSParser.columnTypes.joined(separator: ", "), at: ident.pos)
        }
        type = ident
      }
      if columns.contains(where: { $0.name == name }) {
        self.error("duplicate column name \(name)", at: token.pos)
      }
      columns.append(CSColumnSpec(name: name, type: type, pos: token.pos))
      guard self.current.isPunct(",") else {
        break
      }
      self.advance()
    } while !self.current.isPunct(";") && !self.current.isPunct("]")
    var rows: CSTableRows? = nil
    if self.current.isPunct(";") {
      self.advance()
      if !self.current.isPunct("]") {
        let first = try self.parseElement()
        if self.current.isKeyword("for") {
          rows = .comprehension(first, try self.parseComprehensionHeaders(first))
        } else {
          var all = [try self.parseElements(first, end: ";")]
          while self.current.isPunct(";") {
            self.advance()
            if self.current.isPunct("]") {
              break
            }
            all.append(try self.parseElements(try self.parseElement(), end: ";"))
          }
          for row in all where row.count != columns.count && !row.contains(where: { $0.spread }) {
            self.error("a table row has \(row.count) values, but there are " +
                       "\(columns.count) columns", at: row[0].expr.pos)
          }
          rows = .rows(all)
        }
      }
    }
    try self.closeBracket("]")
    return .table(columns, rows, pos)
  }

  // MARK: - Switch and match [D7, F10]

  private func parseSwitch() throws -> CSExpr {
    let pos = self.advance().pos
    let subject = try self.unfinished { try self.parseDisjunction() }
    try self.expectPunct("{")
    self.open(true)
    var cases: [CSSwitchCase] = []
    var defaultBody: [CSStatement]? = nil
    while self.current.isPunct(";") {
      self.advance()
    }
    while self.current.isKeyword("case") || self.current.isKeyword("default") {
      let token = self.advance()
      if defaultBody != nil {
        self.error("`default` must be the last case of a `switch`", at: token)
      }
      if token.text == "default" {
        try self.expectPunct(":")
        defaultBody = self.parseCaseBody()
        continue
      }
      let labels = try self.unfinished { () throws -> [CSExpr] in
        var labels: [CSExpr] = []
        repeat {
          labels.append(try self.parseExpression())
          guard self.current.isPunct(",") else {
            break
          }
          self.advance()
        } while !self.current.isPunct(":")
        try self.expectPunct(":")
        return labels
      }
      cases.append(CSSwitchCase(labels: labels, body: self.parseCaseBody(), pos: token.pos))
    }
    try self.closeBracket("}")
    return .switchExpr(subject, cases, defaultBody, pos)
  }

  private func parseCaseBody() -> [CSStatement] {
    return self.parseStatements(topLevel: false) {
      $0.isKeyword("case") || $0.isKeyword("default") || $0.isPunct("}")
    }
  }

  private func parseMatch() throws -> CSExpr {
    let pos = self.advance().pos
    let subject = try self.unfinished { try self.parseDisjunction() }
    try self.expectPunct("{")
    self.open(true)
    var cases: [CSMatchCase] = []
    var defaultBody: [CSStatement]? = nil
    while self.current.isPunct(";") {
      self.advance()
    }
    while self.current.isKeyword("case") || self.current.isKeyword("default") {
      let token = self.advance()
      if defaultBody != nil {
        self.error("`default` must be the last case of a `match`", at: token)
      }
      if token.text == "default" {
        try self.expectPunct(":")
        defaultBody = self.parseCaseBody()
        continue
      }
      let (patterns, guardExpr) = try self.unfinished { () throws -> ([CSPattern], CSExpr?) in
        var patterns = [try self.parsePattern()]
        while self.current.isPunct(",") {
          self.advance()
          patterns.append(try self.parsePattern())
        }
        var guardExpr: CSExpr? = nil
        if self.current.isKeyword("if") {
          self.advance()
          guardExpr = try self.parseDisjunction()
        }
        try self.expectPunct(":")
        return (patterns, guardExpr)
      }
      for pattern in patterns {
        self.checkDistinct(pattern.variableNames) { "pattern variable `\($0)` occurs twice" }
      }
      if patterns.count > 1 {
        let vars = Set(patterns[0].variables)
        for p in patterns.dropFirst() where Set(p.variables) != vars {
          self.error("all alternatives of a case must bind the same variables", at: p.pos)
        }
      }
      cases.append(CSMatchCase(patterns: patterns, guardExpr: guardExpr,
                               body: self.parseCaseBody(), pos: token.pos))
    }
    if cases.isEmpty && defaultBody == nil {
      self.error("a `match` needs at least one case")
    }
    try self.closeBracket("}")
    return .matchExpr(subject, cases, defaultBody, pos)
  }

  // MARK: - Patterns [F10]

  private func parsePattern() throws -> CSPattern {
    let pattern = try self.parseConsPattern()
    if self.current.isIdent("as") {
      let pos = self.advanceContextual().pos
      return .binding(pattern, try self.expectIdent(), pos)
    }
    return pattern
  }

  private func parseConsPattern() throws -> CSPattern {
    let first = try self.parseSimplePattern()
    guard self.current.isPunct("::") else {
      return first
    }
    var patterns = [first]
    while self.current.isPunct("::") {
      let op = self.advance()
      self.checkW1(op)
      patterns.append(try self.parseSimplePattern())
    }
    switch patterns.last! {
      case .variable(_), .list(_, _, _):
        break
      default:
        self.error("the last element of a cons pattern must be a variable, `_` or a list " +
                   "pattern", at: patterns.last!.pos)
    }
    return .cons(patterns, first.pos)
  }

  private func parseSimplePattern() throws -> CSPattern {
    let token = self.current
    switch token.kind {
      case .ident:
        self.advance()
        let name = CSName(token.text, token.pos)
        if self.current.isPunct("(") {
          self.advance()
          self.open(false)
          var args: [CSPattern] = []
          while !self.current.isPunct(")") {
            args.append(try self.parsePattern())
            guard self.current.isPunct(",") else {
              break
            }
            self.advance()
          }
          try self.closeBracket(")")
          return .variant(name, args, token.pos)
        }
        if self.constructors.contains(name.name) {
          self.warning("`\(name.name)` is a pattern variable that matches anything; write " +
                       "`\(name.name)()` to match the variant", at: name.pos)
        }
        return .variable(name)
      case .number, .string, .char, .boolean:
        self.advance()
        return .literal(token.value!, token.pos)
      case .keyword where token.text == "true" || token.text == "false":
        self.advance()
        return .literal(token.text == "true" ? .true : .false, token.pos)
      case .quotedList:
        self.advance()
        return .quoted(token.value!, token.pos)
      case .punct:
        switch token.text {
          case "-":
            self.advance()
            guard self.current.kind == .number,
                  let value = self.scanner.negatedNumber(self.current.lexeme) else {
              throw self.expected("a number after `-` in a pattern")
            }
            self.advance()
            return .literal(value, token.pos)
          case "'":
            self.advance()
            if token.spaceAfter {
              self.error("no space is allowed after the quote `'`", at: token)
            }
            let name = try self.expectIdent("a symbol after `'`")
            return .quoted(.symbol(self.symbols.intern(name.name)), token.pos)
          case "(":
            self.advance()
            self.open(false)
            let expr = try self.parseExpression()
            try self.closeBracket(")")
            return .value(expr, token.pos)
          case "[":
            return try self.parseListPattern()
          default:
            break
        }
      default:
        break
    }
    throw self.expected("a pattern")
  }

  private func parseListPattern() throws -> CSPattern {
    let pos = self.advance().pos
    self.open(false)
    var patterns: [CSPattern] = []
    var rest: CSName? = nil
    while !self.current.isPunct("]") {
      let pattern = try self.parsePattern()
      if self.current.isPunct("...") {
        let dots = self.advance()
        if dots.spaceBefore {
          self.error("no space is allowed before `...`", at: dots)
        }
        guard case .variable(let name) = pattern else {
          self.error("only a variable or `_` can match the rest of a list", at: pattern.pos)
          throw Abort()
        }
        rest = name
        if self.current.isPunct(",") {
          self.advance()
        }
        guard self.current.isPunct("]") else {
          throw self.expected("`]` after the rest of a list pattern")
        }
        break
      }
      patterns.append(pattern)
      guard self.current.isPunct(",") else {
        break
      }
      self.advance()
    }
    try self.closeBracket("]")
    return .list(patterns, rest, pos)
  }
}
