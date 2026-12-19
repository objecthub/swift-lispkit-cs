//
//  CSScopeAnalysis.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation

///
/// Resolves the names of a parsed CS program or formula, following the scope rules of the
/// translation: top-level definitions are global; the definitions of a body are visible in
/// the body from the start of their group [D8, D17]; parameters, loop variables, pattern
/// variables and catch variables are visible in the constructs that bind them.
///
/// The analysis records the bindings of the text, the binding of every identifier that
/// refers to one, and the regions of the text in which bindings are visible. The syntax
/// tree only records start positions, so the extent of a construct is computed from the
/// positions of its parts and the matching brackets of the tokens.
///
final class CSScopeAnalysis {

  /// A region of the text, in token indices (inclusive), and the bindings visible in it
  struct Region {
    let lo: Int
    let hi: Int
    let bindings: [Int]
  }

  /// The extent of a construct in token indices
  private struct Extent {
    var lo = Int.max
    var hi = Int.min

    var isEmpty: Bool {
      return self.lo > self.hi
    }

    mutating func add(_ index: Int?) {
      if let index = index {
        self.lo = min(self.lo, index)
        self.hi = max(self.hi, index)
      }
    }

    mutating func add(_ other: Extent) {
      if !other.isEmpty {
        self.lo = min(self.lo, other.lo)
        self.hi = max(self.hi, other.hi)
      }
    }
  }

  /// The bindings of the text
  private(set) var bindings: [CSSourceAnalysis.Binding] = []

  /// The token index of the name of each binding
  private(set) var bindingTokens: [Int] = []

  /// Maps the token index of an identifier to the binding it defines or refers to
  private(set) var occurrences: [Int: Int] = [:]

  /// The regions with local bindings
  private(set) var regions: [Region] = []

  /// The bindings of top-level definitions, visible in the whole text
  private(set) var globals: [Int] = []

  private let tokens: [CSToken]
  private let source: CSSourceMap
  private var tokenIndex: [CSPosition: Int] = [:]
  /// Maps the token index of a bracket to the index of its partner
  private var partners: [Int: Int] = [:]
  /// The token indices of opening brackets without partner, in order
  private var unmatchedOpeners: [Int] = []
  /// The scopes of the construct being analyzed, innermost last
  private var scopes: [[String: Int]] = []

  /// Analyzes `statements` or `formula`; `tokens` must include the final `eof` token.
  init(tokens: [CSToken],
       source: CSSourceMap,
       statements: [CSStatement],
       formula: CSExpr?) {
    self.tokens = tokens
    self.source = source
    var stack: [Int] = []
    for (i, token) in tokens.enumerated() {
      self.tokenIndex[token.pos] = self.tokenIndex[token.pos] ?? i
      guard token.kind == .punct else {
        continue
      }
      if CSScopeAnalysis.closers[token.text] != nil {
        stack.append(i)
      } else if [")", "]", "}"].contains(token.text) {
        if let j = stack.lastIndex(where: {
          CSScopeAnalysis.closers[tokens[$0].text] == token.text
        }) {
          self.partners[stack[j]] = i
          self.partners[i] = stack[j]
          stack.removeSubrange(j...)
        }
      }
    }
    self.unmatchedOpeners = stack.filter { self.partners[$0] == nil }
    if let formula = formula {
      _ = self.expr(formula)
    } else {
      self.program(statements)
    }
  }

  /// Opening brackets and the closing bracket matching them
  private static let closers: [String: String] = [
    "(": ")", "[": "]", "{": "}", "#[": "]", "#u8[": "]", "#table[": "]"
  ]

  // MARK: - Tokens and extents

  private func index(_ pos: CSPosition) -> Int? {
    return self.tokenIndex[pos]
  }

  private func at(_ pos: CSPosition) -> Extent {
    var ext = Extent()
    ext.add(self.index(pos))
    return ext
  }

