//
//  CSSourcePrinter.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation
import LispKit
import NumberKit

///
/// Options of the formatter and the syntax conversions.
///
public struct CSFormatOptions: Equatable {
  /// The number of spaces per indentation level
  public var indentWidth: Int
  /// The width up to which lines are filled
  public var lineWidth: Int

  public init(indentWidth: Int = 2, lineWidth: Int = 92) {
    self.indentWidth = indentWidth
    self.lineWidth = lineWidth
  }

  public static let `default` = CSFormatOptions()
}

///
/// `CSSourcePrinter` writes a CS syntax tree as CS source code, laid out with `CSDoc`.
///
/// If the tree was parsed from source code, the printer keeps what the tree does not
/// record: the spelling of literals, operators and identifiers (`1e3`, `and` or `&&`,
/// backquotes), quoted data and s-expressions verbatim, comments and blank lines between
/// statements. Comments are attached to the statement, case, argument or element that
/// follows them, or to the one they end the line of; a comment within an expression moves
/// before the innermost statement or element that contains it.
///
/// Trees without source code, e.g. trees converted from LispKit syntax, are written from
/// their values. In both cases, the printer adds the parentheses that the precedence of
/// operators requires, so that the output parses as the same tree.
///
final class CSSourcePrinter {

  private let printer: CSPrinter
  private let options: CSFormatOptions
  private let tokens: [CSToken]
  private let comments: [CSComment]
  /// Maps the positions of tokens to their index
  private var tokenIndex: [CSPosition: Int] = [:]
  /// Maps the index of an opening bracket to the index of its closing bracket
  private var closerIndex: [Int: Int] = [:]

  // Comment attachment

  /// A container of items that comments can attach to
  /// The comments and blank lines of a statement in code without source, such as code
  /// converted from LispKit syntax: comments are given as CS text (`// …` or `/* … */`);
  /// an empty string among the leading comments stands for a blank line
  struct ExternalComments {
    var leading: [String] = []
    var trailing: [String] = []
    var closing: [String] = []
    var blankBefore = false
  }

  /// The comments of code without source by the position of the first token of statements
  var external: [CSPosition: ExternalComments] = [:]

  private func externalComment(_ text: String) -> CSDoc {
    return text.hasPrefix("//") ? .text(text) + .breakParent : .verbatim(text)
  }

  private struct Container {
    let items: [Int]
    let closer: Int
    /// False for containers within expressions, such as argument lists: comments in them
    /// move to the innermost enclosing container that takes comments
    let takesComments: Bool
  }

  private struct ItemKey: Hashable {
    let container: Int
    let item: Int
  }

  /// True while the containers are collected, before comments are attached
  private var collecting = false
  private var containers: [Container] = []
  private var nextContainer = 0
  private var leading: [ItemKey: [CSComment]] = [:]
  private var trailing: [ItemKey: [CSComment]] = [:]
  private var closing: [Int: [CSComment]] = [:]
  /// Comments that do not belong to any item, e.g. in a formula
  private var unattached: [CSComment] = []

  init(printer: CSPrinter,
       options: CSFormatOptions,
       tokens: [CSToken] = [],
       comments: [CSComment] = []) {
    self.printer = printer
    self.options = options
    self.tokens = tokens
    self.comments = comments
    var open: [Int] = []
    for (i, token) in tokens.enumerated() {
      self.tokenIndex[token.pos] = i
      if token.kind == .punct {
        switch token.text {
          case "(", "[", "{", "#[", "#u8[", "#table[":
            open.append(i)
          case ")", "]", "}":
            if let j = open.popLast() {
              self.closerIndex[j] = i
            }
          default:
            break
        }
      }
    }
  }

  private var indent: Int {
    return self.options.indentWidth
  }

  // MARK: - Entry points

  /// Returns the source code of a program.
  func program(_ statements: [CSStatement]) -> String {
    let doc = self.withComments { self.statements(statements, closer: self.tokens.count - 1) }
    var text = doc.render(width: self.options.lineWidth)
    while text.hasSuffix("\n") {
      text.removeLast()
    }
    return text.isEmpty ? "" : text + "\n"
  }

  /// Returns the source code of a formula.
  func formula(_ expr: CSExpr) -> String {
    let doc = self.withComments {
      let c = self.container([self.firstPos(expr)], closer: self.tokens.count - 1,
                             takesComments: true)
      return self.withItemComments(self.expr(expr, 0), ItemKey(container: c, item: 0))
    }
    return doc.render(width: self.options.lineWidth)
  }

  /// Builds a document twice: first to collect the containers of items, then with the
  /// comments attached to them.
  private func withComments(_ build: () -> CSDoc) -> CSDoc {
    guard !self.comments.isEmpty else {
      return build()
    }
    self.collecting = true
    self.containers = []
    self.nextContainer = 0
    _ = build()
    self.collecting = false
    self.attachComments()
    self.nextContainer = 0
    var doc = build()
    if !self.unattached.isEmpty {
      doc = .concat(self.unattached.map { self.comment($0) + .hardline }) + doc
    }
    return doc
  }

  /// Registers a container whose items start at the given positions and that ends with the
  /// token at index `closer`; returns its identifier.
  private func container(_ starts: [CSPosition], closer: Int?, takesComments: Bool) -> Int {
    let id = self.nextContainer
    self.nextContainer += 1
    if self.collecting {
      let items = starts.map { self.tokenIndex[$0] ?? -1 }
      self.containers.append(Container(items: items, closer: closer ?? -1,
                                       takesComments: takesComments))
    }
    return id
  }

  /// Attaches every comment to an item or to the end of a container.
  private func attachComments() {
    self.leading = [:]
    self.trailing = [:]
    self.closing = [:]
    self.unattached = []
    // Index the starts of items and the closers of containers
    var startOf: [Int: ItemKey] = [:]
    var closerOf: [Int: Int] = [:]
    for (c, container) in self.containers.enumerated() where container.takesComments {
      for (i, start) in container.items.enumerated() where start >= 0 && startOf[start] == nil {
        startOf[start] = ItemKey(container: c, item: i)
      }
      if container.closer >= 0 && closerOf[container.closer] == nil {
        closerOf[container.closer] = c
      }
    }
    var t = 0
    for comment in self.comments {
      // The index of the first token after the comment
      while t < self.tokens.count && self.tokens[t].pos < comment.end {
        t += 1
      }
      let next = min(t, self.tokens.count - 1)
      let prevLine = next > 0 ? self.tokens[next - 1].end.line : -1
      let nextOnLaterLine = self.tokens[next].kind == .eof ||
                            self.tokens[next].pos.line > comment.end.line
      let endsLine = prevLine == comment.pos.line && nextOnLaterLine
      if let key = startOf[next] {
        if endsLine && key.item > 0 {
          self.trailing[ItemKey(container: key.container, item: key.item - 1), default: []]
            .append(comment)
        } else {
          self.leading[key, default: []].append(comment)
        }
      } else if let c = closerOf[next] {
        let count = self.containers[c].items.count
        if endsLine && count > 0 {
          self.trailing[ItemKey(container: c, item: count - 1), default: []].append(comment)
        } else {
          self.closing[c, default: []].append(comment)
        }
      } else if let key = self.innermostItem(containing: next) {
        self.leading[key, default: []].append(comment)
      } else {
        self.unattached.append(comment)
      }
    }
  }

