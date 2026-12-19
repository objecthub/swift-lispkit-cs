//
//  CSToLispKit.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation
import LispKit

///
/// `CSReadableTranslation` is the part of `CSTranslator` that is specific to readable
/// code. It records the source positions of the statements of every statement list, marks
/// the code of each statement, and reports constructs that have no readable LispKit form.
///
final class CSReadableTranslation {

  /// The source id of the positions that mark the code of statements
  static let markerSourceId: UInt16 = 0xFFF0

  /// The source range of a statement
  struct Span {
    let start: CSPosition
    let end: CSPosition
    let container: Int
    let index: Int
  }

  /// A list of statements: the indices of their spans and the range of the list
  struct Container {
    let spans: [Int]
    let start: CSPosition
    let end: CSPosition
  }

  private let tokens: [CSToken]
  private var tokenIndex: [CSPosition: Int] = [:]
  private let positions: CSSourcePrinter
  let diagnostics: CSDiagnostics
  private(set) var spans: [Span] = []
  private(set) var containers: [Container] = []
  /// The names of the core environment that the code uses
  var coreNames: Set<String> = []

  init(tokens: [CSToken], positions: CSSourcePrinter, diagnostics: CSDiagnostics) {
    self.tokens = tokens
    self.positions = positions
    self.diagnostics = diagnostics
    for (i, token) in tokens.enumerated() {
      self.tokenIndex[token.pos] = i
    }
  }

  /// Registers a list of statements and returns its container id.
  func container(_ statements: [CSStatement]) -> Int {
    let id = self.containers.count
    let starts = statements.map { self.positions.firstPos($0) }
    var spanIds: [Int] = []
    var end = CSPosition(line: Int.max, column: 0)
    for (i, start) in starts.enumerated() {
      let stop: Int
      if i + 1 < starts.count, let next = self.tokenIndex[starts[i + 1]] {
        stop = next
      } else if let first = self.tokenIndex[start] {
        stop = self.scanEnd(from: first)
        end = self.tokens[stop].pos
      } else {
        stop = self.tokens.count - 1
      }
      var last = stop - 1
      while last > 0 && self.tokens[last].kind == .punct && self.tokens[last].text == ";" {
        last -= 1
      }
      let stmtEnd = last >= 0 && self.tokens[last].pos >= start ? self.tokens[last].end : start
      spanIds.append(self.spans.count)
      self.spans.append(Span(start: start, end: stmtEnd, container: id, index: i))
    }
    var begin = CSPosition(line: 0, column: 0)
    if let first = starts.first, let i = self.tokenIndex[first], i > 0 {
      begin = self.tokens[i - 1].pos
    }
    self.containers.append(Container(spans: spanIds, start: begin, end: end))
    return id
  }

  /// The index of the token that ends the statement list containing the statement that
  /// starts with token `i`: a closing bracket, a `case` or `default`, or the end.
  private func scanEnd(from i: Int) -> Int {
    var depth = 0
    var j = i
    while j < self.tokens.count {
      let token = self.tokens[j]
      if token.kind == .eof {
        return j
      }
      if token.kind == .punct {
        switch token.text {
          case "(", "[", "{", "#[", "#u8[", "#table[":
            depth += 1
          case ")", "]", "}":
            if depth == 0 {
              return j
            }
            depth -= 1
          default:
            break
        }
      } else if depth == 0 && j > i && token.kind != .string &&
                (token.text == "case" || token.text == "default") {
        return j
      }
      j += 1
    }
    return self.tokens.count - 1
  }

  /// Marks `expr` as the code of statement `index` of container `container`.
  func mark(_ expr: Expr, container: Int, index: Int) -> Expr {
    return .syntax(CSReadableTranslation.marker(span: self.containers[container].spans[index]),
                   expr)
  }

  /// The position that marks the code of span `span`.
  static func marker(span: Int) -> SourcePosition {
    return SourcePosition(CSReadableTranslation.markerSourceId,
                          UInt16(span & 0xFFFF), UInt16(span >> 16))
  }