  /// The last token of a construct with extent `ext`: the last token of its parts, followed
  /// by the closing brackets that belong to the construct. A construct containing an
  /// opening bracket without partner extends to the end of the text.
  private func end(of ext: Extent) -> Int {
    var hi = ext.hi
    if let u = self.unmatchedOpeners.first(where: { $0 >= ext.lo }), u <= hi {
      return self.tokens.count - 1
    }
    while hi + 1 < self.tokens.count {
      let next = self.tokens[hi + 1]
      if let partner = self.partners[hi + 1], partner < hi + 1, partner >= ext.lo {
        hi += 1
      } else if next.isPunct("...") && !next.spaceBefore {
        hi += 1
      } else {
        break
      }
    }
    return hi
  }

  /// Records a region in which `bindings` are visible.
  private func region(_ ext: Extent, _ bindings: [Int]) {
    guard !ext.isEmpty && !bindings.isEmpty else {
      return
    }
    self.regions.append(Region(lo: ext.lo, hi: self.end(of: ext), bindings: bindings))
  }

  /// The source text of the tokens in `ext`, with white space collapsed
  private func text(_ ext: Extent) -> String {
    guard !ext.isEmpty else {
      return ""
    }
    let hi = min(self.end(of: ext), self.tokens.count - 1)
    let range = self.source.range(from: self.tokens[ext.lo].pos, to: self.tokens[hi].end)
    return self.source.text[range.range(in: self.source.text)]
      .split(whereSeparator: { $0.isWhitespace })
      .joined(separator: " ")
  }

  // MARK: - Bindings

  private func bind(_ name: CSName,
                    as kind: CSSourceAnalysis.SymbolKind,
                    displayName: String? = nil,
                    signature: String? = nil,
                    topLevel: Bool = false) -> Int? {
    guard name.name != "_", name.name != CSSourceAnalysis.hole,
          let token = self.index(name.pos) else {
      return nil
    }
    let i = self.bindings.count
    let tok = self.tokens[token]
    self.bindings.append(CSSourceAnalysis.Binding(
      name: displayName ?? name.name,
      kind: kind,
      range: self.source.range(from: tok.pos, to: tok.end),
      signature: signature,
      isTopLevel: topLevel))
    self.bindingTokens.append(token)
    if displayName == nil {
      self.occurrences[token] = i
    }
    return i
  }

  /// Binds `name` in the innermost scope; returns the index of the binding.
  @discardableResult
  private func declare(_ name: CSName,
                       as kind: CSSourceAnalysis.SymbolKind,
                       displayName: String? = nil,
                       signature: String? = nil,
                       topLevel: Bool = false) -> Int? {
    guard let i = self.bind(name, as: kind, displayName: displayName, signature: signature,
                            topLevel: topLevel) else {
      return nil
    }
    let key = displayName ?? name.name
    if self.scopes[self.scopes.count - 1][key] == nil {
      self.scopes[self.scopes.count - 1][key] = i
    }
    return i
  }

  /// Records the use of `name`.
  private func use(_ name: CSName) -> Extent {
    let ext = self.at(name.pos)
    if let token = ext.isEmpty ? nil : ext.lo {
      for scope in self.scopes.reversed() {
        if let binding = scope[name.name] {
          self.occurrences[token] = binding
          break
        }
      }
    }
    return ext
  }