  /// Returns the innermost item whose tokens include the token at index `t`.
  private func innermostItem(containing t: Int) -> ItemKey? {
    var best: (ItemKey, Int)? = nil
    for (c, container) in self.containers.enumerated() where container.takesComments {
      for (i, start) in container.items.enumerated() where start >= 0 && start < t {
        let end = i + 1 < container.items.count ? container.items[i + 1] : container.closer
        if end < 0 || t < end {
          let size = end < 0 ? Int.max : end - start
          if best == nil || size <= best!.1 {
            best = (ItemKey(container: c, item: i), size)
          }
        }
      }
    }
    return best?.0
  }

  private func comment(_ comment: CSComment) -> CSDoc {
    let text = self.source(from: comment.pos, to: comment.end)
    return comment.isBlock ? .verbatim(text) : .text(text) + .breakParent
  }

  /// The source text between two positions.
  private func source(from start: CSPosition, to end: CSPosition) -> String {
    // Reconstruct from the lexemes of tokens where possible; comments are located by
    // their positions in the original lines
    guard let lines = self.lines else {
      return ""
    }
    var res = ""
    var line = start.line
    var col = start.column
    while line < end.line || (line == end.line && col < end.column) {
      guard line - 1 < lines.count else {
        break
      }
      let chars = lines[line - 1]
      if line < end.line {
        res += String(chars[min(col - 1, chars.count)...]) + "\n"
        line += 1
        col = 1
      } else {
        res += String(chars[min(col - 1, chars.count)..<min(end.column - 1, chars.count)])
        break
      }
    }
    return res
  }

  /// The lines of the source code, as arrays of characters, if set by `setSource`
  private var lines: [[Character]]? = nil

  /// Sets the source code, which is needed to print comments.
  func setSource(_ source: String) {
    var lines: [[Character]] = []
    var current: [Character] = []
    for ch in source {
      if ch == "\n" || ch == "\r\n" {
        lines.append(current)
        current = []
      } else {
        current.append(ch)
      }
    }
    lines.append(current)
    self.lines = lines
  }

  // MARK: - Tokens of the source code

  private func token(at pos: CSPosition) -> CSToken? {
    guard let i = self.tokenIndex[pos] else {
      return nil
    }
    return self.tokens[i]
  }

  private func index(at pos: CSPosition) -> Int? {
    return self.tokenIndex[pos]
  }

  /// The source text of the tokens from the token at `pos` to the token at index `last`.
  private func text(from pos: CSPosition, toToken last: Int) -> String? {
    guard let first = self.tokenIndex[pos], last >= first, last < self.tokens.count else {
      return nil
    }
    let text = self.source(from: self.tokens[first].pos, to: self.tokens[last].end)
    return text.isEmpty ? nil : text
  }

  // MARK: - Names and leaves

  private func name(_ name: CSName) -> CSDoc {
    if let token = self.token(at: name.pos), token.kind == .ident, token.text == name.name {
      return .text(token.lexeme)
    }
    return .text(self.printer.identifier(name.name))
  }

  private func name(_ name: String) -> CSDoc {
    return .text(self.printer.identifier(name))
  }

  private func literal(_ value: Expr, _ pos: CSPosition) -> CSDoc {
    if let i = self.index(at: pos) {
      let token = self.tokens[i]
      switch token.kind {
        case .number, .string, .char, .boolean:
          return .verbatim(token.lexeme)
        case .keyword where token.text == "true" || token.text == "false":
          return .text(token.lexeme)
        case .punct where (token.text == "-" || token.text == "+" || token.text == "'") &&
                          i + 1 < self.tokens.count:
          return .verbatim(token.lexeme + self.tokens[i + 1].lexeme)
        default:
          break
      }
    }
    return .text(self.printer.write(value))
  }

  private func isNegativeLiteral(_ value: Expr, _ pos: CSPosition) -> Bool {
    if let token = self.token(at: pos) {
      return token.isPunct("-")
    }
    switch value {
      case .fixnum(let n):
        return n < 0
      case .flonum(let x):
        return x < 0 || (x == 0 && x.sign == .minus)
      case .bignum(let n):
        return n.isNegative
      case .rational(let n, _):
        if case .fixnum(let m) = n {
          return m < 0
        } else if case .bignum(let m) = n {
          return m.isNegative
        }
        return false
      case .complex(_):
        return self.printer.write(value).hasPrefix("-")
      default:
        return false
    }
  }

  private func quote(_ value: Expr, _ pos: CSPosition) -> CSDoc {
    if let i = self.index(at: pos) {
      let token = self.tokens[i]
      if token.kind == .quotedList {
        return .verbatim(token.lexeme)
      } else if token.isPunct("'") && i + 1 < self.tokens.count {
        return .text("'" + self.tokens[i + 1].lexeme)
      }
    }
    if case .symbol(let sym) = value {
      return .text("'" + self.printer.identifier(sym.identifier))
    }
    if case .pair(_, _) = value {
      return .text("'" + CSSchemeWriter.write(value))
    }
    if case .null = value {
      return .text("'()")
    }
    return .text("'" + self.printer.write(value))
  }

  private func operatorText(_ op: String, _ pos: CSPosition) -> String {
    if let token = self.token(at: pos), token.kind == .punct || token.kind == .keyword {
      return token.lexeme
    }
    switch op {
      case "and":
        return "&&"
      case "or":
        return "||"
      default:
        return op
    }
  }

  // MARK: - Statements