  /// Returns the span id of a marked expression and the expression.
  static func unmark(_ expr: Expr) -> (Int?, Expr) {
    if case .syntax(let pos, let e) = expr, pos.sourceId == CSReadableTranslation.markerSourceId {
      return (Int(pos.line) | (Int(pos.column) << 16), e)
    }
    return (nil, expr)
  }

  /// Reports constructs that are converted into their expansion.
  func check(_ expr: CSExpr) {
    switch expr {
      case .forLoop(_, _, _, let pos):
        self.warn("the `for` loop is converted into its expansion", pos)
      case .comprehension(_, _, _, let pos), .generatorCall(_, _, _, let pos),
           .mapComprehension(_, _, _, let pos):
        self.warn("the comprehension is converted into its expansion", pos)
      case .table(_, _, let pos):
        self.warn("the table literal is converted into its expansion", pos)
      case .call(_, let elems, let pos), .list(let elems, let pos), .vector(let elems, let pos),
           .bytevector(let elems, let pos), .tuple(let elems, let pos):
        if elems.contains(where: { $0.spread }) {
          self.warn("spread arguments are converted into their expansion", pos)
        }
      case .matchExpr(_, _, _, let pos):
        // Readable unless a pattern has no `(lispkit datatype)` form; the translator decides
        _ = pos
      default:
        break
    }
  }

  func warn(_ message: String, _ pos: CSPosition) {
    self.diagnostics.warning(message, at: pos)
  }
}

///
/// `CSToLispKit` converts CS code into readable LispKit code [M7]. The CS translator
/// produces the code in readable mode; this class simplifies it into idiomatic forms,
/// gives the temporaries of the translation readable names, attaches the comments of the
/// source to statements, and lays out the code.
///
final class CSToLispKit {

  private let context: Context
  private let symbols: SymbolTable
  /// The core environment, whose names temporaries must not shadow
  var core: CSCoreEnvironment? = nil
  private let options: CSFormatOptions
  private let tokens: [CSToken]
  private let comments: [CSComment]
  private var lines: [[Character]] = []
  private var readable: CSReadableTranslation! = nil

  /// Comments attached to spans and the comments before all code
  private var leading: [Int: [CSComment]] = [:]
  private var trailing: [Int: [CSComment]] = [:]
  private var closing: [Int: [CSComment]] = [:]
  private var unattached: [CSComment] = []

  init(context: Context, options: CSFormatOptions, tokens: [CSToken],
       comments: [CSComment], source: String) {
    self.context = context
    self.symbols = context.symbols
    self.options = options
    self.tokens = tokens
    self.comments = comments
    self.lines = source.split(separator: "\n", omittingEmptySubsequences: false).map {
      Array($0.hasSuffix("\r") ? $0.dropLast() : $0)
    }
  }

  /// Sets up `translator` for readable code.
  func prepare(_ translator: CSTranslator, positions: CSSourcePrinter) {
    self.readable = CSReadableTranslation(tokens: self.tokens, positions: positions,
                                          diagnostics: translator.diagnostics)
    translator.readable = self.readable
  }

  // MARK: - Entry points