  /// Declares the names that `definitions` bind in the innermost scope.
  private func declare(_ definitions: [CSDefinition], topLevel: Bool) -> [Int] {
    var result: [Int] = []
    func add(_ i: Int?) {
      if let i = i {
        result.append(i)
      }
    }
    for definition in definitions {
      switch definition {
        case .variable(let name, let value, _):
          if case .lambda(_, _, _) = value {
            add(self.declare(name, as: .function, topLevel: topLevel))
          } else {
            add(self.declare(name, as: .variable, topLevel: topLevel))
          }
        case .function(let name, _, _, _):
          add(self.declare(name, as: .function, topLevel: topLevel))
        case .values(let vars, _, _):
          for name in vars.all {
            add(self.declare(name, as: .variable, topLevel: topLevel))
          }
        case .record(let name, let fields, _, _):
          let signature = "\(name.name)(\(fields.map { $0.name.name }.joined(separator: ", ")))"
          add(self.declare(name, as: .constructor, signature: signature, topLevel: topLevel))
          add(self.declare(name, as: .type, displayName: "<\(name.name)>", topLevel: topLevel))
          add(self.declare(name, as: .function, displayName: "\(name.name)?",
                           signature: "\(name.name)?(x)", topLevel: topLevel))
        case .datatype(let name, let variants, _):
          if let i = self.declare(name, as: .type, displayName: "<\(name.name)>",
                                  topLevel: topLevel) {
            result.append(i)
            self.occurrences[self.bindingTokens[i]] = i
          }
          add(self.declare(name, as: .function, displayName: "\(name.name)?",
                           signature: "\(name.name)?(x)", topLevel: topLevel))
          for variant in variants {
            let params = variant.params.map { $0.name }.joined(separator: ", ")
            add(self.declare(variant.name, as: .constructor,
                             signature: "\(variant.name.name)(\(params))", topLevel: topLevel))
          }
        case .pattern(let name, let params, _, _):
          let signature = "\(name.name)(\(params.map { $0.name }.joined(separator: ", ")))"
          add(self.declare(name, as: .pattern, signature: signature, topLevel: topLevel))
      }
    }
    return result
  }

  // MARK: - Statements and bodies

  private func program(_ statements: [CSStatement]) {
    self.scopes = [[:]]
    self.globals = self.declare(statements.compactMap {
      if case .definition(let d) = $0 { return d } else { return nil }
    }, topLevel: true)
    for statement in statements {
      _ = self.statement(statement)
    }
    self.scopes = []
  }

  private func isDefinition(_ statement: CSStatement) -> Bool {
    if case .definition(_) = statement {
      return true
    }
    return false
  }

  /// Analyzes a body: a definition that follows an expression opens a nested scope with the
  /// definitions up to the next expression [D8, D17]. `close` is the token index of the
  /// closing bracket of the body, if any.
  private func body(_ statements: [CSStatement], close: Int? = nil) -> Extent {
    var ext = Extent()
    var pending: [(Int, [Int])] = []
    var start = 0
    let depth = self.scopes.count
    while start < statements.count {
      var defs: [CSDefinition] = []
      var j = start
      while j < statements.count, case .definition(let d) = statements[j] {
        defs.append(d)
        j += 1
      }
      self.scopes.append([:])
      let bound = self.declare(defs, topLevel: false)
      var k = j
      while k < statements.count && !self.isDefinition(statements[k]) {
        k += 1
      }
      var segment = Extent()
      for statement in statements[start..<k] {
        segment.add(self.statement(statement))
      }
      if !segment.isEmpty {
        pending.append((segment.lo, bound))
      }
      ext.add(segment)
      start = k
    }
    self.scopes.removeSubrange(depth...)
    var whole = ext
    whole.add(close)
    for (lo, bound) in pending {
      var region = whole
      region.lo = lo
      self.region(region, bound)
    }
    return ext
  }

  private func statement(_ statement: CSStatement) -> Extent {
    switch statement {
      case .expression(let e):
        return self.expr(e)
      case .definition(let d):
        return self.definition(d)
      case .importDecl(_, let pos):
        return self.at(pos)
    }
  }