  /// A sequence of statements, one per line, with the comments and blank lines between
  /// them; `closer` is the index of the token that ends the sequence.
  private func statements(_ statements: [CSStatement], closer: Int?) -> CSDoc {
    let starts = statements.map { self.firstPos($0) }
    let c = self.container(starts, closer: closer, takesComments: true)
    var res: CSDoc = .empty
    var prevEnd: Int? = nil
    var first = true
    for (i, statement) in statements.enumerated() {
      let key = ItemKey(container: c, item: i)
      let startIndex = self.index(at: starts[i])
      if let start = startIndex, prevEnd == nil, start > 0 {
        prevEnd = self.tokens[start - 1].end.line
      }
      // External comments belong to the first statement with their position
      let ext = self.tokens.isEmpty ? self.external.removeValue(forKey: starts[i]) : nil
      var blankLine = ext?.blankBefore ?? false
      for text in ext?.leading ?? [] {
        if text.isEmpty {
          blankLine = true
          continue
        }
        res = res + self.separator(first: first, blank: blankLine)
        res = res + self.externalComment(text)
        first = false
        blankLine = false
      }
      // Leading comments; a block comment before the statement on its line stays there
      var sameLine = false
      for comment in self.leading[key] ?? [] {
        res = res + (sameLine ? .hardline
                              : self.separator(first: first,
                                               blank: self.blank(prevEnd, comment.pos.line)))
        res = res + self.comment(comment)
        prevEnd = comment.end.line
        first = false
        if let start = startIndex {
          sameLine = comment.isBlock && comment.end <= self.tokens[start].pos &&
                     comment.end.line == self.tokens[start].pos.line
        }
      }
      if sameLine {
        res = res + " "
      } else if let start = startIndex {
        res = res + self.separator(first: first,
                                   blank: self.blank(prevEnd, self.tokens[start].pos.line))
      } else {
        res = res + self.separator(first: first, blank: blankLine)
      }
      first = false
      var doc = self.statement(statement)
      // A statement starting with `-`, `+` or `=>` would continue the previous line [N4]
      if i + 1 < statements.count && self.startsWithSign(statements[i + 1]) {
        doc = doc + (self.inlineStatements > 0 ? .choice(flat: .empty, broken: ";") : ";")
      }
      res = res + doc
      for comment in self.trailing[key] ?? [] {
        res = res + self.trailingComment(comment)
        prevEnd = comment.end.line
      }
      for text in ext?.trailing ?? [] {
        res = res + " " + self.externalComment(text)
      }
      for text in ext?.closing ?? [] {
        res = res + .hardline + self.externalComment(text)
      }
      if i + 1 < statements.count, let next = self.index(at: starts[i + 1]), next > 0 {
        prevEnd = max(prevEnd ?? 0, self.tokens[next - 1].end.line)
      } else if let closer = closer, closer > 0, closer < self.tokens.count {
        prevEnd = max(prevEnd ?? 0, self.tokens[closer - 1].end.line)
      }
    }
    for comment in self.closing[c] ?? [] {
      res = res + self.separator(first: first, blank: self.blank(prevEnd, comment.pos.line))
      res = res + self.comment(comment)
      prevEnd = comment.end.line
      first = false
    }
    return res
  }

  private func separator(first: Bool, blank: Bool) -> CSDoc {
    if first {
      return .empty
    }
    if self.inlineStatements > 0 {
      return .choice(flat: "; ", broken: blank ? .blankline : .hardline)
    }
    return blank ? .blankline : .hardline
  }

  /// Greater than 0 while the statements of a block written on one line are printed
  private var inlineStatements = 0

  private func blank(_ prevEnd: Int?, _ line: Int) -> Bool {
    guard let prev = prevEnd else {
      return false
    }
    return line - prev >= 2
  }

  /// True if the statement begins with a token that would continue the previous line.
  private func startsWithSign(_ statement: CSStatement) -> Bool {
    guard case .expression(let expr) = statement else {
      return false
    }
    var e = expr
    while true {
      switch e {
        case .unary(let op, _, _):
          return op == "-" || op == "+"
        case .literal(let value, let pos):
          if let token = self.token(at: pos) {
            return token.isPunct("-") || token.isPunct("+")
          }
          return self.isNegativeLiteral(value, pos)
        case .lambda(let params, _, let pos):
          if let token = self.token(at: pos) {
            return token.isPunct("=>")
          }
          return params.names.isEmpty
        case .binary(_, let lhs, _, _):
          e = lhs
        case .comparison(let operands, _, _):
          e = operands[0]
        case .call(let f, _, _), .generatorCall(let f, _, _, _), .index(let f, _, _),
             .member(let f, _, _), .sheetReference(let f, _, _):
          e = f
        case .assign(let target, _, _):
          switch target {
            case .index(let obj, _, _), .member(let obj, _, _):
              e = obj
            default:
              return false
          }
        default:
          return false
      }
    }
  }

  private func statement(_ statement: CSStatement) -> CSDoc {
    switch statement {
      case .expression(let e):
        return self.expr(e, 0, top: true)
      case .definition(let d):
        return self.definition(d)
      case .importDecl(let sets, _):
        return .group("import " + .align(.join(sets.map { self.importSet($0) }, "," + .line)))
    }
  }

  private func importSet(_ set: CSImportSet) -> CSDoc {
    var modifiers: [CSDoc] = []
    var current = set
    while true {
      switch current {
        case .library(let parts, _):
          let name = CSDoc.text(parts.map { part -> String in
            if case .symbol(let sym) = part {
              // Keywords can be parts of library names
              return CSScanner.keywords.contains(sym.identifier)
                       ? sym.identifier : self.printer.identifier(sym.identifier)
            }
            return part.description
          }.joined(separator: "."))
          if modifiers.isEmpty {
            return name
          }
          let mods = CSDoc.join(modifiers.reversed(), " ")
          return .group("(" + name + " " + mods + ")")
        case .only(let inner, let names, _):
          modifiers.append(.text("only " + names.map { self.printer.identifier($0) }
                                                .joined(separator: ", ")))
          current = inner
        case .except(let inner, let names, _):
          modifiers.append(.text("except " + names.map { self.printer.identifier($0) }
                                                  .joined(separator: ", ")))
          current = inner
        case .prefix(let inner, let prefix, _):
          modifiers.append(.text("prefix " + self.printer.identifier(prefix)))
          current = inner
        case .rename(let inner, let renamings, _):
          let text = renamings.map {
            self.printer.identifier($0.0) + " as " + self.printer.identifier($0.1)
          }.joined(separator: ", ")
          modifiers.append(.text("rename " + text))
          current = inner
      }
    }
  }

  // MARK: - Definitions

  private func definition(_ d: CSDefinition) -> CSDoc {
    switch d {
      case .variable(let name, let value, _):
        return self.name(name) + " :=" + self.rhs(value)
      case .function(let name, let params, let body, _):
        return self.name(name) + self.parameters(params) + " :=" + self.rhs(body)
      case .values(let vars, let value, _):
        return self.variables(vars) + " :=" + self.rhs(value)
      case .record(let name, let fields, let parent, _):
        let fieldDocs = fields.map { ($0.mutable ? "mutable " : "") + self.name($0.name) }
        var res = "record " + self.name(name) + self.parenList(fieldDocs)
        if let parent = parent {
          res = res + " extends " + self.name(parent)
        }
        return res
      case .datatype(let name, let variants, let pos):
        let closer = self.index(at: pos).flatMap { start -> Int? in
          // The `{` follows the name
          guard start + 2 < self.tokens.count else { return nil }
          return self.closerIndex[start + 2]
        }
        let c = self.container(variants.map { self.variantStart($0) }, closer: closer,
                               takesComments: true)
        let docs = variants.enumerated().map { (i, variant) -> CSDoc in
          var doc = "case " + self.name(variant.name) +
                    self.parenList(variant.params.map { self.name($0) })
          if let invariant = variant.invariant {
            doc = .group(doc + .nest(self.indent, .line + "where " +
                                                  self.expr(invariant, 1)))
          }
          return self.withItemComments(doc, ItemKey(container: c, item: i))
        }
        return "datatype " + self.name(name) + " " +
               .lineNest(0, "{" + .nest(self.indent, .concat(docs.map { .hardline + $0 }) +
                                                     self.closingComments(c, statements: true)) +
                            .hardline + "}")
      case .pattern(let name, let params, let pattern, _):
        return "pattern " + self.name(name) + self.parenList(params.map { self.name($0) }) +
               " := " + self.pattern(pattern)
    }
  }