  /// Lays out the readable code of a program.
  func program(_ exprs: [Expr], core: CSCoreEnvironment) -> String {
    self.attachComments()
    var exprs = self.finish(exprs)
    let layout = CSSchemeLayout(converter: self)
    var res: CSDoc = .empty
    for comment in self.unattached {
      res = res + self.comment(comment, trailing: false) + .hardline
    }
    // The libraries that the code needs in addition to those of a CS environment: they are
    // added to the first import declaration, or imported before the first form
    let libraries = self.libraries(core: core)
    if !libraries.isEmpty, let first = exprs.first {
      let (span, form) = CSReadableTranslation.unmark(first)
      let specs = libraries.map { Expr.makeList(Exprs($0.map(self.sym))) }
      if self.head(form) == "import" {
        let existing = self.elements(form).dropFirst()
        let added = specs.filter { spec in !existing.contains { $0 == spec } }
        let merged = Expr.makeList(Exprs([self.sym("import")] + existing + added))
        exprs[0] = span.map { .syntax(CSReadableTranslation.marker(span: $0), merged) } ?? merged
      } else {
        if let span = span, let comments = self.leading[span] {
          res = res + self.commentLines(comments, before: self.firstLine(of: span))
          self.leading[span] = nil
        }
        res = res + layout.doc(.makeList(Exprs([self.sym("import")] + specs)), last: false) +
              .blankline
      }
    }
    var prevEnd: Int? = nil
    for (i, expr) in exprs.enumerated() {
      let (span, _) = CSReadableTranslation.unmark(expr)
      if i > 0 {
        if let span = span, let prev = prevEnd,
           self.firstLine(of: span) - prev >= 2 {
          res = res + .blankline
        } else {
          res = res + .hardline
        }
      }
      res = res + layout.doc(expr, last: false)
      if let span = span {
        prevEnd = self.lastLine(of: span)
      }
    }
    var text = res.render(width: self.options.lineWidth)
    while text.hasSuffix("\n") {
      text.removeLast()
    }
    return text + "\n"
  }

  /// Lays out the readable code of a formula.
  func formula(_ expr: Expr) -> String {
    self.attachComments()
    let expr = self.finish([expr])[0]
    var res: CSDoc = .empty
    var after: [CSComment] = []
    for comment in self.unattached {
      if let first = self.tokens.first, comment.end <= first.pos {
        res = res + self.comment(comment, trailing: false) + .hardline
      } else {
        after.append(comment)
      }
    }
    res = res + CSSchemeLayout(converter: self).doc(expr, last: true)
    for comment in after {
      res = res + " " + self.comment(comment, trailing: true)
    }
    return res.render(width: self.options.lineWidth)
  }

  /// The libraries that the code needs in addition to those of a CS environment, in the
  /// order of the libraries of the core environment: a core name used by the code is
  /// needed if a CS environment does not bind it as the core environment does, e.g.
  /// `match`, which comes from `(lispkit datatype)`. It comes from the last library of the
  /// core environment that exports it, as later imports shadow earlier ones.
  private func libraries(core: CSCoreEnvironment) -> [[String]] {
    guard !self.readable.coreNames.isEmpty,
          let reference = try? CSContext.shared(in: self.context).makeEnvironment().environment,
          let coreEnv = core.env.environment else {
      return []
    }
    var needed: Set<String> = []
    for name in self.readable.coreNames {
      let sym = self.symbols.intern(name)
      if let value = reference[sym], let coreValue = coreEnv[sym], eqExpr(value, coreValue) {
        continue
      }
      needed.insert(name)
    }
    guard !needed.isEmpty else {
      return []
    }
    var sources: Set<String> = []
    for name in needed {
      let library = CSCoreEnvironment.libraries.last { library in
        (try? self.context.libraries.lookup(library))??.exported
          .contains { $0.identifier == name } ?? false
      }
      if let library = library {
        sources.insert(library.joined(separator: " "))
      }
    }
    return CSCoreEnvironment.libraries.filter { sources.contains($0.joined(separator: " ")) }
  }

  /// Simplifies the code and renames the temporaries.
  private func finish(_ exprs: [Expr]) -> [Expr] {
    var names: Set<String> = []
    for expr in exprs {
      self.collectNames(expr, &names)
    }
    // Temporaries get names that the code does not use and that the core environment does
    // not bind, e.g. not `loop`, which is a macro of `(lispkit iterate)`
    let core = self.core?.env.environment
    var renaming = Renaming(used: names) { name in
      core?[self.symbols.intern(name)] != nil
    }
    return exprs.map { self.rename(self.simplify($0), &renaming) }
  }

  // MARK: - Simplification

  private func sym(_ name: String) -> Expr {
    return .symbol(self.symbols.intern(name))
  }

  /// The name of the head symbol of a list, looking through markers.
  private func head(_ expr: Expr) -> String? {
    if case .pair(.symbol(let sym), _) = CSReadableTranslation.unmark(expr).1,
       sym === self.symbols.intern(sym.identifier) {
      return sym.identifier
    }
    return nil
  }

