//
//  CSFromLispKit.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation
import LispKit

///
/// `CSLispKitShape` finds the source ranges of the data of LispKit code and its comments.
/// LispKit's reader returns the data without comments and without end positions, so the
/// conversion into CS syntax reads the code a second time with this scanner: its nodes
/// correspond to the data of LispKit's reader.
///
struct CSLispKitShape {

  /// The source range of a datum; `children` are the elements of a list or vector, or the
  /// datum of a quote prefix
  final class Node {
    let start: CSPosition
    var end: CSPosition
    var children: [Node] = []
    var isList = false

    init(start: CSPosition) {
      self.start = start
      self.end = start
    }
  }

  /// A comment: its range and its text
  struct Comment {
    let pos: CSPosition
    let end: CSPosition
    let text: String
    let isBlock: Bool
  }

  private let chars: [Character]
  private var i = 0
  private var line = 1
  private var column = 1
  private(set) var nodes: [Node] = []
  private(set) var comments: [Comment] = []
  /// The end of the source
  private(set) var end = CSPosition(line: 1, column: 1)

  init(source: String) {
    self.chars = Array(source)
    while self.skipSpace(), let node = self.datum() {
      self.nodes.append(node)
    }
    self.end = self.position
  }

  private var position: CSPosition {
    return CSPosition(line: self.line, column: self.column)
  }

  private var current: Character? {
    return self.i < self.chars.count ? self.chars[self.i] : nil
  }

  private func peek(_ n: Int = 1) -> Character? {
    return self.i + n < self.chars.count ? self.chars[self.i + n] : nil
  }

  private mutating func advance() {
    if self.current == "\n" {
      self.line += 1
      self.column = 1
    } else {
      self.column += 1
    }
    self.i += 1
  }

  /// Skips whitespace and comments; returns false at the end of the input.
  private mutating func skipSpace() -> Bool {
    while let ch = self.current {
      if ch.isWhitespace {
        self.advance()
      } else if ch == ";" {
        let start = self.position
        var text = ""
        while let c = self.current, c != "\n" {
          text.append(c)
          self.advance()
        }
        self.comments.append(Comment(pos: start, end: self.position, text: text, isBlock: false))
      } else if ch == "#" && self.peek() == "|" {
        let start = self.position
        var text = ""
        var depth = 0
        while let c = self.current {
          if c == "#" && self.peek() == "|" {
            depth += 1
            text += "#|"
            self.advance()
            self.advance()
          } else if c == "|" && self.peek() == "#" {
            depth -= 1
            text += "|#"
            self.advance()
            self.advance()
            if depth == 0 {
              break
            }
          } else {
            text.append(c)
            self.advance()
          }
        }
        self.comments.append(Comment(pos: start, end: self.position, text: text, isBlock: true))
      } else if ch == "#" && self.peek() == ";" {
        self.advance()
        self.advance()
        _ = self.skipSpace()
        _ = self.datum()
      } else {
        return true
      }
    }
    return false
  }

  private func isDelimiter(_ ch: Character?) -> Bool {
    guard let ch = ch else {
      return true
    }
    return ch.isWhitespace || "()[]\";|".contains(ch)
  }

  /// Scans one datum.
  private mutating func datum() -> Node? {
    guard let ch = self.current else {
      return nil
    }
    let node = Node(start: self.position)
    switch ch {
      case "(", "[":
        self.advance()
        self.elements(node)
      case "#" where self.peek() == "(":
        self.advance()
        self.advance()
        self.elements(node)
      case "#" where self.peek() == "u" && self.peek(2) == "8" && self.peek(3) == "(":
        for _ in 0..<4 {
          self.advance()
        }
        self.elements(node)
      case "'", "`", ",":
        self.advance()
        if ch == "," && self.current == "@" {
          self.advance()
        }
        _ = self.skipSpace()
        if let child = self.datum() {
          node.children = [child]
        }
      case "\"", "|":
        self.advance()
        while let c = self.current, c != ch {
          if c == "\\" {
            self.advance()
          }
          self.advance()
        }
        self.advance()
      case "#" where self.peek() == "\\":
        self.advance()
        self.advance()
        self.advance()
        while !self.isDelimiter(self.current) {
          self.advance()
        }
      case ")", "]":
        // An unbalanced closing parenthesis
        self.advance()
      default:
        while !self.isDelimiter(self.current) {
          self.advance()
        }
    }
    node.end = self.position
    return node
  }

  private mutating func elements(_ node: Node) {
    node.isList = true
    while self.skipSpace() {
      if self.current == ")" || self.current == "]" {
        self.advance()
        return
      }
      if self.current == "." && self.isDelimiter(self.peek()) {
        self.advance()
        continue
      }
      if let child = self.datum() {
        node.children.append(child)
      }
    }
  }
}

///
/// `CSFromLispKit` converts LispKit code into CS code [M7]. It reads the code with LispKit's
/// reader and builds a CS syntax tree from it, which `CSSourcePrinter` prints. Forms that
/// have no CS counterpart, such as macro definitions, are embedded as s-expressions with
/// `@( … )`, and a warning is reported. A form is converted only if its keyword means in
/// the code what it means in CS: it is not defined or bound by the code, and it refers to
/// the same binding as in the core environment of CS.
///
/// Comments between definitions and statements are kept; comments within expressions move
/// before their statement.
///
final class CSFromLispKit {

  private let cs: CSContext
  private let symbols: SymbolTable
  private let referencesEnabled: Bool
  let diagnostics = CSDiagnostics()

  /// The environment in which the code is understood: a CS environment with the imports
  /// of the code
  private var reference: Environment? = nil
  /// The names that the code defines at the top level or with macros
  private var defined: Set<String> = []
  private var comments: [CSLispKitShape.Comment] = []
  private var used: [Bool] = []
  /// The position of the statement that is converted
  private var pos = CSPosition(line: 1, column: 1)
  private var nextLine = 1
  /// The comments of the converted statements, for `CSSourcePrinter`
  private(set) var external: [CSPosition: CSSourcePrinter.ExternalComments] = [:]

  init(cs: CSContext, referencesEnabled: Bool) {
    self.cs = cs
    self.symbols = cs.context.symbols
    self.referencesEnabled = referencesEnabled
  }

  // MARK: - Entry points

  /// Converts a program; `data` are the data returned by LispKit's reader.
  func program(_ data: [Expr], shape: CSLispKitShape) -> [CSStatement] {
    self.comments = shape.comments
    self.used = Array(repeating: false, count: shape.comments.count)
    let data = data.map(CSLispKitTranslator.strip)
    self.setUpEnvironment(data)
    var forms: [(Expr, CSLispKitShape.Node?)] = []
    for (i, datum) in data.enumerated() {
      forms.append((datum, i < shape.nodes.count ? shape.nodes[i] : nil))
    }
    return self.body(forms, end: shape.end, scope: [], topLevel: true)
  }