  private func variantStart(_ variant: CSVariant) -> CSPosition {
    // A variant starts with `case`, which precedes its name
    if let i = self.index(at: variant.name.pos), i > 0 {
      return self.tokens[i - 1].pos
    }
    return variant.name.pos
  }

  private func parameters(_ params: CSParameters) -> CSDoc {
    var docs = params.required.map { self.name($0) }
    docs += params.optional.map { self.name($0.0) + " = " + self.expr($0.1, 0) }
    if let rest = params.rest {
      docs.append(self.name(rest) + "...")
    }
    return self.parenList(docs)
  }

  private func variables(_ vars: CSVariables) -> CSDoc {
    var docs = vars.names.map { self.name($0) }
    if let rest = vars.rest {
      docs.append(self.name(rest) + "...")
    }
    return self.parenList(docs)
  }

  /// A parenthesized list without comments, e.g. parameters.
  private func parenList(_ docs: [CSDoc]) -> CSDoc {
    return .group("(" + .align(.join(docs, "," + .line)) + ")")
  }

  // MARK: - Lists of items with comments

  /// The document `doc` of an item with its leading and trailing comments, in a list of
  /// statements or cases.
  private func withItemComments(_ doc: CSDoc, _ key: ItemKey) -> CSDoc {
    var res: CSDoc = .empty
    for comment in self.leading[key] ?? [] {
      res = res + self.comment(comment) + .hardline
    }
    res = res + doc
    for comment in self.trailing[key] ?? [] {
      res = res + self.trailingComment(comment)
    }
    return res
  }

  /// A comment at the end of a line, with as many spaces before it as in the source, so
  /// that aligned comments stay aligned.
  private func trailingComment(_ comment: CSComment) -> CSDoc {
    var lo = 0
    var hi = self.tokens.count
    while lo < hi {
      let mid = (lo + hi) / 2
      if self.tokens[mid].end <= comment.pos {
        lo = mid + 1
      } else {
        hi = mid
      }
    }
    var gap = 1
    if lo > 0 && self.tokens[lo - 1].end.line == comment.pos.line {
      gap = max(1, comment.pos.column - self.tokens[lo - 1].end.column)
    }
    return .text(String(repeating: " ", count: gap)) + self.comment(comment)
  }

  private func closingComments(_ c: Int, statements: Bool) -> CSDoc {
    var res: CSDoc = .empty
    for comment in self.closing[c] ?? [] {
      res = res + (statements ? .hardline : .line) + self.comment(comment)
    }
    return res
  }

  /// A bracketed, comma-separated list of items, e.g. arguments or elements. `starts`
  /// are the positions where the items begin, `openPos` is the position of the opening
  /// bracket (for comments).
  private func commaList(_ open: String,
                         _ items: [CSDoc],
                         _ starts: [CSPosition],
                         _ close: String,
                         openPos: CSPosition?) -> CSDoc {
    let closer = openPos.flatMap { self.index(at: $0) }.flatMap { self.closerIndex[$0] }
    let c = self.container(starts, closer: closer, takesComments: false)
    var res: CSDoc = .empty
    for (i, item) in items.enumerated() {
      let key = ItemKey(container: c, item: i)
      var doc: CSDoc = .empty
      for comment in self.leading[key] ?? [] {
        doc = doc + self.comment(comment) + (comment.isBlock ? .text(" ") : .hardline)
      }
      doc = doc + item
      if i + 1 < items.count {
        doc = doc + ","
      }
      for comment in self.trailing[key] ?? [] {
        doc = doc + self.trailingComment(comment)
      }
      res = i == 0 ? doc : res + .group(.line + doc)
    }
    var end: CSDoc = .empty
    for comment in self.closing[c] ?? [] {
      end = end + (items.isEmpty ? .empty : .line) + self.comment(comment)
      if !comment.isBlock {
        end = end + .hardline
      }
    }
    return .group(open + .align(res + end) + close)
  }

  // MARK: - Precedence

  /// The precedence level of an expression: 0 for the forms that extend as far to the
  /// right as possible, up to 14 for primary expressions.
  private func level(_ e: CSExpr) -> Int {
    switch e {
      case .lambda(_, _, _), .assign(_, _, _), .ifExpr(_, _, _, _), .letExpr(_, _, _),
           .whileLoop(_, _, _, _), .forLoop(_, _, _, _), .tryExpr(_, _, _, _),
           .throwExpr(_, _):
        return 0
      case .binary(let op, _, _, _):
        return CSSourcePrinter.binaryLevel[op] ?? 9
      case .unary(let op, _, _):
        return op == "not" ? 3 : 11
      case .comparison(_, _, _):
        return 5
      case .literal(let value, let pos):
        return self.isNegativeLiteral(value, pos) ? 11 : 14
      case .call(_, _, _), .generatorCall(_, _, _, _), .index(_, _, _), .member(_, _, _),
           .sheetReference(_, _, _):
        return 13
      default:
        return 14
    }
  }

  private static let binaryLevel: [String: Int] = [
    "or": 1, "and": 2, "==": 4, "!=": 4, "??": 6, "::": 7, "&": 8, "+": 9, "-": 9,
    "*": 10, "/": 10, "%": 10, "mod": 10, "rem": 10, "^": 12
  ]

  /// True if `e` ends with a form that would take a following `else`.
  private func takesElse(_ e: CSExpr) -> Bool {
    switch e {
      case .ifExpr(_, _, let elseExpr, _):
        return elseExpr.map { self.takesElse($0) } ?? true
      default:
        return self.rightmost(e).map { self.takesElse($0) } ?? false
    }
  }

  /// True if `e` ends with a form that would take a following `catch` or `finally`.
  private func takesCatch(_ e: CSExpr) -> Bool {
    switch e {
      case .tryExpr(_, _, let finally, _):
        return finally.map { self.takesCatch($0) } ?? true
      default:
        return self.rightmost(e).map { self.takesCatch($0) } ?? false
    }
  }