  /// Analyzes the parts of a definition whose names are already declared.
  private func definition(_ definition: CSDefinition) -> Extent {
    var ext = self.at(definition.pos)
    switch definition {
      case .variable(let name, let value, _):
        ext.add(self.index(name.pos))
        if case .lambda(let params, let body, let pos) = value {
          ext.add(self.at(pos))
          let (lambdaExt, text) = self.function(params, body)
          ext.add(lambdaExt)
          if let token = self.index(name.pos), let i = self.occurrences[token] {
            self.bindings[i].signature = "\(name.name)(\(text))"
          }
        } else {
          ext.add(self.expr(value))
        }
      case .function(let name, let params, let body, _):
        ext.add(self.index(name.pos))
        let (paramExt, text) = self.function(params, body)
        ext.add(paramExt)
        if let token = self.index(name.pos), let i = self.occurrences[token] {
          self.bindings[i].signature = "\(name.name)(\(text))"
        }
      case .values(let vars, let value, _):
        for name in vars.all {
          ext.add(self.index(name.pos))
        }
        ext.add(self.expr(value))
      case .record(let name, let fields, let parent, _):
        ext.add(self.index(name.pos))
        for field in fields {
          ext.add(self.index(field.name.pos))
        }
        if let parent = parent {
          ext.add(self.use(parent))
        }
      case .datatype(let name, let variants, _):
        ext.add(self.index(name.pos))
        for variant in variants {
          ext.add(self.index(variant.name.pos))
          self.scopes.append([:])
          var scope = Extent()
          let bound = variant.params.compactMap { self.declare($0, as: .parameter) }
          for param in variant.params {
            scope.add(self.index(param.pos))
          }
          if let invariant = variant.invariant {
            scope.add(self.expr(invariant))
          }
          self.scopes.removeLast()
          self.region(scope, bound)
          ext.add(scope)
        }
      case .pattern(let name, let params, let pattern, _):
        ext.add(self.index(name.pos))
        self.scopes.append([:])
        var scope = Extent()
        let bound = params.compactMap { self.declare($0, as: .parameter) }
        for param in params {
          scope.add(self.index(param.pos))
        }
        scope.add(self.pattern(pattern, binding: false))
        self.scopes.removeLast()
        self.region(scope, bound)
        ext.add(scope)
    }
    return ext
  }

  /// Analyzes parameters and a body; returns the extent and the text of the parameters.
  private func function(_ params: CSParameters, _ body: CSExpr) -> (Extent, String) {
    self.scopes.append([:])
    var ext = Extent()
    var bound: [Int] = []
    var texts: [String] = []
    for name in params.required {
      bound.append(contentsOf: self.declare(name, as: .parameter).map { [$0] } ?? [])
      ext.add(self.index(name.pos))
      texts.append(name.name)
    }
    for (name, value) in params.optional {
      bound.append(contentsOf: self.declare(name, as: .parameter).map { [$0] } ?? [])
      ext.add(self.index(name.pos))
      let valueExt = self.expr(value)
      ext.add(valueExt)
      texts.append("\(name.name) = \(self.text(valueExt))")
    }
    if let rest = params.rest {
      bound.append(contentsOf: self.declare(rest, as: .parameter).map { [$0] } ?? [])
      ext.add(self.index(rest.pos))
      texts.append("\(rest.name)...")
    }
    ext.add(self.expr(body))
    self.scopes.removeLast()
    self.region(ext, bound)
    return (ext, texts.joined(separator: ", "))
  }

  // MARK: - Expressions

  private func exprs(_ exprs: [CSExpr]) -> Extent {
    var ext = Extent()
    for e in exprs {
      ext.add(self.expr(e))
    }
    return ext
  }

  private func elements(_ elements: [CSElement]) -> Extent {
    return self.exprs(elements.map { $0.expr })
  }