  /// Converts a formula.
  func formula(_ datum: Expr, shape: CSLispKitShape) -> CSExpr {
    self.comments = shape.comments
    self.used = Array(repeating: false, count: shape.comments.count)
    self.setUpEnvironment([])
    return self.expr(CSLispKitTranslator.strip(datum), shape.nodes.first, [])
  }

  /// Creates the environment in which names are looked up, with the imports of the code,
  /// and collects the names that the code defines at the top level.
  private func setUpEnvironment(_ data: [Expr]) {
    guard let env = try? self.cs.makeEnvironment(), let environment = env.environment else {
      return
    }
    for datum in data {
      let elems = self.elements(datum)
      if self.isSymbol(elems.first, "import") {
        for spec in elems.dropFirst() {
          if let set = ImportSet(spec, in: self.cs.context) {
            _ = self.cs.context.evaluator.execute { _ in
              try environment.import(set)
              return .void
            }
          }
        }
      }
    }
    self.reference = environment
    var defined: Set<String> = []
    for datum in data {
      self.collectDefinitions(datum, &defined)
      let elems = self.elements(datum)
      if self.isSymbol(elems.first, "define-syntax"), let name = elems[safe: 1].flatMap(self.symbolName) {
        self.macros.insert(name)
      }
    }
    self.defined = defined
  }

  private func collectDefinitions(_ datum: Expr, _ names: inout Set<String>) {
    let elems = self.elements(datum)
    guard case .some(.symbol(let head)) = elems.first, elems.count >= 2 else {
      return
    }
    switch head.identifier {
      case "define", "define-values", "define-syntax", "define-pattern":
        if case .pair(let name, _) = elems[1] {
          // A procedure definition: only its name, not its parameters
          self.collectNames(name, &names)
        } else {
          self.collectNames(elems[1], &names)
        }
      case "define-record-type":
        // The type, the constructor, the predicate, the accessors and modifiers
        if case .pair(let type, _) = elems[1] {
          self.collectNames(type, &names)
        } else {
          self.collectNames(elems[1], &names)
        }
        if elems.count > 2, case .pair(let constructor, _) = elems[2] {
          self.collectNames(constructor, &names)
        } else if elems.count > 2 {
          self.collectNames(elems[2], &names)
        }
        for elem in elems.dropFirst(3) {
          if case .pair(_, let procs) = elem {
            self.collectNames(procs, &names)
          } else {
            self.collectNames(elem, &names)
          }
        }
      case "define-datatype":
        // The type, the predicate and the constructors
        for (i, elem) in elems.enumerated().dropFirst() {
          if i <= 2 {
            self.collectNames(elem, &names)
          } else if case .pair(let constructor, _) = elem, !self.isSymbol(elems[i - 1], "where") {
            self.collectNames(constructor, &names)
          }
        }
      case "begin":
        for elem in elems.dropFirst() {
          self.collectDefinitions(elem, &names)
        }
      default:
        break
    }
  }

  private func collectNames(_ expr: Expr, _ names: inout Set<String>) {
    switch expr {
      case .symbol(let sym):
        names.insert(sym.identifier)
      case .pair(let car, let cdr):
        self.collectNames(car, &names)
        self.collectNames(cdr, &names)
      default:
        break
    }
  }

  // MARK: - Helpers

  private func elements(_ expr: Expr) -> [Expr] {
    var res: [Expr] = []
    var current = expr
    while case .pair(let car, let cdr) = current {
      res.append(car)
      current = cdr
    }
    return res
  }

  /// The tail of a list after its elements.
  private func tail(_ expr: Expr) -> Expr {
    var current = expr
    while case .pair(_, let cdr) = current {
      current = cdr
    }
    return current
  }

  private func isProperList(_ expr: Expr) -> Bool {
    return self.tail(expr).isNull
  }

  private func isSymbol(_ expr: Expr?, _ name: String) -> Bool {
    if case .some(.symbol(let sym)) = expr {
      return sym.identifier == name
    }
    return false
  }

  private func symbolName(_ expr: Expr) -> String? {
    if case .symbol(let sym) = expr {
      return sym.identifier
    }
    return nil
  }

  private func name(_ name: String) -> CSName {
    return CSName(name, self.pos)
  }

  /// Returns true if `name` refers to the same binding in the code as in the core
  /// environment of CS, so that a form with this keyword or a call of this procedure can
  /// be converted.
  private func isCore(_ name: String, _ scope: Set<String>) -> Bool {
    guard !scope.contains(name), !self.defined.contains(name),
          let reference = self.reference,
          let core = self.cs.core.env.environment else {
      return false
    }
    let sym = self.symbols.intern(name)
    guard let value = reference[sym], let coreValue = core[sym] else {
      return false
    }
    return eqExpr(value, coreValue)
  }

  /// Is `name` bound to a special form or macro in the code?
  private func isSyntax(_ name: String, _ scope: Set<String>) -> Bool {
    guard !scope.contains(name) else {
      return false
    }
    if let reference = self.reference, let value = reference[self.symbols.intern(name)] {
      switch value {
        case .special(_):
          return true
        default:
          return false
      }
    }
    return false
  }

  /// All symbols in `expr`, as an approximation of its free variables.
  private func symbols(in expr: Expr) -> Set<String> {
    var names: Set<String> = []
    self.collectNames(expr, &names)
    return names
  }

  /// Embeds `datum` as an s-expression and reports it.
  private func embed(_ datum: Expr, _ node: CSLispKitShape.Node?, _ what: String) -> CSExpr {
    self.diagnostics.warning("\(what) has no CS form; it is embedded with `@( … )`",
                             at: node?.start ?? self.pos)
    return .sexpr(datum, self.pos)
  }

  /// Returns the name of the head symbol of `datum` if it is a form whose keyword means
  /// what it means in CS.
  private func keyword(_ elems: [Expr], _ scope: Set<String>) -> String? {
    guard case .some(.symbol(let sym)) = elems.first, self.isCore(sym.identifier, scope) else {
      return nil
    }
    return sym.identifier
  }

  // MARK: - Comments

  /// The unused comments in the range from `start` to `end` (exclusive), as CS comments;
  /// they are marked as used.
  private func takeComments(from start: CSPosition, to end: CSPosition) -> [CSLispKitShape.Comment] {
    var res: [CSLispKitShape.Comment] = []
    for (i, comment) in self.comments.enumerated()
      where !self.used[i] && start <= comment.pos && comment.pos < end {
      self.used[i] = true
      res.append(comment)
    }
    return res
  }