  /// The subexpression at the right end of a form that extends to the right.
  private func rightmost(_ e: CSExpr) -> CSExpr? {
    switch e {
      case .lambda(_, let body, _), .assign(_, let body, _), .letExpr(_, let body, _),
           .whileLoop(_, _, let body, _), .forLoop(_, _, let body, _), .throwExpr(let body, _):
        return body
      case .ifExpr(_, let thenExpr, let elseExpr, _):
        return elseExpr ?? thenExpr
      case .tryExpr(let body, let catches, let finally, _):
        return finally ?? catches.last?.handler ?? body
      default:
        return nil
    }
  }

  /// Writes `e`, in parentheses if its level is below `min`.
  private func expr(_ e: CSExpr, _ min: Int, top: Bool = false) -> CSDoc {
    if self.level(e) < min {
      return "(" + .align(self.expr(e, 0)) + ")"
    }
    return self.exprDoc(e, top: top)
  }

  // MARK: - Expressions

  /// The position of the first token of statement `s`.
  func firstPos(_ s: CSStatement) -> CSPosition {
    switch s {
      case .expression(let e):
        return self.firstPos(e)
      case .definition(let d):
        switch d {
          case .variable(let name, _, _), .function(let name, _, _, _):
            return name.pos
          default:
            return d.pos
        }
      case .importDecl(_, let pos):
        return pos
    }
  }

  private func firstPos(_ e: CSExpr) -> CSPosition {
    switch e {
      case .binary(_, let lhs, _, _):
        return self.firstPos(lhs)
      case .comparison(let operands, _, _):
        return self.firstPos(operands[0])
      case .call(let f, _, _), .generatorCall(let f, _, _, _), .index(let f, _, _),
           .member(let f, _, _), .sheetReference(let f, _, _):
        return self.firstPos(f)
      case .assign(let target, _, _):
        switch target {
          case .variable(let name):
            return name.pos
          case .index(let obj, _, _), .member(let obj, _, _):
            return self.firstPos(obj)
          case .values(_, let p):
            return p
        }
      default:
        return e.pos
    }
  }

  private func element(_ elem: CSElement) -> CSDoc {
    return self.expr(elem.expr, 0) + (elem.spread ? "..." : "")
  }

  private func elements(_ open: String, _ elems: [CSElement], _ close: String,
                        _ pos: CSPosition) -> CSDoc {
    return self.commaList(open, elems.map { self.element($0) },
                          elems.map { self.firstPos($0.expr) }, close, openPos: pos)
  }

  /// A block of statements; `inline` allows a block with one statement on one line.
  private func block(_ statements: [CSStatement], _ pos: CSPosition) -> CSDoc {
    let closer = self.index(at: pos).flatMap { self.closerIndex[$0] }
    if statements.isEmpty {
      let c = self.container([], closer: closer, takesComments: true)
      if let comments = self.closing[c], !comments.isEmpty {
        return .lineNest(0, "{" + .nest(self.indent, self.closingComments(c, statements: true)) +
                            .hardline + "}")
      }
      return .text("{}")
    }
    let oneLine: Bool
    if let open = self.index(at: pos), let close = closer {
      oneLine = self.tokens[open].pos.line == self.tokens[close].pos.line
    } else {
      oneLine = statements.count == 1
    }
    if oneLine {
      self.inlineStatements += 1
      defer { self.inlineStatements -= 1 }
      let body = self.statements(statements, closer: closer)
      return .group(.lineNest(0, "{" + .nest(self.indent, .line + body) + .line + "}"))
    }
    let body = self.statements(statements, closer: closer)
    return .lineNest(0, "{" + .nest(self.indent, .hardline + body) + .hardline + "}")
  }

  /// The body of a branch, loop or function: a block stays on the line of its keyword.
  private func body(_ e: CSExpr) -> CSDoc {
    return self.expr(e, 0, top: true)
  }