  private func elements(_ expr: Expr) -> [Expr] {
    var res: [Expr] = []
    var current = expr
    while case .pair(let car, let cdr) = current {
      res.append(car)
      current = cdr
    }
    return res
  }

  private func isProperList(_ expr: Expr) -> Bool {
    var current = expr
    while case .pair(_, let cdr) = current {
      current = cdr
    }
    return current.isNull
  }

  /// Rewrites the code into idiomatic forms: operator chains become one call, chains of
  /// `if` become `cond`, `if` with a sequence and no alternative becomes `when`, and
  /// definitions of variables at the start of `(let () …)` become `let*` bindings.
  func simplify(_ expr: Expr) -> Expr {
    switch expr {
      case .syntax(let pos, let e):
        if pos.sourceId == CSReadableTranslation.markerSourceId {
          return .syntax(pos, self.simplify(e))
        }
        return self.simplify(e)
      case .pair(.symbol(let sym), let rest):
        if sym === self.symbols.quote || !self.isProperList(rest) {
          return CSLispKitTranslator.strip(expr)
        }
        let args = self.elements(rest).map(self.simplify)
        return self.simplify(form: sym.identifier, .symbol(sym), args)
      case .pair(_, _):
        if self.isProperList(expr) {
          return .makeList(Exprs(self.elements(expr).map(self.simplify)))
        }
        return CSLispKitTranslator.strip(expr)
      default:
        return expr
    }
  }

  private func simplify(form name: String, _ head: Expr, _ args: [Expr]) -> Expr {
    func make(_ elems: [Expr]) -> Expr {
      return .makeList(Exprs(elems))
    }
    switch name {
      case "+", "*", "-", "/", "cs-append":
        // Left-nested chains: (+ (+ a b) c) is (+ a b c)
        if args.count == 2, self.head(args[0]) == name,
           case let inner = self.elements(args[0]), inner.count >= 3 {
          return make([head] + inner.dropFirst() + [args[1]])
        }
      case "??":
        // Right-nested chains: (?? a (?? b c)) is (?? a b c)
        if args.count == 2, self.head(args[1]) == name,
           CSReadableTranslation.unmark(args[1]).0 == nil {
          return make([head, args[0]] + self.elements(args[1]).dropFirst())
        }
      case "and", "or":
        var flat: [Expr] = []
        for arg in args {
          if self.head(arg) == name, CSReadableTranslation.unmark(arg).0 == nil {
            flat.append(contentsOf: self.elements(arg).dropFirst())
          } else {
            flat.append(arg)
          }
        }
        return make([head] + flat)
      case "begin":
        if args.count == 1 {
          return args[0]
        }
      case "if":
        if args.count == 3 {
          let alternative = CSReadableTranslation.unmark(args[2])
          if alternative.0 == nil, self.head(alternative.1) == "if" || self.head(alternative.1) == "cond" {
            let clause = make([args[0]] + self.sequence(args[1]))
            if self.head(alternative.1) == "cond" {
              return make([self.sym("cond"), clause] +
                          self.elements(alternative.1).dropFirst())
            }
            let inner = Array(self.elements(alternative.1).dropFirst())
            var clauses = [clause, make([inner[0]] + self.sequence(inner[1]))]
            if inner.count == 3 {
              clauses.append(make([self.sym("else")] + self.sequence(inner[2])))
            }
            return make([self.sym("cond")] + clauses)
          }
        } else if args.count == 2, self.head(args[1]) == "begin",
                  CSReadableTranslation.unmark(args[1]).0 == nil {
          return make([self.sym("when"), args[0]] + self.sequence(args[1]))
        }
      case "let", "let*":
        if name == "let", args.count >= 2, args[0].isNull {
          return self.letStar(head, Array(args.dropFirst()))
        }
        if name == "let*", self.elements(args[0]).count <= 1 {
          return make([self.sym("let"), args[0]] + self.splice(args.dropFirst()))
        }
        // A named let has two arguments before its body
        var start = 1
        if name == "let", case .symbol(_) = args[0] {
          start = 2
        }
        return make([head] + args.prefix(start) + self.splice(args.dropFirst(start)))
      case "lambda", "opt*-lambda", "letrec", "letrec*", "when", "unless", "while":
        if args.count >= 2 {
          return make([head, args[0]] + self.splice(args.dropFirst()))
        }
      case "define":
        if args.count >= 2, case .pair(_, _) = args[0] {
          return make([head, args[0]] + self.splice(args.dropFirst()))
        }
      case "match":
        if args.count >= 2 {
          let clauses = args.dropFirst().map { clause -> Expr in
            let parts = self.elements(clause)
            guard !parts.isEmpty, CSReadableTranslation.unmark(clause).0 == nil else {
              return clause
            }
            let bodyStart = parts.count > 2 && self.isSymbol(parts[1], "where") ? 3 : 1
            return make(Array(parts.prefix(bodyStart)) + self.splice(parts.dropFirst(bodyStart)))
          }
          return make([head, args[0]] + clauses)
        }
      default:
        break
    }
    return make([head] + args)
  }