  /// A comment in CS syntax: `;; x` becomes `// x`, and `#| x |#` becomes `/* x */`.
  private func csComment(_ comment: CSLispKitShape.Comment) -> String {
    var text = comment.text
    if comment.isBlock {
      return text.replacingOccurrences(of: "#|", with: "/*")
                 .replacingOccurrences(of: "|#", with: "*/")
    }
    while text.hasPrefix(";") {
      text.removeFirst()
    }
    return "//" + text
  }

  // MARK: - Bodies

  /// Converts a sequence of forms into statements: a body, or the program if `topLevel`
  /// is true. `end` is the end of the enclosing form.
  private func body(_ forms: [(Expr, CSLispKitShape.Node?)],
                    end: CSPosition?,
                    scope: Set<String>,
                    topLevel: Bool = false) -> [CSStatement] {
    var scope = scope
    if !topLevel {
      // The definitions of a body are visible in all of its forms
      for (form, _) in forms {
        var names: Set<String> = []
        self.collectDefinitions(form, &names)
        scope.formUnion(names)
      }
    }
    var statements: [CSStatement] = []
    var prevEnd: CSPosition? = nil
    var prevPos: CSPosition? = nil
    let outer = self.pos
    var skip = 0
    for (index, (form, node)) in forms.enumerated() {
      if skip > 0 {
        // A form that belongs to the definition before it
        skip -= 1
        if let node = node {
          prevEnd = node.end
        }
        continue
      }
      self.pos = CSPosition(line: self.nextLine, column: 1)
      self.nextLine += 1
      var ext = CSSourcePrinter.ExternalComments()
      if let node = node {
        let start = prevEnd ?? CSPosition(line: 0, column: 0)
        var lastEnd: CSPosition? = nil
        for comment in self.takeComments(from: start, to: node.start) {
          if let prevEnd = prevEnd, let prevPos = prevPos, comment.pos.line == prevEnd.line {
            self.external[prevPos, default: .init()].trailing.append(self.csComment(comment))
          } else {
            // An empty string stands for a blank line
            if let last = lastEnd, comment.pos.line - last.line >= 2 {
              ext.leading.append("")
            }
            ext.leading.append(self.csComment(comment))
            lastEnd = comment.end
          }
        }
        if let last = lastEnd, node.start.line - last.line >= 2 {
          ext.leading.append("")
        }
        if let prevEnd = prevEnd {
          let firstLine = self.comments.first { $0.pos >= prevEnd && $0.pos < node.start &&
                                                $0.pos.line > prevEnd.line }?.pos.line ??
                          node.start.line
          ext.blankBefore = firstLine - prevEnd.line >= 2
        }
      }
      var converted: [CSStatement]
      if let (record, count) = self.record(forms[index...].map { $0.0 }, scope) {
        converted = [.definition(record)]
        skip = count - 1
      } else {
        converted = self.statements(form, node, scope, topLevel: topLevel)
        if case .some(.definition(.datatype(let name, _, _))) = converted.first,
           index + 1 < forms.count, self.isRegistration(forms[index + 1].0, "<\(name.name)>",
                                                        "cs-register-datatype!", scope) {
          skip = 1
        }
      }
      if let node = node {
        // Comments within the form that no inner statement took move before it
        ext.leading += self.takeComments(from: node.start, to: node.end).map(self.csComment)
        prevEnd = node.end
      }
      if !converted.isEmpty {
        let first = self.pos
        if var existing = self.external[first] {
          existing.leading = ext.leading + existing.leading
          existing.blankBefore = ext.blankBefore
          self.external[first] = existing
        } else {
          self.external[first] = ext
        }
        prevPos = first
        statements.append(contentsOf: converted)
      }
    }
    if let end = end, let prevPos = prevPos, let prevEnd = prevEnd {
      for comment in self.takeComments(from: prevEnd, to: end) {
        if comment.pos.line == prevEnd.line {
          self.external[prevPos, default: .init()].trailing.append(self.csComment(comment))
        } else {
          self.external[prevPos, default: .init()].closing.append(self.csComment(comment))
        }
      }
    }
    self.pos = outer
    return statements
  }

  /// Is `form` a definition `(define x (proc type …))`, e.g. the registration of a datatype?
  private func isRegistration(_ form: Expr, _ type: String, _ proc: String,
                              _ scope: Set<String>) -> Bool {
    let elems = self.elements(form)
    guard self.keyword(elems, scope) == "define", elems.count == 3,
          case .symbol(_) = elems[1] else {
      return false
    }
    let call = self.elements(elems[2])
    return call.count >= 2 && self.isSymbol(call[0], proc) && self.isSymbol(call[1], type)
  }

  /// The forms that a CS record translates to, as a record definition, and their number:
  /// `(define-record-type (<R> parent) make R? (field accessor [modifier]) …)`,
  /// `(define R (cs-record-constructor <R> make 'R))` and
  /// `(define x (cs-register-record! <R> '(mutable-field …)))`.
  private func record(_ forms: [Expr], _ scope: Set<String>) -> (CSDefinition, Int)? {
    guard forms.count >= 3 else {
      return nil
    }
    let elems = self.elements(forms[0])
    guard self.keyword(elems, scope) == "define-record-type", elems.count >= 4,
          self.isProperList(forms[0]) else {
      return nil
    }
    let header = self.elements(elems[1])
    guard header.count == 2, let type = self.symbolName(header[0]), type.hasPrefix("<"),
          type.hasSuffix(">"), let make = self.symbolName(elems[2]),
          let pred = self.symbolName(elems[3]) else {
      return nil
    }
    let name = String(type.dropFirst().dropLast())
    var parent: CSName? = nil
    if let p = self.symbolName(header[1]) {
      parent = self.name(p)
    } else if header[1] != .false {
      return nil
    }
    guard pred == name + "?" else {
      return nil
    }
    var fields: [CSField] = []
    for spec in elems.dropFirst(4) {
      let parts = self.elements(spec)
      guard parts.count == 2 || parts.count == 3, let field = self.symbolName(parts[0]) else {
        return nil
      }
      fields.append(CSField(name: self.name(field), mutable: parts.count == 3))
    }
    // The constructor
    let constructor = self.elements(forms[1])
    guard self.keyword(constructor, scope) == "define", constructor.count == 3,
          self.isSymbol(constructor[1], name) else {
      return nil
    }
    let call = self.elements(constructor[2])
    guard call.count == 4, self.isSymbol(call[0], "cs-record-constructor"),
          self.isSymbol(call[1], type), self.isSymbol(call[2], make),
          self.quotedSymbol(call[3]) == name,
          self.isRegistration(forms[2], type, "cs-register-record!", scope) else {
      return nil
    }
    return (.record(self.name(name), fields, parent, self.pos), 3)
  }