  private func expr(_ expr: CSExpr) -> Extent {
    var ext = self.at(expr.pos)
    switch expr {
      case .literal(_, _), .quote(_, _), .quotedData(_, _), .sexpr(_, _), .date(_, _),
           .reference(_, _), .selfSheet(_), .error(_):
        break
      case .ident(let name):
        ext.add(self.use(name))
      case .group(let e, _), .throwExpr(let e, _), .unary(_, let e, _):
        ext.add(self.expr(e))
      case .sheetReference(let e, _, _):
        ext.add(self.expr(e))
      case .tuple(let elems, _), .list(let elems, _), .vector(let elems, _),
           .bytevector(let elems, _):
        ext.add(self.elements(elems))
      case .call(let f, let args, _):
        ext.add(self.expr(f))
        ext.add(self.elements(args))
      case .generatorCall(let f, let elem, let headers, _):
        ext.add(self.expr(f))
        ext.add(self.headers(headers) { self.expr(elem.expr) })
      case .index(let e, let i, _):
        ext.add(self.expr(e))
        ext.add(self.expr(i))
      case .member(let e, let name, _):
        ext.add(self.expr(e))
        ext.add(self.index(name.pos))
      case .binary(_, let lhs, let rhs, _):
        ext.add(self.expr(lhs))
        ext.add(self.expr(rhs))
      case .comparison(let operands, _, _):
        ext.add(self.exprs(operands))
      case .lambda(let params, let body, _):
        ext.add(self.function(params, body).0)
      case .assign(let target, let value, _):
        switch target {
          case .variable(let name):
            ext.add(self.use(name))
          case .index(let e, let i, _):
            ext.add(self.expr(e))
            ext.add(self.expr(i))
          case .member(let e, let name, _):
            ext.add(self.expr(e))
            ext.add(self.index(name.pos))
          case .values(let vars, _):
            for name in vars.all {
              ext.add(self.use(name))
            }
        }
        ext.add(self.expr(value))
      case .ifExpr(let cond, let then, let otherwise, _):
        ext.add(self.expr(cond))
        ext.add(self.expr(then))
        if let otherwise = otherwise {
          ext.add(self.expr(otherwise))
        }
      case .letExpr(let definitions, let body, _):
        self.scopes.append([:])
        let bound = self.declare(definitions, topLevel: false)
        var scope = Extent()
        for definition in definitions {
          scope.add(self.definition(definition))
        }
        scope.add(self.expr(body))
        self.scopes.removeLast()
        self.region(scope, bound)
        ext.add(scope)
      case .whileLoop(let cond, let brk, let body, _):
        ext.add(self.expr(cond))
        ext.add(self.loop(brk, body))
      case .forLoop(let header, let brk, let body, _):
        ext.add(self.headers([header]) { self.loop(brk, body) })
      case .tryExpr(let body, let catches, let finally, _):
        ext.add(self.expr(body))
        for c in catches {
          self.scopes.append([:])
          var scope = Extent()
          scope.add(self.index(c.variable.pos))
          let bound = self.declare(c.variable, as: .variable).map { [$0] } ?? []
          if let cond = c.condition {
            scope.add(self.expr(cond))
          }
          scope.add(self.expr(c.handler))
          self.scopes.removeLast()
          self.region(scope, bound)
          ext.add(scope)
        }
        if let finally = finally {
          ext.add(self.expr(finally))
        }
      case .block(let statements, let pos):
        let open = self.index(pos)
        ext.add(self.body(statements, close: open.flatMap { self.partners[$0] }))
      case .comprehension(_, let elem, let headers, _):
        ext.add(self.headers(headers) { self.expr(elem.expr) })
      case .map(let entries, _):
        for (key, value) in entries {
          ext.add(self.expr(key))
          ext.add(self.expr(value))
        }
      case .mapComprehension(let key, let value, let headers, _):
        ext.add(self.headers(headers) {
          var e = self.expr(key)
          e.add(self.expr(value))
          return e
        })
      case .switchExpr(let subject, let cases, let defaultBody, _):
        ext.add(self.expr(subject))
        for c in cases {
          ext.add(self.at(c.pos))
          ext.add(self.exprs(c.labels))
          ext.add(self.body(c.body))
        }
        if let defaultBody = defaultBody {
          ext.add(self.body(defaultBody))
        }
      case .matchExpr(let subject, let cases, let defaultBody, _):
        ext.add(self.expr(subject))
        for c in cases {
          self.scopes.append([:])
          var scope = self.at(c.pos)
          let first = self.bindings.count
          for pattern in c.patterns {
            scope.add(self.pattern(pattern, binding: true))
          }
          let bound = Array(first..<self.bindings.count)
          if let guardExpr = c.guardExpr {
            scope.add(self.expr(guardExpr))
          }
          scope.add(self.body(c.body))
          self.scopes.removeLast()
          self.region(scope, bound)
          ext.add(scope)
        }
        if let defaultBody = defaultBody {
          ext.add(self.body(defaultBody))
        }
      case .table(_, let rows, _):
        switch rows {
          case .none:
            break
          case .some(.rows(let rows)):
            for row in rows {
              ext.add(self.elements(row))
            }
          case .some(.comprehension(let elem, let headers)):
            ext.add(self.headers(headers) { self.expr(elem.expr) })
        }
    }
    return ext
  }