  private func isSymbol(_ expr: Expr, _ name: String) -> Bool {
    if case .symbol(let sym) = expr {
      return sym.identifier == name
    }
    return false
  }

  /// A body in which the `begin` forms are spliced.
  private func splice(_ body: ArraySlice<Expr>) -> [Expr] {
    return body.flatMap(self.sequence)
  }

  /// The expressions of a `begin` form, or the expression itself. A `begin` form that is
  /// the code of a statement (a block) is spliced if no comments are attached to it.
  private func sequence(_ expr: Expr) -> [Expr] {
    let (span, form) = CSReadableTranslation.unmark(expr)
    if self.head(form) == "begin" && (span == nil || !self.hasComments(span!)) {
      return Array(self.elements(form).dropFirst())
    }
    return [expr]
  }

  private func hasComments(_ span: Int) -> Bool {
    return self.leading[span] != nil || self.trailing[span] != nil || self.closing[span] != nil
  }

  /// `(let () (define x e) … body …)` as `(let* ((x e) …) body …)` if the definitions are
  /// the variables at the start of the body, and their values are not procedures, which
  /// might refer to later definitions.
  private func letStar(_ head: Expr, _ body: [Expr]) -> Expr {
    var bindings: [Expr] = []
    var i = 0
    while i < body.count {
      let (span, form) = CSReadableTranslation.unmark(body[i])
      guard self.head(form) == "define" else {
        break
      }
      let parts = self.elements(form)
      guard parts.count == 3, case .symbol(_) = parts[1],
            !["lambda", "opt*-lambda"].contains(self.head(parts[2]) ?? "") else {
        return .makeList(Exprs([head, .null] + body))
      }
      let binding = Expr.makeList(parts[1], parts[2])
      bindings.append(span.map { .syntax(CSReadableTranslation.marker(span: $0), binding) } ??
                      binding)
      i += 1
    }
    let rest = Array(body[i...])
    if bindings.isEmpty || rest.isEmpty ||
       rest.contains(where: { self.head($0) == "define" || self.head($0) == "define-values" }) {
      return .makeList(Exprs([head, .null] + body))
    }
    return .makeList(Exprs([self.sym(bindings.count == 1 ? "let" : "let*"),
                            .makeList(Exprs(bindings))] + self.splice(rest[...])))
  }

  // MARK: - Renaming temporaries

  private struct Renaming {
    var used: Set<String>
    let isBound: (String) -> Bool
    var names: [ObjectIdentifier: String] = [:]

    init(used: Set<String>, isBound: @escaping (String) -> Bool) {
      self.used = used
      self.isBound = isBound
    }