  /// Converts a form of a body into statements; `begin` at the top level is spliced.
  private func statements(_ form: Expr,
                          _ node: CSLispKitShape.Node?,
                          _ scope: Set<String>,
                          topLevel: Bool) -> [CSStatement] {
    let elems = self.elements(form)
    if topLevel, self.keyword(elems, scope) == "begin", self.isProperList(form) {
      var res: [CSStatement] = []
      for (i, elem) in elems.dropFirst().enumerated() {
        res.append(contentsOf: self.statements(elem, node?.children[safe: i + 1], scope,
                                               topLevel: true))
      }
      return res
    }
    if let definition = self.definition(form, node, scope) {
      return [.definition(definition)]
    }
    if self.isSymbol(elems.first, "import"), topLevel, let sets = self.importSets(elems) {
      return [.importDecl(sets, self.pos)]
    }
    return [.expression(self.expr(form, node, scope))]
  }

  /// The forms of a body with their nodes, starting at element `from` of `form`.
  private func forms(_ form: Expr, _ node: CSLispKitShape.Node?,
                     from: Int) -> [(Expr, CSLispKitShape.Node?)] {
    let elems = self.elements(form)
    var res: [(Expr, CSLispKitShape.Node?)] = []
    for i in from..<max(from, elems.count) {
      res.append((elems[i], node?.children[safe: i]))
    }
    return res
  }

  /// A body as an expression: a single expression, or a block.
  private func bodyExpr(_ form: Expr, _ node: CSLispKitShape.Node?, from: Int,
                        _ scope: Set<String>) -> CSExpr {
    let forms = self.forms(form, node, from: from)
    if forms.count == 1 {
      // A body that is a `let` becomes a block with definitions
      if let block = self.letBlock(forms[0].0, forms[0].1, scope) {
        return block
      }
      if self.definition(forms[0].0, nil, scope, dryRun: true) == nil {
        return self.expr(forms[0].0, forms[0].1, scope)
      }
    }
    return .block(self.body(forms, end: node?.end, scope: scope), self.pos)
  }

  // MARK: - Definitions

  private func parameters(_ formals: Expr) -> CSParameters? {
    var params = CSParameters()
    var current = formals
    while case .pair(let param, let rest) = current {
      switch param {
        case .symbol(let sym):
          guard params.optional.isEmpty else {
            return nil
          }
          params.required.append(self.name(sym.identifier))
        default:
          return nil
      }
      current = rest
    }
    switch current {
      case .null:
        break
      case .symbol(let sym):
        params.rest = self.name(sym.identifier)
      default:
        return nil
    }
    return params
  }

  /// The parameters of `opt*-lambda`: `(a (b default) . rest)`.
  private func optionalParameters(_ formals: Expr, _ scope: Set<String>) -> CSParameters? {
    var params = CSParameters()
    var current = formals
    while case .pair(let param, let rest) = current {
      if case .symbol(let sym) = param, params.optional.isEmpty {
        params.required.append(self.name(sym.identifier))
      } else {
        let parts = self.elements(param)
        guard parts.count == 2, case .symbol(let sym) = parts[0] else {
          return nil
        }
        params.optional.append((self.name(sym.identifier), self.expr(parts[1], nil, scope)))
      }
      current = rest
    }
    if case .symbol(let sym) = current {
      params.rest = self.name(sym.identifier)
    } else if !current.isNull {
      return nil
    }
    return params
  }

  /// Converts a definition; returns nil if `form` is no definition with a CS form. With
  /// `dryRun`, it only checks.
  private func definition(_ form: Expr,
                          _ node: CSLispKitShape.Node?,
                          _ scope: Set<String>,
                          dryRun: Bool = false) -> CSDefinition? {
    let elems = self.elements(form)
    guard let keyword = self.keyword(elems, scope), self.isProperList(form) else {
      return nil
    }
    switch keyword {
      case "define":
        guard elems.count >= 2 else {
          return nil
        }
        if case .symbol(let sym) = elems[1], elems.count == 3 {
          if dryRun {
            return .variable(self.name(sym.identifier), .error(self.pos), self.pos)
          }
          // A procedure defined with a lambda
          let value = self.elements(elems[2])
          if let kw = self.keyword(value, scope), kw == "lambda" || kw == "opt*-lambda",
             value.count >= 3, self.isProperList(elems[2]) {
            let params = kw == "lambda" ? self.parameters(value[1])
                                        : self.optionalParameters(value[1], scope)
            if let params = params {
              let inner = scope.union(params.names.map { $0.name })
              return .function(self.name(sym.identifier), params,
                               self.bodyExpr(elems[2], node?.children[safe: 2], from: 2, inner),
                               self.pos)
            }
          }
          return .variable(self.name(sym.identifier),
                           self.expr(elems[2], node?.children[safe: 2], scope), self.pos)
        }
        guard case .pair(.symbol(let sym), let formals) = elems[1], elems.count >= 3,
              let params = self.parameters(formals) else {
          return nil
        }
        if dryRun {
          return .variable(self.name(sym.identifier), .error(self.pos), self.pos)
        }
        let inner = scope.union(params.names.map { $0.name })
        return .function(self.name(sym.identifier), params,
                         self.bodyExpr(form, node, from: 2, inner), self.pos)
      case "define-values":
        guard elems.count == 3 else {
          return nil
        }
        var vars = CSVariables()
        var current = elems[1]
        while case .pair(.symbol(let sym), let rest) = current {
          vars.names.append(self.name(sym.identifier))
          current = rest
        }
        if case .symbol(let sym) = current {
          vars.rest = self.name(sym.identifier)
        } else if !current.isNull {
          return nil
        }
        if dryRun {
          return .values(vars, .error(self.pos), self.pos)
        }
        return .values(vars, self.expr(elems[2], node?.children[safe: 2], scope), self.pos)
      case "define-datatype":
        return self.datatype(elems, scope, dryRun: dryRun)
      case "define-pattern":
        guard elems.count == 3, case .pair(.symbol(let sym), let params) = elems[1],
              let names = self.parameters(params), names.rest == nil, names.optional.isEmpty,
              let pattern = self.pattern(elems[2], scope) else {
          return nil
        }
        return .pattern(self.name(sym.identifier), names.required, pattern, self.pos)
      default:
        return nil
    }
  }