  /// Analyzes the body of a loop that may bind a name to end the loop.
  private func loop(_ brk: CSName?, _ body: CSExpr) -> Extent {
    guard let brk = brk else {
      return self.expr(body)
    }
    self.scopes.append([:])
    var ext = self.at(brk.pos)
    let bound = self.declare(brk, as: .function, signature: "\(brk.name)()")
      .map { [$0] } ?? []
    ext.add(self.expr(body))
    self.scopes.removeLast()
    self.region(ext, bound)
    return ext
  }

  /// Analyzes for headers; the variables of a header are visible in the following headers,
  /// in the steps, tests and filters, and in `inner`, e.g. the body of a loop or the
  /// element of a comprehension.
  private func headers(_ headers: [CSForHeader], _ inner: () -> Extent) -> Extent {
    guard let header = headers.first else {
      return inner()
    }
    var ext = self.at(header.pos)
    // The collections and bounds are evaluated outside of the scope of the loop variables
    for clause in header.clauses {
      switch clause {
        case .collection(_, let coll, let pos):
          ext.add(self.at(pos))
          ext.add(self.expr(coll))
        case .numeric(_, let start, _, let bound, let step, let pos):
          ext.add(self.at(pos))
          ext.add(self.expr(start))
          if let bound = bound {
            ext.add(self.expr(bound))
          }
          if let step = step {
            ext.add(self.expr(step))
          }
        case .step(_, let initial, _, let pos):
          ext.add(self.at(pos))
          ext.add(self.expr(initial))
      }
    }
    self.scopes.append([:])
    var bound: [Int] = []
    func declare(_ name: CSName) {
      ext.add(self.index(name.pos))
      if let i = self.declare(name, as: .variable) {
        bound.append(i)
      }
    }
    for clause in header.clauses {
      switch clause {
        case .collection(.single(let name), _, _), .numeric(let name, _, _, _, _, _),
             .step(let name, _, _, _):
          declare(name)
        case .collection(.pair(let first, let second), _, _):
          declare(first)
          declare(second)
      }
    }
    var scope = Extent()
    for clause in header.clauses {
      if case .step(_, _, let step, _) = clause {
        scope.add(self.expr(step))
      }
    }
    if let test = header.test {
      scope.add(self.expr(test.cond))
    }
    if let filter = header.filter {
      scope.add(self.expr(filter))
    }
    scope.add(self.headers(Array(headers.dropFirst()), inner))
    self.scopes.removeLast()
    var region = scope
    region.add(ext)
    self.region(region, bound)
    ext.add(scope)
    return ext
  }

  // MARK: - Patterns

  /// Analyzes a pattern. With `binding`, its variables are bound in the innermost scope;
  /// otherwise they refer to the parameters of a pattern definition.
  private func pattern(_ pattern: CSPattern, binding: Bool) -> Extent {
    var ext = self.at(pattern.pos)
    func variable(_ name: CSName) {
      guard name.name != "_" else {
        ext.add(self.index(name.pos))
        return
      }
      if binding {
        if let i = self.scopes.last?[name.name], let token = self.index(name.pos) {
          self.occurrences[token] = i
          ext.add(token)
        } else {
          self.declare(name, as: .variable)
          ext.add(self.index(name.pos))
        }
      } else {
        ext.add(self.use(name))
      }
    }
    switch pattern {
      case .variable(let name):
        variable(name)
      case .literal(_, _), .quoted(_, _):
        break
      case .value(let e, _):
        ext.add(self.expr(e))
      case .list(let ps, let rest, _):
        for p in ps {
          ext.add(self.pattern(p, binding: binding))
        }
        if let rest = rest {
          variable(rest)
        }
      case .cons(let ps, _):
        for p in ps {
          ext.add(self.pattern(p, binding: binding))
        }
      case .variant(let name, let ps, _):
        ext.add(self.use(name))
        for p in ps {
          ext.add(self.pattern(p, binding: binding))
        }
      case .binding(let p, let name, _):
        ext.add(self.pattern(p, binding: binding))
        variable(name)
    }
    return ext
  }
}