  private func exprDoc(_ e: CSExpr, top: Bool) -> CSDoc {
    switch e {
      case .literal(let value, let pos):
        return self.literal(value, pos)
      case .ident(let name):
        return self.name(name)
      case .quote(let value, let pos):
        return self.quote(value, pos)
      case .quotedData(let datum, let pos):
        if let i = self.index(at: pos), i + 1 < self.tokens.count,
           let close = self.closerIndex[i + 1],
           let text = self.text(from: pos, toToken: close) {
          return .verbatim(text)
        }
        return "'" + self.datum(datum)
      case .sexpr(let value, let pos):
        if let token = self.token(at: pos), token.kind == .sexpr {
          return .verbatim(token.lexeme)
        }
        return "@" + .align(CSSchemeLayout(converter: nil).doc(value, last: true))
      case .date(let date, let pos):
        if let token = self.token(at: pos), token.kind == .date {
          return .text(token.lexeme)
        }
        return .text(CSSourcePrinter.dateLiteral(date))
      case .reference(let ref, let pos):
        if let token = self.token(at: pos), token.kind == .reference {
          return .text(token.lexeme)
        }
        return .text(ref.text)
      case .selfSheet(_):
        return .text("self")
      case .group(let inner, _):
        return "(" + .align(self.expr(inner, 0)) + ")"
      case .tuple(let elems, let pos):
        return self.elements("(", elems, ")", pos)
      case .call(let f, let args, let pos):
        return self.expr(f, 13) + self.elements("(", args, ")", pos)
      case .generatorCall(let f, let elem, let headers, _):
        return self.expr(f, 13) +
               .group("(" + .align(self.element(elem) + self.forHeaders(headers)) + ")")
      case .index(let obj, let selector, _):
        return self.expr(obj, 13) + "[" + .align(self.expr(selector, 0)) + "]"
      case .member(let obj, let name, _):
        return self.expr(obj, 13) + "." + self.name(name)
      case .sheetReference(let obj, let ref, let pos):
        if let i = self.index(at: pos), i + 1 < self.tokens.count,
           self.tokens[i + 1].kind == .reference {
          return self.expr(obj, 13) + "." + self.tokens[i + 1].lexeme
        }
        return self.expr(obj, 13) + "." + ref.text
      case .unary(let op, let operand, let pos):
        let text = self.operatorText(op, pos)
        if op == "not" {
          return text + " " + self.expr(operand, 3)
        }
        let doc = self.expr(operand, 11)
        // Avoid `--x` and a sign that would be folded into a number
        if case .unary(let inner, _, _) = operand, inner == "-" || inner == "+" {
          return text + "(" + doc + ")"
        }
        if case .literal(let value, let p) = operand, op != "!" {
          if self.isNegativeLiteral(value, p) {
            return text + "(" + doc + ")"
          }
          // `-(3)` keeps the negation of a positive literal apart from the literal `-3`
          return text + doc
        }
        return text + doc
      case .binary(let op, let lhs, let rhs, let pos):
        return self.binary(op, lhs, rhs, pos)
      case .comparison(let operands, let ops, _):
        var res = self.expr(operands[0], 6)
        var rest: CSDoc = .empty
        for (i, op) in ops.enumerated() {
          var text = op
          if let j = self.index(at: self.firstPos(operands[i + 1])), j > 0,
             self.tokens[j - 1].kind == .punct, self.tokens[j - 1].text == op {
            text = self.tokens[j - 1].lexeme
          }
          rest = rest + " " + text + .line + self.expr(operands[i + 1], 6)
        }
        res = res + .nest(self.indent, rest)
        return .group(.align(res))
      case .lambda(let params, let body, let pos):
        let bodyDoc = self.body(body)
        if params.names.isEmpty, let token = self.token(at: pos), token.isPunct("=>") {
          return "=> " + bodyDoc
        }
        if params.optional.isEmpty && params.rest == nil && params.required.count == 1 {
          if let token = self.token(at: pos), token.isPunct("(") {
            return self.parameters(params) + " => " + bodyDoc
          }
          return self.name(params.required[0]) + " => " + bodyDoc
        }
        if params.names.isEmpty && self.tokens.isEmpty {
          return "=> " + bodyDoc
        }
        return self.parameters(params) + " => " + bodyDoc
      case .assign(let target, let value, _):
        return self.target(target) + " =" + self.rhs(value)
      case .ifExpr(let cond, let thenExpr, let elseExpr, let pos):
        return self.ifDoc(cond, thenExpr, elseExpr, pos)
      case .letExpr(let defs, let body, _):
        return .group("let " + .align(.join(defs.map { self.definition($0) }, "," + .line)) +
                      " in" + self.movableBody(body, self.body(body)))
      case .whileLoop(let cond, let brk, let body, _):
        var head = "while " + self.expr(cond, 1)
        if let brk = brk {
          head = head + " unless " + self.name(brk)
        }
        return head + " do" + self.loopBody(body)
      case .forLoop(let header, let brk, let body, _):
        var head = self.forHeader(header)
        if let brk = brk {
          head = head + " unless " + self.name(brk)
        }
        return .group(head) + " do" + self.loopBody(body)
      case .tryExpr(let body, let catches, let finally, let pos):
        var branches: [(CSPosition, CSDoc, CSExpr)] = []
        branches.append((pos, "try" + self.branch(body, parens: self.takesCatch(body)), body))
        for (i, c) in catches.enumerated() {
          var clause = "catch " + self.name(c.variable)
          if let cond = c.condition {
            clause = clause + " if " + self.expr(cond, 1)
          }
          let last = i == catches.count - 1 && finally == nil
          branches.append((self.positionBefore(c.variable.pos),
                           clause + " =>" + self.branch(c.handler,
                                                        parens: !last &&
                                                                self.takesCatch(c.handler)),
                           c.handler))
        }
        if let finally = finally {
          branches.append((self.positionBefore(self.firstPos(finally)),
                           "finally" + self.branch(finally), finally))
        }
        return self.chain(branches)
      case .throwExpr(let value, _):
        return "throw " + self.body(value)
      case .block(let statements, let pos):
        return self.block(statements, pos)
      case .list(let elems, let pos):
        return self.elements("[", elems, "]", pos)
      case .vector(let elems, let pos):
        return self.elements("#[", elems, "]", pos)
      case .bytevector(let elems, let pos):
        return self.elements("#u8[", elems, "]", pos)
      case .comprehension(let kind, let elem, let headers, _):
        let open = kind == .list ? "[" : (kind == .vector ? "#[" : "#u8[")
        return .group(open + .align(self.element(elem) + self.forHeaders(headers)) + "]")
      case .map(let entries, let pos):
        if entries.isEmpty {
          return .text("[:]")
        }
        return self.commaList("[", entries.map { self.expr($0.0, 0) + ": " + self.expr($0.1, 0) },
                              entries.map { self.firstPos($0.0) }, "]", openPos: pos)
      case .mapComprehension(let key, let value, let headers, _):
        return .group("[" + .align(self.expr(key, 0) + ": " + self.expr(value, 0) +
                                   self.forHeaders(headers)) + "]")
      case .switchExpr(let subject, let cases, let defaultBody, let pos):
        let caseDocs = cases.map { c -> (CSPosition, CSDoc, [CSStatement]) in
          let labels = CSDoc.join(c.labels.map { self.expr($0, 0) }, ", ")
          return (c.pos, "case " + labels + ":", c.body)
        }
        return self.cases("switch " + self.expr(subject, 1), caseDocs, defaultBody, pos,
                          inline: !top)
      case .matchExpr(let subject, let cases, let defaultBody, let pos):
        let caseDocs = cases.map { c -> (CSPosition, CSDoc, [CSStatement]) in
          var head = "case " + CSDoc.join(c.patterns.map { self.pattern($0) }, ", ")
          if let g = c.guardExpr {
            head = head + " if " + self.expr(g, 1)
          }
          return (c.pos, head + ":", c.body)
        }
        return self.cases("match " + self.expr(subject, 1), caseDocs, defaultBody, pos,
                          inline: !top)
      case .table(let columns, let rows, _):
        return self.table(columns, rows)
      case .error(_):
        return .text("{}")
    }
  }

  /// The body of a loop or case: a block stays on the line, other bodies move to the next
  /// line if they do not fit.
  private func loopBody(_ e: CSExpr) -> CSDoc {
    return self.movableBody(e, self.body(e))
  }

  /// The document `doc` of `e` after a keyword or operator such as `do` or `:=`, with the
  /// space before it. Blocks, `match` and `switch` stay on the line; keyword forms such as
  /// `if` move to the next line if they do not fit or span several lines; other
  /// expressions move to the next line if their first line does not fit.
  private func movableBody(_ e: CSExpr, _ doc: CSDoc) -> CSDoc {
    switch e {
      case .block(_, _), .matchExpr(_, _, _, _), .switchExpr(_, _, _, _):
        return " " + doc
      case .ifExpr(_, _, _, _), .tryExpr(_, _, _, _), .letExpr(_, _, _),
           .whileLoop(_, _, _, _), .forLoop(_, _, _, _):
        return .group(.nest(self.indent, .line + doc),
                      broken: doc.containsHardline && self.hasBranches(e))
      default:
        return .group(.nest(self.indent, .line + doc))
    }
  }

  /// True if `e` is a chain of several branches, such as `if … else …`.
  private func hasBranches(_ e: CSExpr) -> Bool {
    switch e {
      case .ifExpr(_, _, let elseExpr, _):
        return elseExpr != nil
      case .tryExpr(_, _, _, _):
        return true
      default:
        return false
    }
  }

  /// The right-hand side of a definition or assignment: keyword forms move to the next
  /// line if they do not fit.
  private func rhs(_ e: CSExpr) -> CSDoc {
    let doc = self.body(e)
    switch e {
      case .ifExpr(_, _, _, _), .tryExpr(_, _, _, _), .letExpr(_, _, _),
           .whileLoop(_, _, _, _), .forLoop(_, _, _, _):
        return .group(.nest(self.indent, .line + doc),
                      broken: doc.containsHardline && self.hasBranches(e))
      default:
        return " " + doc
    }
  }