  /// `(define-datatype <T> T? (V p ...) where invariant ...)` as a CS datatype; the names
  /// of the type and the predicate must be those that CS derives from the name of the
  /// datatype.
  private func datatype(_ elems: [Expr], _ scope: Set<String>, dryRun: Bool) -> CSDefinition? {
    guard elems.count >= 3, let type = self.symbolName(elems[1]),
          let pred = self.symbolName(elems[2]), type.hasPrefix("<"), type.hasSuffix(">") else {
      return nil
    }
    let name = String(type.dropFirst().dropLast())
    guard pred == name + "?" else {
      return nil
    }
    var variants: [CSVariant] = []
    var i = 3
    while i < elems.count {
      guard case .pair(.symbol(let sym), let params) = elems[i],
            let names = self.parameters(params), names.rest == nil else {
        return nil
      }
      var invariant: CSExpr? = nil
      if self.isSymbol(elems[safe: i + 1], "where"), i + 2 < elems.count {
        invariant = dryRun ? nil : self.expr(elems[i + 2], nil,
                                             scope.union(names.required.map { $0.name }))
        i += 2
      }
      variants.append(CSVariant(name: self.name(sym.identifier), params: names.required,
                                invariant: invariant))
      i += 1
    }
    return .datatype(self.name(name), variants, self.pos)
  }

  /// Import sets in CS form.
  private func importSets(_ elems: [Expr]) -> [CSImportSet]? {
    var sets: [CSImportSet] = []
    for spec in elems.dropFirst() {
      guard let set = self.importSet(spec) else {
        return nil
      }
      sets.append(set)
    }
    return sets
  }

  private func importSet(_ spec: Expr) -> CSImportSet? {
    let elems = self.elements(spec)
    guard !elems.isEmpty, self.isProperList(spec) else {
      return nil
    }
    func names(_ exprs: ArraySlice<Expr>) -> [String]? {
      let res = exprs.compactMap(self.symbolName)
      return res.count == exprs.count ? res : nil
    }
    switch self.symbolName(elems[0]) {
      case "only" where elems.count >= 2:
        guard let set = self.importSet(elems[1]), let ns = names(elems.dropFirst(2)) else {
          return nil
        }
        return .only(set, ns, self.pos)
      case "except" where elems.count >= 2:
        guard let set = self.importSet(elems[1]), let ns = names(elems.dropFirst(2)) else {
          return nil
        }
        return .except(set, ns, self.pos)
      case "prefix" where elems.count == 3:
        guard let set = self.importSet(elems[1]), let p = self.symbolName(elems[2]) else {
          return nil
        }
        return .prefix(set, p, self.pos)
      case "rename" where elems.count >= 2:
        guard let set = self.importSet(elems[1]) else {
          return nil
        }
        var renamings: [(String, String)] = []
        for r in elems.dropFirst(2) {
          let pair = self.elements(r)
          guard pair.count == 2, let a = self.symbolName(pair[0]),
                let b = self.symbolName(pair[1]) else {
            return nil
          }
          renamings.append((a, b))
        }
        return .rename(set, renamings, self.pos)
      default:
        for elem in elems {
          switch elem {
            case .symbol(_), .fixnum(_):
              continue
            default:
              return nil
          }
        }
        return .library(elems, self.pos)
    }
  }

  // MARK: - Expressions

  private func exprs(_ elems: ArraySlice<Expr>, _ node: CSLispKitShape.Node?,
                     _ scope: Set<String>) -> [CSElement] {
    return elems.indices.map { i in
      CSElement(self.expr(elems[i], node?.children[safe: i], scope), spread: false)
    }
  }

  private func call(_ name: String, _ args: [CSExpr]) -> CSExpr {
    return .call(.ident(self.name(name)), args.map { CSElement($0, spread: false) },
                 self.pos)
  }

  /// Converts an expression.
  func expr(_ datum: Expr, _ node: CSLispKitShape.Node?, _ scope: Set<String>) -> CSExpr {
    switch datum {
      case .symbol(let sym):
        return self.symbol(sym.identifier, scope)
      case .pair(let head, _):
        guard self.isProperList(datum) else {
          return self.embed(datum, node, "an improper list")
        }
        let elems = self.elements(datum)
        if case .symbol(let sym) = head {
          let name = sym.identifier
          if self.isCore(name, scope), let res = self.form(name, elems, datum, node, scope) {
            return res
          }
          if self.isSyntax(name, scope) || (self.defined.contains(name) && self.isMacro(name)) {
            return self.embed(datum, node, "`\(name)`")
          }
        }
        return .call(self.expr(head, node?.children[safe: 0], scope),
                     self.exprs(elems[1...], node, scope), self.pos)
      case .null:
        return self.embed(datum, node, "`()`")
      case .vector(_), .bytes(_):
        return .quote(datum, self.pos)
      case .fixnum(_), .bignum(_), .rational(_, _), .flonum(_), .complex(_), .string(_),
           .char(_), .true, .false:
        return .literal(datum, self.pos)
      default:
        return self.embed(datum, node, "this datum")
    }
  }

  /// Is `name` defined as a macro by the code?
  private func isMacro(_ name: String) -> Bool {
    return self.macros.contains(name)
  }

  /// The names that the code defines with `define-syntax`
  private var macros: Set<String> = []

  /// A symbol: a variable, or a reference if references are enabled.
  private func symbol(_ name: String, _ scope: Set<String>) -> CSExpr {
    if self.referencesEnabled {
      var sheet: String? = nil
      var refName = name
      if let dot = name.lastIndex(of: "."), dot != name.startIndex {
        sheet = String(name[..<dot])
        refName = String(name[name.index(after: dot)...])
      }
      let ref = refName == "#REF" ? CSReference.invalid : CSReferenceName.parse(refName)
      if let ref = ref {
        if let sheet = sheet, sheet != "self" {
          return .sheetReference(.ident(self.name(sheet)), ref, self.pos)
        }
        return .reference(ref, self.pos)
      }
    }
    return .ident(self.name(name))
  }

  private static let binaryOperators: [String: String] = [
    "+": "+", "-": "-", "*": "*", "/": "/", "cs-append": "&", "floor-remainder": "%",
    "modulo": "mod", "remainder": "rem", "expt": "^"
  ]

  private static let comparisons: [String: String] = [
    "cs-less?": "<", "cs-less-equal?": "<=", "cs-greater?": ">", "cs-greater-equal?": ">=",
    "<": "<", "<=": "<=", ">": ">", ">=": ">="
  ]