    mutating func name(for sym: Symbol) -> String {
      if let name = self.names[ObjectIdentifier(sym)] {
        return name
      }
      var base = sym.identifier
      if base.hasPrefix("%") {
        base.removeFirst()
      }
      var name = base
      var n = 2
      while self.used.contains(name) || self.isBound(name) {
        name = "\(base)-\(n)"
        n += 1
      }
      self.used.insert(name)
      self.names[ObjectIdentifier(sym)] = name
      return name
    }
  }

  private func isInterned(_ sym: Symbol) -> Bool {
    return sym === self.symbols.intern(sym.identifier)
  }

  private func collectNames(_ expr: Expr, _ names: inout Set<String>) {
    switch expr {
      case .symbol(let sym):
        if self.isInterned(sym) {
          names.insert(sym.identifier)
        }
      case .pair(let car, let cdr):
        self.collectNames(car, &names)
        self.collectNames(cdr, &names)
      case .syntax(_, let e):
        self.collectNames(e, &names)
      default:
        break
    }
  }

  private func rename(_ expr: Expr, _ renaming: inout Renaming) -> Expr {
    switch expr {
      case .symbol(let sym):
        if self.isInterned(sym) {
          return expr
        }
        return .symbol(self.symbols.intern(renaming.name(for: sym)))
      case .pair(let car, let cdr):
        return .pair(self.rename(car, &renaming), self.rename(cdr, &renaming))
      case .syntax(let pos, let e):
        return .syntax(pos, self.rename(e, &renaming))
      default:
        return expr
    }
  }

  // MARK: - Comments

  /// Attaches every comment to a statement: comments within a statement and comments on
  /// their own line before a statement lead it; a comment after a statement on its last
  /// line trails it; comments after the last statement of a list close it.
  private func attachComments() {
    let spans = self.readable.spans
    let containers = self.readable.containers
    for comment in self.comments {
      var best: (isSpan: Bool, id: Int, size: Int)? = nil
      func size(_ start: CSPosition, _ end: CSPosition) -> Int {
        return end.line == Int.max ? Int.max
                                   : (end.line - start.line) * 10000 + end.column - start.column
      }
      for (id, span) in spans.enumerated() where span.start <= comment.pos && comment.pos < span.end {
        let s = size(span.start, span.end)
        if best == nil || s < best!.size {
          best = (true, id, s)
        }
      }
      for (id, container) in containers.enumerated()
        where container.start <= comment.pos && comment.pos <= container.end {
        let s = size(container.start, container.end)
        if best == nil || s < best!.size {
          best = (false, id, s)
        }
      }
      guard let found = best else {
        self.unattached.append(comment)
        continue
      }
      if found.isSpan {
        self.leading[found.id, default: []].append(comment)
        continue
      }
      let ids = containers[found.id].spans
      let prev = ids.last { spans[$0].end <= comment.pos }
      let next = ids.first { spans[$0].start > comment.pos }
      if let prev = prev, spans[prev].end.line == comment.pos.line {
        self.trailing[prev, default: []].append(comment)
      } else if let next = next {
        self.leading[next, default: []].append(comment)
      } else if let prev = prev {
        self.closing[prev, default: []].append(comment)
      } else {
        self.unattached.append(comment)
      }
    }
  }

  func leadingComments(_ span: Int) -> [CSComment] {
    return self.leading[span] ?? []
  }

  func trailingComments(_ span: Int) -> [CSComment] {
    return self.trailing[span] ?? []
  }

  func closingComments(_ span: Int) -> [CSComment] {
    return self.closing[span] ?? []
  }

  func firstLine(of span: Int) -> Int {
    return self.readable.spans[span].start.line
  }

  func lastLine(of span: Int) -> Int {
    return self.readable.spans[span].end.line
  }

  /// Comments on their own lines, each followed by a line break; blank lines between them
  /// and before line `before` are kept.
  func commentLines(_ comments: [CSComment], before: Int?) -> CSDoc {
    var res: CSDoc = .empty
    for (i, comment) in comments.enumerated() {
      res = res + self.comment(comment, trailing: false)
      let next = i + 1 < comments.count ? comments[i + 1].pos.line : before
      if let next = next, next - comment.end.line >= 2 {
        res = res + .blankline
      } else {
        res = res + .hardline
      }
    }
    return res
  }