  /// The separator before `else`, `catch` and `finally`: a line break, except after a
  /// block.
  private func branchSeparator(_ previous: CSExpr) -> CSDoc {
    if case .block(let statements, _) = previous, statements.count != 1 {
      return " "
    }
    return .line
  }

  /// The position of the token before the one at `pos`, e.g. the `else` before an else
  /// branch.
  private func positionBefore(_ pos: CSPosition) -> CSPosition {
    if let i = self.index(at: pos), i > 0 {
      return self.tokens[i - 1].pos
    }
    return pos
  }

  /// A chain of branches such as `if … else if … else …` or `try … catch … finally …`.
  /// `branches` holds for each branch the position where it starts, its document and the
  /// expression it ends with. The chain breaks before every branch if it does not fit on
  /// one line or if one of its branches spans several lines.
  private func chain(_ branches: [(CSPosition, CSDoc, CSExpr)]) -> CSDoc {
    let c = self.container(branches.map { $0.0 }, closer: nil, takesComments: true)
    var res: CSDoc = .empty
    for (i, branch) in branches.enumerated() {
      let key = ItemKey(container: c, item: i)
      var doc: CSDoc = .empty
      for comment in self.leading[key] ?? [] {
        doc = doc + self.comment(comment) + (comment.isBlock ? .text(" ") : .hardline)
      }
      doc = doc + branch.1
      for comment in self.trailing[key] ?? [] {
        doc = doc + self.trailingComment(comment)
      }
      res = i == 0 ? doc : res + self.branchSeparator(branches[i - 1].2) + doc
    }
    return .group(.align(res), broken: res.containsHardline)
  }

  /// The branch `e` after `then`, `else`, `=>` or `finally`; `parens` encloses it in
  /// parentheses, e.g. so that a following `else` does not belong to it.
  private func branch(_ e: CSExpr, parens: Bool = false) -> CSDoc {
    if parens {
      return " (" + .align(self.expr(e, 0)) + ")"
    }
    return self.movableBody(e, self.body(e))
  }

  private func ifDoc(_ cond: CSExpr, _ thenExpr: CSExpr, _ elseExpr: CSExpr?,
                     _ pos: CSPosition) -> CSDoc {
    var branches: [(CSPosition, CSDoc, CSExpr)] = []
    branches.append((pos, "if " + self.expr(cond, 1) + " then" +
                          self.branch(thenExpr, parens: elseExpr != nil &&
                                                         self.takesElse(thenExpr)),
                     thenExpr))
    var current = elseExpr
    while let e = current {
      let elsePos = self.positionBefore(self.firstPos(e))
      if case .ifExpr(let c, let t, let next, _) = e {
        branches.append((elsePos, "else if " + self.expr(c, 1) + " then" +
                                  self.branch(t, parens: next != nil && self.takesElse(t)), t))
        current = next
      } else {
        branches.append((elsePos, "else" + self.branch(e), e))
        current = nil
      }
    }
    return self.chain(branches)
  }

  private func binary(_ op: String, _ lhs: CSExpr, _ rhs: CSExpr, _ pos: CSPosition) -> CSDoc {
    let level = CSSourcePrinter.binaryLevel[op] ?? 9
    if op == "^" {
      return self.expr(lhs, 13) + " " + self.operatorText(op, pos) + " " + self.expr(rhs, 11)
    }
    // Flatten left-associative chains of the same level, so that a broken chain has one
    // operand per line, aligned with the first operand
    var operands: [(String, CSExpr)] = []
    var first = lhs
    if op == "::" || op == "??" {
      // Right-associative
      var res = self.expr(lhs, level + 1) + " " + self.operatorText(op, pos) + .line
      var r = rhs
      while case .binary(op, let l, let rr, let p) = r {
        res = res + self.expr(l, level + 1) + " " + self.operatorText(op, p) + .line
        r = rr
      }
      return .group(.align(res + self.expr(r, level)))
    }
    if level == 4 {
      return .group(.align(self.expr(lhs, 5) + " " + self.operatorText(op, pos) +
                           .nest(self.indent, .line + self.expr(rhs, 5))))
    }
    operands.append((self.operatorText(op, pos), rhs))
    while case .binary(let lop, let ll, let lr, let lpos) = first,
          CSSourcePrinter.binaryLevel[lop] ?? 9 == level {
      operands.append((self.operatorText(lop, lpos), lr))
      first = ll
    }
    let res = self.expr(first, level)
    var rest: CSDoc = .empty
    for (text, operand) in operands.reversed() {
      rest = rest + " " + text + .group(.line + self.expr(operand, level + 1))
    }
    return .align(res + rest)
  }

  private func target(_ target: CSTarget) -> CSDoc {
    switch target {
      case .variable(let name):
        return self.name(name)
      case .index(let obj, let selector, _):
        return self.expr(obj, 13) + "[" + self.expr(selector, 0) + "]"
      case .member(let obj, let name, _):
        return self.expr(obj, 13) + "." + self.name(name)
      case .values(let vars, _):
        return self.variables(vars)
    }
  }

  private func forHeaders(_ headers: [CSForHeader]) -> CSDoc {
    return .concat(headers.map { .group(.line + self.forHeader($0)) })
  }

  private func forHeader(_ header: CSForHeader) -> CSDoc {
    let clauses = header.clauses.map { clause -> CSDoc in
      switch clause {
        case .collection(.single(let name), let coll, _):
          return self.name(name) + " in " + self.expr(coll, 1)
        case .collection(.pair(let first, let second), let coll, _):
          return "(" + self.name(first) + ", " + self.name(second) + ") in " +
                 self.expr(coll, 1)
        case .numeric(let name, let start, let kind, let bound, let step, _):
          var doc = self.name(name) + " from " + self.expr(start, 1)
          if let kind = kind, let bound = bound {
            doc = doc + " " + kind.rawValue + " " + self.expr(bound, 1)
          }
          if let step = step {
            doc = doc + " by " + self.expr(step, 1)
          }
          return doc
        case .step(let name, let initial, let next, _):
          return self.name(name) + " = " + self.expr(initial, 1) + " then " +
                 self.expr(next, 1)
      }
    }
    var res = "for " + .align(.join(clauses, "," + .line))
    if let test = header.test {
      res = res + .group(.line + (test.isWhile ? "while " : "until ") + self.expr(test.cond, 1))
    }
    if let filter = header.filter {
      res = res + .group(.line + "if " + self.expr(filter, 1))
    }
    return res
  }