  /// Converts a form whose keyword or procedure means what it means in CS; returns nil if
  /// it has no CS form.
  private func form(_ name: String,
                    _ elems: [Expr],
                    _ datum: Expr,
                    _ node: CSLispKitShape.Node?,
                    _ scope: Set<String>) -> CSExpr? {
    let args = Array(elems.dropFirst())
    func arg(_ i: Int, _ scope: Set<String> = scope) -> CSExpr {
      return self.expr(args[i], node?.children[safe: i + 1], scope)
    }
    func argList(_ scope: Set<String> = scope) -> [CSExpr] {
      return args.indices.map { arg($0, scope) }
    }
    func elements(_ exprs: [CSExpr]) -> [CSElement] {
      return exprs.map { CSElement($0, spread: false) }
    }
    if let op = CSFromLispKit.binaryOperators[name] {
      switch args.count {
        case 0:
          return nil
        case 1:
          if name == "-" || name == "+" {
            return .unary(name, arg(0), self.pos)
          }
          return nil
        default:
          if name == "expt" && args.count != 2 {
            return nil
          }
          var res = arg(0)
          for i in 1..<args.count {
            res = .binary(op, res, arg(i), self.pos)
          }
          return res
      }
    }
    if let op = CSFromLispKit.comparisons[name], args.count >= 2 {
      return .comparison(argList(), Array(repeating: op, count: args.count - 1), self.pos)
    }
    switch name {
      case "quote":
        guard args.count == 1 else {
          return nil
        }
        if args[0].isNull {
          return .list([], self.pos)
        }
        return .quote(args[0], self.pos)
      case "cs-equal?", "=":
        guard args.count == 2 else {
          return nil
        }
        return .binary("==", arg(0), arg(1), self.pos)
      case "not":
        guard args.count == 1 else {
          return nil
        }
        let inner = self.elements(args[0])
        if self.keyword(inner, scope) == "cs-equal?", inner.count == 3 {
          let sub = node?.children[safe: 1]
          return .binary("!=", self.expr(inner[1], sub?.children[safe: 1], scope),
                         self.expr(inner[2], sub?.children[safe: 2], scope), self.pos)
        }
        return .unary("!", arg(0), self.pos)
      case "and", "or":
        if args.isEmpty {
          return .literal(name == "and" ? .true : .false, self.pos)
        }
        var res = arg(0)
        for i in 1..<args.count {
          res = .binary(name, res, arg(i), self.pos)
        }
        return res
      case "??":
        // Right-associative: (?? a b c) is a ?? b ?? c
        guard !args.isEmpty else {
          return nil
        }
        var res = arg(args.count - 1)
        for i in stride(from: args.count - 2, through: 0, by: -1) {
          res = .binary("??", arg(i), res, self.pos)
        }
        return res
      case "cons", "cons*":
        guard args.count >= 2 || (name == "cons*" && args.count == 1) else {
          return nil
        }
        var res = arg(args.count - 1)
        for i in stride(from: args.count - 2, through: 0, by: -1) {
          res = .binary("::", arg(i), res, self.pos)
        }
        return res
      case "list":
        return .list(elements(argList()), self.pos)
      case "gvector":
        return .vector(elements(argList()), self.pos)
      case "bytevector":
        return .bytevector(elements(argList()), self.pos)
      case "values":
        guard args.count != 1 else {
          return nil
        }
        return .tuple(elements(argList()), self.pos)
      case "alist->equal-hashtable":
        let list = self.elements(args.first ?? .null)
        guard args.count == 1, self.keyword(list, scope) == "list" else {
          return nil
        }
        var entries: [(CSExpr, CSExpr)] = []
        for entry in list.dropFirst() {
          let pair = self.elements(entry)
          guard pair.count == 3, self.keyword(pair, scope) == "cons" else {
            return nil
          }
          entries.append((self.expr(pair[1], nil, scope), self.expr(pair[2], nil, scope)))
        }
        return .map(entries, self.pos)
      case "cs-ref":
        guard args.count == 2 else {
          return nil
        }
        return .index(arg(0), arg(1), self.pos)
      case "member-ref", "table-ref":
        guard args.count == 2, let member = self.quotedSymbol(args[1]) else {
          return nil
        }
        return .member(arg(0), self.name(member), self.pos)
      case "cs-set!":
        guard args.count == 3 else {
          return nil
        }
        return .assign(.index(arg(0), arg(1), self.pos), arg(2), self.pos)
      case "member-set!":
        guard args.count == 3, let member = self.quotedSymbol(args[1]) else {
          return nil
        }
        return .assign(.member(arg(0), self.name(member), self.pos), arg(2), self.pos)
      case "current-sheet":
        return args.isEmpty ? .selfSheet(self.pos) : nil
      case "void":
        return args.isEmpty ? .block([], self.pos) : nil
      case "raise":
        return args.count == 1 ? .throwExpr(arg(0), self.pos) : nil
      case "apply":
        guard args.count >= 2 else {
          return nil
        }
        var elems = args.dropFirst().indices.map {
          CSElement(arg($0), spread: false)
        }
        elems[elems.count - 1] = CSElement(elems[elems.count - 1].expr, spread: true)
        return .call(arg(0), elems, self.pos)
      case "set!":
        guard args.count == 2, case .symbol(let sym) = args[0] else {
          return nil
        }
        return .assign(.variable(self.name(sym.identifier)), arg(1), self.pos)
      case "if":
        guard args.count == 2 || args.count == 3 else {
          return nil
        }
        return .ifExpr(arg(0), arg(1), args.count == 3 ? arg(2) : nil, self.pos)
      case "when", "unless":
        guard args.count >= 2 else {
          return nil
        }
        let cond = name == "when" ? arg(0) : .unary("!", arg(0), self.pos)
        return .ifExpr(cond, self.bodyExpr(datum, node, from: 2, scope), nil, self.pos)
      case "cond":
        return self.cond(args, node, scope)
      case "begin":
        guard !args.isEmpty else {
          return nil
        }
        return .block(self.body(self.forms(datum, node, from: 1), end: node?.end,
                                scope: scope), self.pos)
      case "lambda", "opt*-lambda":
        guard args.count >= 2,
              let params = name == "lambda" ? self.parameters(args[0])
                                            : self.optionalParameters(args[0], scope) else {
          return nil
        }
        let inner = scope.union(params.names.map { $0.name })
        return .lambda(params, self.bodyExpr(datum, node, from: 2, inner), self.pos)
      case "let", "let*", "letrec", "letrec*":
        return self.letExpr(name, args, datum, node, scope)
      case "while":
        guard args.count >= 2 else {
          return nil
        }
        if self.isSymbol(args[1], "unless") {
          // `(while cond unless break body …)` binds a procedure that ends the loop
          guard args.count >= 4, let brk = self.symbolName(args[2]) else {
            return nil
          }
          let inner = scope.union([brk])
          return .whileLoop(arg(0, inner), self.name(brk),
                            self.bodyExpr(datum, node, from: 4, inner), self.pos)
        }
        return .whileLoop(arg(0), nil, self.bodyExpr(datum, node, from: 2, scope), self.pos)
      case "guard":
        return self.guardExpr(args, datum, node, scope, finally: nil)
      case "dynamic-wind":
        return self.dynamicWind(args, node, scope)
      case "match":
        return self.match(args, datum, node, scope)
      default:
        return nil
    }
  }