  /// A comment in LispKit syntax: `// x` becomes `;; x`, or `; x` at the end of a line, and
  /// `/* x */` becomes `#| x |#`.
  func comment(_ comment: CSComment, trailing: Bool) -> CSDoc {
    var text = self.source(from: comment.pos, to: comment.end)
    if comment.isBlock {
      text = text.replacingOccurrences(of: "/*", with: "#|")
                 .replacingOccurrences(of: "*/", with: "|#")
      return .verbatim(text)
    }
    var slashes = 0
    while text.hasPrefix("/") {
      text.removeFirst()
      slashes += 1
    }
    let semicolons = trailing ? max(1, slashes - 1) : slashes
    return .text(String(repeating: ";", count: semicolons) + text) + .breakParent
  }

  private func source(from start: CSPosition, to end: CSPosition) -> String {
    var res = ""
    var line = start.line
    var col = start.column
    while line <= end.line && line - 1 < self.lines.count {
      let chars = self.lines[line - 1]
      let last = line == end.line ? min(end.column - 1, chars.count) : chars.count
      if col - 1 < last {
        res += String(chars[(col - 1)..<last])
      }
      if line < end.line {
        res += "\n"
      }
      line += 1
      col = 1
    }
    return res
  }
}

///
/// `CSSchemeLayout` lays out LispKit code in the usual style: a form fits on one line, or
/// the body of a binding form is indented by two columns and the arguments of other forms
/// are aligned with the first argument.
///
final class CSSchemeLayout {

  /// The converter whose comments are attached to the code, if any
  private unowned(unsafe) let converter: CSToLispKit?
  private let indent = 2

  /// The number of arguments that stay on the line of a binding form; the others are its
  /// body
  private static let bodyForms: [String: Int] = [
    "define": 1, "define-values": 1, "define-pattern": 1, "define-syntax": 1,
    "define-record-type": 3, "define-datatype": 2, "lambda": 1, "opt*-lambda": 1,
    "let": 1, "let*": 1, "letrec": 1, "letrec*": 1, "let-values": 1, "let*-values": 1,
    "when": 1, "unless": 1, "while": 1, "match": 1, "guard": 1, "do": 2, "case": 1,
    "parameterize": 1, "begin": 0, "dynamic-wind": 0, "call-with-current-continuation": 0,
    "import": 0
  ]

  private static let prefixes: [String: String] = [
    "quote": "'", "quasiquote": "`", "unquote": ",", "unquote-splicing": ",@"
  ]

  init(converter: CSToLispKit?) {
    self.converter = converter
  }

  /// The document of `expr`; `last` tells whether a closing parenthesis follows it, in
  /// which case its comments go before it.
  func doc(_ expr: Expr, last: Bool) -> CSDoc {
    let (span, e) = CSReadableTranslation.unmark(expr)
    guard let span = span, let converter = self.converter else {
      return self.form(e)
    }
    var res: CSDoc = .empty
    var after = converter.trailingComments(span) + converter.closingComments(span)
    var before = converter.leadingComments(span)
    if last {
      before += after
      after = []
    }
    res = res + converter.commentLines(before, before: converter.firstLine(of: span))
    res = res + self.form(e)
    let trailing = converter.trailingComments(span)
    for comment in after {
      if trailing.contains(where: { $0.pos == comment.pos }) {
        res = res + " " + converter.comment(comment, trailing: true)
      } else {
        res = res + .hardline + converter.comment(comment, trailing: false)
      }
    }
    return res
  }

  /// The source lines of a marked expression.
  private func lines(_ expr: Expr) -> (Int, Int)? {
    guard let span = CSReadableTranslation.unmark(expr).0, let converter = self.converter else {
      return nil
    }
    return (converter.firstLine(of: span), converter.lastLine(of: span))
  }