  /// The cases of a `switch` or `match`.
  private func cases(_ head: CSDoc,
                     _ cases: [(CSPosition, CSDoc, [CSStatement])],
                     _ defaultBody: [CSStatement]?,
                     _ pos: CSPosition,
                     inline: Bool) -> CSDoc {
    let open = self.index(at: pos).flatMap { start -> Int? in
      var i = start
      while i < self.tokens.count && !self.tokens[i].isPunct("{") {
        i += 1
      }
      return i < self.tokens.count ? i : nil
    }
    let closer = open.flatMap { self.closerIndex[$0] }
    var all = cases
    if let body = defaultBody {
      // The position of `default` is not recorded
      all.append((self.defaultPos(open, closer) ?? pos, "default:", body))
    }
    let c = self.container(all.map { $0.0 }, closer: closer, takesComments: true)
    var docs: [CSDoc] = []
    var canBeInline = inline
    for (i, (_, head, body)) in all.enumerated() {
      let key = ItemKey(container: c, item: i)
      let bodyCloser = i + 1 < all.count ? self.index(at: all[i + 1].0) : closer
      let bodyDoc: CSDoc
      if body.count == 1 {
        let doc = self.statements(body, closer: bodyCloser)
        if case .expression(let e) = body[0] {
          bodyDoc = self.movableBody(e, doc)
        } else {
          bodyDoc = .group(.nest(self.indent, .line + doc))
        }
      } else if body.isEmpty {
        bodyDoc = .empty
      } else {
        canBeInline = false
        bodyDoc = .nest(self.indent, .hardline + self.statements(body, closer: bodyCloser))
      }
      if self.leading[key] != nil || self.trailing[key] != nil {
        canBeInline = false
      }
      docs.append(self.withItemComments(head + bodyDoc, key))
    }
    if self.closing[c] != nil {
      canBeInline = false
    }
    let content = CSDoc.join(docs, canBeInline ? .choice(flat: "; ", broken: .hardline)
                                               : .hardline)
    let closingDoc = self.closingComments(c, statements: true)
    if canBeInline {
      return .group(head + " " + .lineNest(0, "{" + .nest(self.indent, .line + content) +
                                              .line + "}"))
    }
    return head + " " + .lineNest(0, "{" + .nest(self.indent, .hardline + content + closingDoc) +
                                     .hardline + "}")
  }

  /// The position of the `default` of a switch or match whose cases are between the
  /// tokens at index `open` and `closer`.
  private func defaultPos(_ open: Int?, _ closer: Int?) -> CSPosition? {
    guard let open = open, let closer = closer else {
      return nil
    }
    var depth = 0
    for i in (open + 1)..<closer {
      let token = self.tokens[i]
      if token.kind == .punct {
        switch token.text {
          case "(", "[", "{", "#[", "#u8[", "#table[":
            depth += 1
          case ")", "]", "}":
            depth -= 1
          default:
            break
        }
      } else if depth == 0 && token.isKeyword("default") {
        return token.pos
      }
    }
    return nil
  }

  private func table(_ columns: [CSColumnSpec], _ rows: CSTableRows?) -> CSDoc {
    let header = CSDoc.join(columns.map { spec -> CSDoc in
      var doc: CSDoc
      if let token = self.token(at: spec.pos), token.kind == .ident || token.kind == .string {
        doc = .text(token.lexeme)
      } else if self.printer.isPlainIdentifier(spec.name) {
        doc = .text(spec.name)
      } else {
        doc = .text(self.printer.write(.makeString(spec.name)))
      }
      if let type = spec.type {
        doc = doc + ": " + self.name(type)
      }
      return doc
    }, ", ")
    guard let rows = rows else {
      return "#table[" + header + "]"
    }
    switch rows {
      case .rows(let all):
        let rowDocs = all.map { CSDoc.join($0.map { self.element($0) }, ", ") }
        return .group("#table[" + .align(header + ";" +
                                         .join(rowDocs.map { .line + $0 }, ";")) + "]")
      case .comprehension(let elem, let headers):
        return .group("#table[" + .align(header + ";" + .line + self.element(elem) +
                                         self.forHeaders(headers)) + "]")
    }
  }

  // MARK: - Patterns

  private func pattern(_ p: CSPattern) -> CSDoc {
    switch p {
      case .variable(let name):
        return self.name(name)
      case .literal(let value, let pos):
        return self.literal(value, pos)
      case .quoted(let value, let pos):
        return self.quote(value, pos)
      case .value(let e, _):
        return "(" + self.expr(e, 0) + ")"
      case .list(let patterns, let rest, _):
        var docs = patterns.map { self.pattern($0) }
        if let rest = rest {
          docs.append(self.name(rest) + "...")
        }
        return .group("[" + .align(.join(docs, "," + .line)) + "]")
      case .cons(let patterns, _):
        return .join(patterns.map { self.consOperand($0) }, " :: ")
      case .variant(let name, let args, _):
        return self.name(name) + .group("(" + .align(.join(args.map { self.pattern($0) },
                                                           "," + .line)) + ")")
      case .binding(let inner, let name, _):
        return self.pattern(inner) + " as " + self.name(name)
    }
  }

  private func consOperand(_ p: CSPattern) -> CSDoc {
    switch p {
      case .binding(_, _, _), .cons(_, _):
        // Not expressible without parentheses; patterns have no grouping
        return self.pattern(p)
      default:
        return self.pattern(p)
    }
  }

  // MARK: - Data

  private func datum(_ d: CSDatum) -> CSDoc {
    switch d {
      case .constant(let value):
        return .text(self.printer.write(value))
      case .list(let data):
        return .group("[" + .align(.join(data.map { self.datum($0) }, "," + .line)) + "]")
      case .pair(let head, let tail):
        var headDoc = self.datum(head)
        if case .pair(_, _) = head {
          headDoc = "(" + headDoc + ")"
        }
        return headDoc + " :: " + self.datum(tail)
      case .vector(let data):
        return .group("#[" + .align(.join(data.map { self.datum($0) }, "," + .line)) + "]")
      case .map(let entries):
        if entries.isEmpty {
          return .text("[:]")
        }
        return .group("[" + .align(.join(entries.map { self.datum($0.0) + ": " +
                                                       self.datum($0.1) }, "," + .line)) + "]")
    }
  }

  // MARK: - Dates

  static func dateLiteral(_ date: CSDate) -> String {
    var res = String(format: "#date[%04d-%02d-%02d", date.year, date.month, date.day)
    if let hour = date.hour {
      res += String(format: "T%02d:%02d", hour, date.minute ?? 0)
      if let second = date.second {
        res += String(format: ":%02d", second)
        if let nano = date.nanosecond, nano > 0 {
          var frac = String(format: "%09d", nano)
          while frac.hasSuffix("0") {
            frac.removeLast()
          }
          res += "." + frac
        }
      }
    }
    if let zone = date.zone {
      res += zone == "UTC" ? "Z" : " " + zone
    }
    return res + "]"
  }
}

///
/// Writes s-expressions in LispKit syntax, as LispKit's reader reads them.
///
enum CSSchemeWriter {
  static func write(_ expr: Expr) -> String {
    return expr.description
  }
}