  private func quotedSymbol(_ expr: Expr) -> String? {
    let elems = self.elements(expr)
    if elems.count == 2, self.isSymbol(elems[0], "quote"), let name = self.symbolName(elems[1]) {
      return name
    }
    return nil
  }

  /// `cond` as a chain of `if … else if …`.
  private func cond(_ clauses: [Expr], _ node: CSLispKitShape.Node?,
                    _ scope: Set<String>) -> CSExpr? {
    var branches: [(CSExpr?, CSExpr)] = []
    for (i, clause) in clauses.enumerated() {
      let parts = self.elements(clause)
      let sub = node?.children[safe: i + 1]
      guard parts.count >= 2, self.isProperList(clause), !self.isSymbol(parts[1], "=>") else {
        return nil
      }
      if self.isSymbol(parts[0], "else") && i == clauses.count - 1 {
        branches.append((nil, self.bodyExpr(clause, sub, from: 1, scope)))
      } else {
        branches.append((self.expr(parts[0], sub?.children[safe: 0], scope),
                         self.bodyExpr(clause, sub, from: 1, scope)))
      }
    }
    guard !branches.isEmpty else {
      return nil
    }
    var res: CSExpr? = nil
    for (cond, body) in branches.reversed() {
      if let cond = cond {
        res = .ifExpr(cond, body, res, self.pos)
      } else {
        res = body
      }
    }
    return res
  }

  /// Bindings `((x e) …)` as names and nodes.
  private func bindings(_ expr: Expr) -> [(String, Expr, Int)]? {
    var res: [(String, Expr, Int)] = []
    for (i, binding) in self.elements(expr).enumerated() {
      let parts = self.elements(binding)
      guard parts.count == 2, let name = self.symbolName(parts[0]) else {
        return nil
      }
      res.append((name, parts[1], i))
    }
    return self.isProperList(expr) ? res : nil
  }

  /// Returns true if the bindings of a `let` or `let*` can be CS definitions, which are
  /// visible in all of their values: no value refers to a name bound by the bindings (for
  /// `let`) or by the binding itself or a later one (for `let*`), and no name is bound
  /// twice.
  private func sequential(_ kind: String, _ bindings: [(String, Expr, Int)]) -> Bool {
    let names = bindings.map { $0.0 }
    guard Set(names).count == names.count else {
      return false
    }
    for (i, binding) in bindings.enumerated() {
      let bound = kind == "let" ? names : (kind == "let*" ? Array(names[i...]) : [])
      if !self.symbols(in: binding.1).isDisjoint(with: bound) {
        return false
      }
    }
    return true
  }

  /// A `let`, `let*`, `letrec` or `letrec*` that forms a body as a block of definitions.
  private func letBlock(_ datum: Expr, _ node: CSLispKitShape.Node?,
                        _ scope: Set<String>) -> CSExpr? {
    let elems = self.elements(datum)
    guard let kind = self.keyword(elems, scope),
          ["let", "let*", "letrec", "letrec*"].contains(kind), elems.count >= 3,
          self.isProperList(datum), let bindings = self.bindings(elems[1]),
          !bindings.isEmpty, self.sequential(kind, bindings) else {
      return nil
    }
    let inner = scope.union(bindings.map { $0.0 })
    var statements: [CSStatement] = []
    let bindingNode = node?.children[safe: 1]
    for (name, value, i) in bindings {
      let valueNode = bindingNode?.children[safe: i]?.children[safe: 1]
      statements.append(.definition(.variable(self.name(name),
                                               self.expr(value, valueNode, inner), self.pos)))
    }
    statements += self.body(self.forms(datum, node, from: 2), end: node?.end, scope: inner)
    return .block(statements, self.pos)
  }

  private func letExpr(_ kind: String, _ args: [Expr], _ datum: Expr,
                       _ node: CSLispKitShape.Node?, _ scope: Set<String>) -> CSExpr? {
    guard args.count >= 2 else {
      return nil
    }
    // A named let becomes a local function that is called
    if kind == "let", case .symbol(let sym) = args[0] {
      guard args.count >= 3, let bindings = self.bindings(args[1]),
            bindings.allSatisfy({ !self.symbols(in: $0.1).contains(sym.identifier) }) else {
        return nil
      }
      let params = CSParameters(required: bindings.map { self.name($0.0) })
      let inner = scope.union(bindings.map { $0.0 } + [sym.identifier])
      let fun = CSDefinition.function(self.name(sym.identifier), params,
                                      self.bodyExpr(datum, node, from: 3, inner), self.pos)
      let call = CSExpr.call(.ident(self.name(sym.identifier)),
                             bindings.map { CSElement(self.expr($0.1, nil, scope),
                                                      spread: false) },
                             self.pos)
      return .block([.definition(fun), .expression(call)], self.pos)
    }
    guard let bindings = self.bindings(args[0]) else {
      return nil
    }
    let inner = scope.union(bindings.map { $0.0 })
    if bindings.isEmpty {
      return self.bodyExpr(datum, node, from: 2, scope)
    }
    let bindingNode = node?.children[safe: 1]
    if self.sequential(kind, bindings) {
      let defs = bindings.map { (name, value, i) -> CSDefinition in
        let valueNode = bindingNode?.children[safe: i]?.children[safe: 1]
        return .variable(self.name(name), self.expr(value, valueNode, inner), self.pos)
      }
      return .letExpr(defs, self.bodyExpr(datum, node, from: 2, inner), self.pos)
    }
    if kind == "let" {
      // A lambda that is applied to the values
      let params = CSParameters(required: bindings.map { self.name($0.0) })
      let values = bindings.map { (_, value, i) -> CSElement in
        let valueNode = bindingNode?.children[safe: i]?.children[safe: 1]
        return CSElement(self.expr(value, valueNode, scope), spread: false)
      }
      return .call(.group(.lambda(params, self.bodyExpr(datum, node, from: 2, inner), self.pos),
                          self.pos),
                   values, self.pos)
    }
    return nil
  }