  private func form(_ expr: Expr) -> CSDoc {
    switch expr {
      case .pair(let head, let tail):
        var elems: [Expr] = [head]
        var current = tail
        while case .pair(let car, let cdr) = current {
          elems.append(car)
          current = cdr
        }
        guard current.isNull else {
          // An improper list
          let docs = elems.map { self.doc($0, last: false) }
          return .group("(" + .align(.join(docs, .line) + .line + "." + .line +
                                     self.doc(current, last: true)) + ")")
        }
        if case .symbol(let sym) = head, elems.count == 2,
           let prefix = CSSchemeLayout.prefixes[sym.identifier] {
          return .text(prefix) + self.doc(elems[1], last: true)
        }
        return self.list(elems)
      case .syntax(_, let e):
        return self.form(e)
      default:
        return .text(expr.description)
    }
  }

  /// The documents of `elems`, each with the separator before it (a line break, or a
  /// blank line between statements that are separated by one in the source); `where` and
  /// the expression after it stay with the element before them.
  private func items(_ elems: ArraySlice<Expr>, last: Bool) -> [(CSDoc, CSDoc)] {
    var docs: [(CSDoc, CSDoc)] = []
    var prevLine: Int? = nil
    var i = elems.startIndex
    while i < elems.endIndex {
      let isLast = last && i == elems.endIndex - 1
      if case .symbol(let sym) = elems[i], sym.identifier == "where", !docs.isEmpty,
         i + 1 < elems.endIndex {
        let isLastExpr = last && i + 1 == elems.endIndex - 1
        docs[docs.count - 1].1 = docs[docs.count - 1].1 +
          .group(.nest(self.indent, .line + "where " + self.doc(elems[i + 1], last: isLastExpr)))
        i += 2
        continue
      }
      let doc = self.doc(elems[i], last: isLast)
      var separator: CSDoc = .line
      if let (first, end) = self.lines(elems[i]) {
        if let prev = prevLine, first - prev >= 2, !docs.isEmpty {
          separator = .choice(flat: " ", broken: .blankline)
        }
        prevLine = end
      } else {
        prevLine = nil
      }
      docs.append((separator, doc))
      i += 1
    }
    return docs
  }

  /// Joins documents with their separators.
  private func join(_ docs: [(CSDoc, CSDoc)]) -> CSDoc {
    var res: CSDoc = .empty
    for (i, (separator, doc)) in docs.enumerated() {
      res = i == 0 ? doc : res + separator + doc
    }
    return res
  }

  private func list(_ elems: [Expr]) -> CSDoc {
    let head = elems[0]
    if case .symbol(let sym) = head {
      let name = sym.identifier
      if let count = CSSchemeLayout.bodyForms[name] {
        var distinguished = count
        // A named let
        if name == "let", elems.count > 2, case .symbol(_) = elems[1] {
          distinguished = 2
        }
        if elems.count - 1 >= distinguished {
          // The clauses of `match` and `guard` are on separate lines
          let broken = (name == "match" && elems.count > 3)
          let args = self.items(elems[1..<(1 + distinguished)], last: elems.count == 1 + distinguished)
          let body = self.items(elems[(1 + distinguished)...], last: true)
          var first: CSDoc = "(" + .text(head.description)
          if !args.isEmpty {
            first = first + " " + .align(self.join(args))
          }
          return .group(.group(first) +
                        .nest(self.indent, .concat(body.map { $0.0 + $0.1 })) + ")",
                        broken: broken)
        }
      }
      let args = self.items(elems[1...], last: true)
      if args.isEmpty {
        return "(" + .text(head.description) + ")"
      }
      if name == "cond" {
        return .group("(cond " + .align(self.join(args)) + ")", broken: args.count > 1)
      }
      if name.count <= 24 {
        return .group("(" + .text(head.description) + " " + .align(self.join(args)) + ")")
      }
      return .group("(" + .align(.text(head.description) +
                                 .nest(1, .concat(args.map { $0.0 + $0.1 }))) + ")")
    }
    let docs = self.items(elems[...], last: true)
    return .group("(" + .align(self.join(docs)) + ")")
  }
}