  /// `guard` as `try … catch`; `finally` comes from an enclosing `dynamic-wind`.
  private func guardExpr(_ args: [Expr], _ datum: Expr, _ node: CSLispKitShape.Node?,
                         _ scope: Set<String>, finally: CSExpr?) -> CSExpr? {
    guard args.count >= 2, case .pair(.symbol(let variable), let clauses) = args[0],
          self.isProperList(args[0]) else {
      return nil
    }
    let inner = scope.union([variable.identifier])
    let clauseNodes = node?.children[safe: 1]
    var catches: [CSCatch] = []
    for (i, clause) in self.elements(clauses).enumerated() {
      let parts = self.elements(clause)
      let sub = clauseNodes?.children[safe: i + 1]
      guard parts.count >= 2, self.isProperList(clause), !self.isSymbol(parts[1], "=>") else {
        return nil
      }
      var condition: CSExpr? = self.expr(parts[0], sub?.children[safe: 0], inner)
      if self.isSymbol(parts[0], "else") || parts[0] == .true {
        condition = nil
      }
      catches.append(CSCatch(variable: self.name(variable.identifier), condition: condition,
                             handler: self.bodyExpr(clause, sub, from: 1, inner)))
    }
    return .tryExpr(self.bodyExpr(datum, node, from: 2, scope), catches, finally, self.pos)
  }

  /// `(dynamic-wind (lambda () #f) (lambda () body) (lambda () after))` as
  /// `try body finally after`.
  private func dynamicWind(_ args: [Expr], _ node: CSLispKitShape.Node?,
                           _ scope: Set<String>) -> CSExpr? {
    func thunk(_ expr: Expr) -> [Expr]? {
      let elems = self.elements(expr)
      guard self.keyword(elems, scope) == "lambda", elems.count >= 3, elems[1].isNull else {
        return nil
      }
      return Array(elems.dropFirst(2))
    }
    guard args.count == 3, let before = thunk(args[0]), before.count == 1,
          thunk(args[1]) != nil, thunk(args[2]) != nil else {
      return nil
    }
    switch before[0] {
      case .false, .true, .null:
        break
      default:
        return nil
    }
    let during = node?.children[safe: 2]
    let after = node?.children[safe: 3]
    let finally = self.bodyExpr(args[2], after, from: 2, scope)
    let body = self.elements(args[1])
    if body.count == 3 {
      let inner = self.elements(body[2])
      if self.keyword(inner, scope) == "guard",
         let res = self.guardExpr(Array(inner.dropFirst()), body[2], during?.children[safe: 2],
                                  scope, finally: finally) {
        return res
      }
    }
    return .tryExpr(self.bodyExpr(args[1], during, from: 2, scope), [], finally, self.pos)
  }

  // MARK: - Patterns

  /// `match` of `(lispkit datatype)` as a CS `match`.
  private func match(_ args: [Expr], _ datum: Expr, _ node: CSLispKitShape.Node?,
                     _ scope: Set<String>) -> CSExpr? {
    guard args.count >= 2 else {
      return nil
    }
    var cases: [CSMatchCase] = []
    var defaultBody: [CSStatement]? = nil
    for (i, clause) in args.dropFirst().enumerated() {
      let parts = self.elements(clause)
      let sub = node?.children[safe: i + 2]
      guard parts.count >= 2, self.isProperList(clause), defaultBody == nil else {
        return nil
      }
      if self.isSymbol(parts[0], "else") {
        defaultBody = self.caseBody(clause, sub, from: 1, scope)
        continue
      }
      var alternatives = [parts[0]]
      let alts = self.elements(parts[0])
      if self.isSymbol(alts.first, "or") {
        alternatives = Array(alts.dropFirst())
      }
      var patterns: [CSPattern] = []
      for alternative in alternatives {
        guard let pattern = self.pattern(alternative, scope) else {
          return nil
        }
        patterns.append(pattern)
      }
      let vars = scope.union(patterns.flatMap { $0.variables })
      var guardExpr: CSExpr? = nil
      var bodyStart = 1
      if self.isSymbol(parts[1], "where") {
        guard parts.count >= 4 else {
          return nil
        }
        guardExpr = self.expr(parts[2], sub?.children[safe: 2], vars)
        bodyStart = 3
      }
      cases.append(CSMatchCase(patterns: patterns, guardExpr: guardExpr,
                               body: self.caseBody(clause, sub, from: bodyStart, vars),
                               pos: self.pos))
    }
    return .matchExpr(self.expr(args[0], node?.children[safe: 1], scope), cases, defaultBody,
                      self.pos)
  }

  private func caseBody(_ clause: Expr, _ node: CSLispKitShape.Node?, from: Int,
                        _ scope: Set<String>) -> [CSStatement] {
    let body = self.bodyExpr(clause, node, from: from, scope)
    if case .block(let statements, _) = body, !statements.isEmpty {
      return statements
    }
    return [.expression(body)]
  }

  /// A pattern of `(lispkit datatype)` as a CS pattern.
  private func pattern(_ expr: Expr, _ scope: Set<String>) -> CSPattern? {
    switch expr {
      case .symbol(let sym):
        return .variable(self.name(sym.identifier))
      case .fixnum(_), .bignum(_), .rational(_, _), .flonum(_), .string(_), .char(_), .true,
           .false:
        return .literal(expr, self.pos)
      case .pair(let head, _):
        let elems = self.elements(expr)
        if self.isSymbol(head, "quote"), elems.count == 2 {
          return .quoted(elems[1], self.pos)
        }
        if self.isSymbol(head, "unquote"), elems.count == 2 {
          return .value(self.expr(elems[1], nil, scope), self.pos)
        }
        if elems.count == 3, self.isSymbol(elems[1], "as"), self.isProperList(expr),
           let name = self.symbolName(elems[2]), let inner = self.pattern(elems[0], scope) {
          return .binding(inner, self.name(name), self.pos)
        }
        if self.isSymbol(head, "list") {
          var patterns: [CSPattern] = []
          for elem in elems.dropFirst() {
            guard let p = self.pattern(elem, scope) else {
              return nil
            }
            patterns.append(p)
          }
          let tail = self.tail(expr)
          if tail.isNull {
            return .list(patterns, nil, self.pos)
          } else if let rest = self.symbolName(tail) {
            // The rest matches any value, as with `::`, not only a list
            return .cons(patterns + [.variable(self.name(rest))], self.pos)
          }
          return nil
        }
        guard let constructor = self.symbolName(head), self.isProperList(expr) else {
          return nil
        }
        var args: [CSPattern] = []
        for elem in elems.dropFirst() {
          guard let p = self.pattern(elem, scope) else {
            return nil
          }
          args.append(p)
        }
        return .variant(self.name(constructor), args, self.pos)
      default:
        return nil
    }
  }
}

extension Array {
  subscript(safe index: Int) -> Element? {
    return index >= 0 && index < self.count ? self[index] : nil
  }
}
