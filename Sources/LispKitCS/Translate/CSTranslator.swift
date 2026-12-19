//
//  CSTranslator.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import LispKit

///
/// `CSTranslator` maps the CS syntax tree to LispKit expressions, following the mapping
/// comments of Part 2 of `Grammar.bnf`. Names introduced by the mapping are qualified with
/// the CS core environment [D12]; temporaries are uninterned symbols.
///
/// LispKit's compiler does not accept `.syntax` nodes, so the generated code carries no
/// source positions; diagnostics refer to positions in the CS source [D15].
///
public final class CSTranslator {

  public let core: CSCoreEnvironment
  public let diagnostics: CSDiagnostics
  private let symbols: SymbolTable

  /// Set by `CSToLispKit` to produce readable LispKit code instead of code for evaluation:
  /// names are not qualified, statements are marked for attaching comments, `match` uses
  /// the `match` form of `(lispkit datatype)`, and references are reference symbols.
  var readable: CSReadableTranslation? = nil

  public init(core: CSCoreEnvironment, diagnostics: CSDiagnostics = CSDiagnostics()) {
    self.core = core
    self.diagnostics = diagnostics
    self.symbols = core.context.symbols
  }

  // MARK: - Entry points

  /// Translates the top-level items of a program; each item maps to one expression.
  public func translate(program statements: [CSStatement]) -> [Expr] {
    return statements.map { self.translate(topLevel: $0) }
  }

  /// Translates a single top-level item.
  public func translate(topLevel statement: CSStatement) -> Expr {
    switch statement {
      case .expression(let expr):
        return self.translate(expr)
      case .definition(let definition):
        let defs = self.translate(definition: definition)
        return defs.count == 1 ? defs[0] : self.list([self.c("begin")] + defs)
      case .importDecl(let sets, _):
        return self.list([self.c("import")] + sets.map { self.translate(importSet: $0) })
    }
  }

  /// Translates a program into readable code: definitions that map to several forms are
  /// not grouped with `begin`.
  func readableProgram(_ statements: [CSStatement]) -> [Expr] {
    let container = self.readable?.container(statements)
    var res: [Expr] = []
    for (i, statement) in statements.enumerated() {
      var exprs: [Expr]
      switch statement {
        case .definition(let definition):
          exprs = self.translate(definition: definition)
        default:
          exprs = [self.translate(topLevel: statement)]
      }
      if let container = container, let readable = self.readable, !exprs.isEmpty {
        exprs[0] = readable.mark(exprs[0], container: container, index: i)
      }
      res.append(contentsOf: exprs)
    }
    return res
  }

  // MARK: - Helpers

  /// A core-qualified symbol; a plain symbol in readable code.
  private func c(_ name: String) -> Expr {
    if let readable = self.readable {
      readable.coreNames.insert(name)
      return self.u(name)
    }
    return self.core.expr(name)
  }

  /// A user symbol.
  private func u(_ name: String) -> Expr {
    return .symbol(self.symbols.intern(name))
  }

  private func u(_ name: CSName) -> Expr {
    return self.u(name.name)
  }

  /// A fresh uninterned symbol.
  private func gensym(_ name: String) -> Expr {
    return .symbol(Symbol(uninterned: name))
  }

  private func list(_ exprs: [Expr], append tail: Expr = .null) -> Expr {
    return Expr.makeList(Exprs(exprs), append: tail)
  }

  private func call(_ name: String, _ args: Expr...) -> Expr {
    return self.list([self.c(name)] + args)
  }

  private func quote(_ expr: Expr) -> Expr {
    return self.list([self.c("quote"), expr])
  }

  /// Translates quoted data [D11]: data without maps and vectors are a quoted constant;
  /// maps and vectors are created fresh, like the maps and vectors of literals.
  private func translate(datum: CSDatum) -> Expr {
    if let constant = self.constant(datum) {
      return self.quote(constant)
    }
    switch datum {
      case .constant(let expr):
        return self.quote(expr)
      case .list(let data):
        return self.list([self.c("list")] + data.map(self.translate(datum:)))
      case .pair(let head, let tail):
        return self.call("cons", self.translate(datum: head), self.translate(datum: tail))
      case .vector(let data):
        return self.list([self.c("gvector")] + data.map(self.translate(datum:)))
      case .map(let entries):
        let pairs = entries.map { self.call("cons", self.translate(datum: $0.0),
                                            self.translate(datum: $0.1)) }
        return self.call("alist->equal-hashtable", self.list([self.c("list")] + pairs))
    }
  }

  /// Returns the constant that `datum` denotes, or nil if it contains a map or a vector.
  private func constant(_ datum: CSDatum) -> Expr? {
    switch datum {
      case .constant(let expr):
        return expr
      case .list(let data):
        var exprs: [Expr] = []
        for d in data {
          guard let expr = self.constant(d) else {
            return nil
          }
          exprs.append(expr)
        }
        return self.list(exprs)
      case .pair(let head, let tail):
        guard let car = self.constant(head), let cdr = self.constant(tail) else {
          return nil
        }
        return .pair(car, cdr)
      case .vector(_), .map(_):
        return nil
    }
  }

  private func string(_ str: String) -> Expr {
    return .makeString(str)
  }

  private func error(_ message: String, at pos: CSPosition) {
    self.diagnostics.error(message, at: pos)
  }

  // MARK: - Imports [D14]

  private func translate(importSet set: CSImportSet) -> Expr {
    switch set {
      case .library(let parts, _):
        return self.list(parts)
      case .only(let set, let names, _):
        return self.list([self.u("only"), self.translate(importSet: set)] + names.map(self.u))
      case .except(let set, let names, _):
        return self.list([self.u("except"), self.translate(importSet: set)] + names.map(self.u))
      case .prefix(let set, let name, _):
        return self.list([self.u("prefix"), self.translate(importSet: set), self.u(name)])
      case .rename(let set, let renamings, _):
        return self.list([self.u("rename"), self.translate(importSet: set)] +
                         renamings.map { self.list([self.u($0.0), self.u($0.1)]) })
    }
  }

  // MARK: - Definitions [P1, D1, F3, F4, F10]

  /// Translates a definition into one or more definition forms.
  private func translate(definition: CSDefinition) -> [Expr] {
    switch definition {
      case .variable(let name, let value, _):
        return [self.list([self.c("define"), self.u(name), self.translate(value)])]
      case .function(let name, let params, let body, _):
        let body = self.lambdaBody(body)
        if params.optional.isEmpty {
          return [self.list([self.c("define"),
                             self.list([self.u(name)] + params.required.map(self.u),
                                       append: params.rest.map(self.u) ?? .null)] + body)]
        }
        return [self.list([self.c("define"), self.u(name),
                           self.list([self.c("opt*-lambda"), self.formals(params)] + body)])]
      case .values(let vars, let value, _):
        return [self.list([self.c("define-values"), self.formals(vars),
                           self.translate(value)])]
      case .record(let name, let fields, let parent, _):
        return self.translate(record: name, fields: fields, parent: parent)
      case .datatype(let name, let variants, _):
        return self.translate(datatype: name, variants: variants)
      case .pattern(let name, let params, let pattern, _):
        return [self.list([self.c("define-pattern"),
                           self.list([self.u(name)] + params.map(self.u)),
                           self.translate(pattern: pattern)])]
    }
  }

  /// Formals of a lambda: `(a (b default) . rest)`.
  private func formals(_ params: CSParameters) -> Expr {
    let optional = params.optional.map { self.list([self.u($0.0), self.translate($0.1)]) }
    return self.list(params.required.map(self.u) + optional,
                     append: params.rest.map(self.u) ?? .null)
  }

  private func formals(_ vars: CSVariables) -> Expr {
    return self.list(vars.names.map(self.u), append: vars.rest.map(self.u) ?? .null)
  }

  /// `record Point(x, mutable y) extends <Base>` [F4].
  private func translate(record name: CSName,
                         fields: [CSField],
                         parent: CSName?) -> [Expr] {
    let type = self.u("<\(name.name)>")
    let make = self.gensym("make-\(name.name)")
    var specs: [Expr] = []
    for field in fields {
      var spec = [self.u(field.name), self.gensym("\(name.name)-\(field.name.name)")]
      if field.mutable {
        spec.append(self.gensym("set-\(name.name)-\(field.name.name)!"))
      }
      specs.append(self.list(spec))
    }
    let header = self.list([type, parent.map(self.u) ?? .false])
    let mutableFields = fields.filter { $0.mutable }.map { self.u($0.name) }
    return [
      self.list([self.c("define-record-type"), header, make, self.u("\(name.name)?")] + specs),
      self.list([self.c("define"), self.u(name),
                 self.call("cs-record-constructor", type, make, self.quote(self.u(name)))]),
      self.list([self.c("define"), self.gensym("registration"),
                 self.call("cs-register-record!", type, self.quote(self.list(mutableFields)))])
    ]
  }

  /// `datatype Tree { case Empty(); case Node(l, e, r) where ... }` [F10].
  private func translate(datatype name: CSName, variants: [CSVariant]) -> [Expr] {
    var cases: [Expr] = []
    var registrations: [Expr] = []
    for variant in variants {
      cases.append(self.list([self.u(variant.name)] + variant.params.map(self.u)))
      if let invariant = variant.invariant {
        cases.append(self.c("where"))
        cases.append(self.translate(invariant))
      }
      registrations.append(self.list([self.c("list"), self.u(variant.name)] +
                                     variant.params.map { self.quote(self.u($0)) }))
    }
    let type = self.u("<\(name.name)>")
    return [
      self.list([self.c("define-datatype"), type, self.u("\(name.name)?")] + cases),
      self.list([self.c("define"), self.gensym("registration"),
                 self.call("cs-register-datatype!", type,
                           self.list([self.c("list")] + registrations))])
    ]
  }

  // MARK: - Bodies [D8, D17]

  /// Reports names that are defined twice in one body.
  private func checkDuplicates(_ definitions: [CSDefinition]) {
    var seen: Set<String> = []
    for definition in definitions {
      for name in definition.definedNames {
        if seen.contains(name.name) {
          self.error("`\(name.name)` is defined twice in the same body", at: name.pos)
        }
        seen.insert(name.name)
      }
    }
  }

  /// Translates a body into a sequence of expressions that can be used as the body of a
  /// lambda or `(let () ...)`. Definitions that follow an expression open a nested scope.
  private func body(_ statements: [CSStatement]) -> [Expr] {
    self.checkDuplicates(statements.compactMap {
      if case .definition(let d) = $0 { return d } else { return nil }
    })
    return self.bodySequence(statements[...], container: self.readable?.container(statements))
  }

  private func bodySequence(_ statements: ArraySlice<CSStatement>,
                            container: Int? = nil) -> [Expr] {
    /// Marks the first of the expressions of statement `i` in readable code
    func marked(_ exprs: [Expr], _ i: Int) -> [Expr] {
      guard let container = container, let readable = self.readable, !exprs.isEmpty else {
        return exprs
      }
      return [readable.mark(exprs[0], container: container, index: i)] + exprs.dropFirst()
    }
    var result: [Expr] = []
    var afterExpression = false
    var endsWithDefinition = false
    for (i, statement) in zip(statements.indices, statements) {
      switch statement {
        case .definition(let definition):
          if afterExpression {
            result.append(self.list([self.c("let"), .null] +
                                    self.bodySequence(statements[i...], container: container)))
            return result
          }
          result.append(contentsOf: marked(self.translate(definition: definition), i))
          endsWithDefinition = true
        case .expression(let expr):
          result.append(contentsOf: marked([self.translate(expr)], i))
          afterExpression = true
          endsWithDefinition = false
        case .importDecl(_, _):
          // Already reported by the parser: `import` is only allowed at the top level
          break
      }
    }
    if result.isEmpty || endsWithDefinition {
      result.append(self.call("void"))
    }
    return result
  }

  /// Translates a block or case body into a single expression.
  private func block(_ statements: [CSStatement]) -> Expr {
    if statements.isEmpty {
      return self.call("void")
    }
    let hasDefinitions = statements.contains {
      if case .definition(_) = $0 { return true } else { return false }
    }
    let exprs = self.body(statements)
    if hasDefinitions {
      return self.list([self.c("let"), .null] + exprs)
    }
    return exprs.count == 1 ? exprs[0] : self.list([self.c("begin")] + exprs)
  }

  /// The body of a function or lambda; a block is spliced into it [D8].
  private func lambdaBody(_ expr: CSExpr) -> [Expr] {
    if case .block(let statements, _) = expr {
      return self.body(statements)
    }
    return [self.translate(expr)]
  }

  // MARK: - Expressions

  public func translate(_ expr: CSExpr) -> Expr {
    if let readable = self.readable {
      readable.check(expr)
    }
    switch expr {
      case .literal(let value, _):
        return value
      case .ident(let name):
        return self.u(name)
      case .quote(let datum, _):
        return self.quote(datum)
      case .quotedData(let datum, _):
        return self.translate(datum: datum)
      case .sexpr(let datum, _):
        return datum
      case .date(let date, _):
        return self.translate(date: date)
      case .reference(let ref, _):
        if self.readable != nil {
          return self.u(ref.isInvalid ? "#REF" : ref.text)
        }
        return self.translate(reference: ref, sheet: .false)
      case .selfSheet(_):
        return self.call("current-sheet")
      case .group(let expr, _):
        return self.translate(expr)
      case .tuple(let elems, _):
        return self.apply(self.c("values"), elems)
      case .call(let fun, let args, _):
        return self.apply(self.translate(fun), args)
      case .generatorCall(let fun, let elem, let headers, _):
        return self.list([self.translate(fun),
                          self.comprehension(.list, elem, headers)])
      case .index(let obj, let selector, _):
        return self.call("cs-ref", self.translate(obj), self.translate(selector))
      case .member(let obj, let name, _):
        return self.call("member-ref", self.translate(obj), self.quote(self.u(name)))
      case .sheetReference(let obj, let ref, _):
        if self.readable != nil {
          if case .ident(let name) = obj {
            return self.u(name.name + "." + (ref.isInvalid ? "#REF" : ref.text))
          } else if case .selfSheet(_) = obj {
            return self.u(ref.isInvalid ? "#REF" : ref.text)
          }
        }
        if case .selfSheet(_) = obj {
          return self.translate(reference: ref, sheet: .false)
        }
        return self.translate(reference: ref, sheet: self.translate(obj))
      case .unary(let op, let operand, _):
        switch op {
          case "-":
            return self.call("-", self.translate(operand))
          case "+":
            return self.call("+", self.translate(operand))
          default:
            return self.call("not", self.translate(operand))
        }
      case .binary(let op, let lhs, let rhs, _):
        return self.translate(binary: op, self.translate(lhs), self.translate(rhs))
      case .comparison(let operands, let ops, _):
        return self.translate(comparison: operands.map(self.translate), ops)
      case .lambda(let params, let body, _):
        let body = self.lambdaBody(body)
        if params.optional.isEmpty {
          return self.list([self.c("lambda"), self.formals(params)] + body)
        }
        return self.list([self.c("opt*-lambda"), self.formals(params)] + body)
      case .assign(let target, let value, _):
        return self.translate(assignment: target, self.translate(value))
      case .ifExpr(let cond, let thenExpr, let elseExpr, _):
        if let elseExpr = elseExpr {
          return self.call("if", self.translate(cond), self.translate(thenExpr),
                           self.translate(elseExpr))
        }
        return self.call("if", self.translate(cond), self.translate(thenExpr))
      case .letExpr(let definitions, let body, _):
        self.checkDuplicates(definitions)
        return self.list([self.c("let"), .null] +
                         definitions.flatMap { self.translate(definition: $0) } +
                         [self.translate(body)])
      case .whileLoop(let cond, let brk, let body, _):
        if let brk = brk {
          return self.call("while", self.translate(cond), self.c("unless"), self.u(brk),
                           self.translate(body))
        }
        return self.call("while", self.translate(cond), self.translate(body))
      case .forLoop(let header, let brk, let body, _):
        return self.withBreak(brk, self.loop(header, body: self.translate(body)))
      case .tryExpr(let body, let catches, let finally, _):
        return self.translate(try: body, catches, finally)
      case .throwExpr(let value, _):
        return self.call("raise", self.translate(value))
      case .block(let statements, _):
        return self.block(statements)
      case .list(let elems, _):
        if elems.isEmpty {
          return self.quote(.null)
        }
        return self.listExpr(elems)
      case .vector(let elems, _):
        if elems.contains(where: { $0.spread }) {
          return self.call("list->gvector", self.listExpr(elems))
        }
        return self.list([self.c("gvector")] + elems.map { self.translate($0.expr) })
      case .bytevector(let elems, _):
        return self.apply(self.c("bytevector"), elems)
      case .comprehension(let kind, let elem, let headers, _):
        return self.comprehension(kind, elem, headers)
      case .map(let entries, _):
        let pairs = entries.map { self.call("cons", self.translate($0.0),
                                            self.translate($0.1)) }
        return self.call("alist->equal-hashtable", self.list([self.c("list")] + pairs))
      case .mapComprehension(let key, let value, let headers, _):
        return self.mapComprehension(key, value, headers)
      case .switchExpr(let subject, let cases, let defaultBody, _):
        return self.translate(switch: subject, cases, defaultBody)
      case .matchExpr(let subject, let cases, let defaultBody, _):
        return self.translate(match: subject, cases, defaultBody)
      case .table(let columns, let rows, _):
        return self.translate(table: columns, rows)
      case .error(_):
        return self.call("void")
    }
  }

  // MARK: - Operators [D5, D6]

  private func translate(binary op: String, _ lhs: Expr, _ rhs: Expr) -> Expr {
    switch op {
      case "or", "and", "+", "-", "*", "/", "cons":
        return self.call(op, lhs, rhs)
      case "==":
        return self.call("cs-equal?", lhs, rhs)
      case "!=":
        return self.call("not", self.call("cs-equal?", lhs, rhs))
      case "::":
        return self.call("cons", lhs, rhs)
      case "??":
        return self.call("??", lhs, rhs)
      case "&":
        return self.call("cs-append", lhs, rhs)
      case "%":
        return self.call("floor-remainder", lhs, rhs)
      case "mod":
        return self.call("modulo", lhs, rhs)
      case "rem":
        return self.call("remainder", lhs, rhs)
      case "^":
        return self.call("expt", lhs, rhs)
      default:
        preconditionFailure("unknown binary operator \(op)")
    }
  }

  private static let comparisonProcedures: [String: String] = [
    "<": "cs-less?", "<=": "cs-less-equal?", ">": "cs-greater?", ">=": "cs-greater-equal?"
  ]

  private func translate(comparison operands: [Expr], _ ops: [String]) -> Expr {
    let procs = ops.map { CSTranslator.comparisonProcedures[$0]! }
    if Set(procs).count == 1 {
      return self.list([self.c(procs[0])] + operands)
    }
    // Mixed chain: evaluate the inner operands once [D6]
    var bindings: [Expr] = []
    var values = [operands[0]]
    for operand in operands.dropFirst().dropLast() {
      let tmp = self.gensym("t")
      bindings.append(self.list([tmp, operand]))
      values.append(tmp)
    }
    values.append(operands.last!)
    var tests: [Expr] = []
    for (i, proc) in procs.enumerated() {
      tests.append(self.call(proc, values[i], values[i + 1]))
    }
    return self.list([self.c("let"), self.list(bindings), self.list([self.c("and")] + tests)])
  }

  // MARK: - Calls, spreads and collections

  /// Builds a list from elements, some of which may be spread.
  private func listExpr(_ elems: [CSElement]) -> Expr {
    guard elems.contains(where: { $0.spread }) else {
      return self.list([self.c("list")] + elems.map { self.translate($0.expr) })
    }
    if let last = elems.last, last.spread, !elems.dropLast().contains(where: { $0.spread }) {
      if elems.count == 1 {
        return self.element(last)
      }
      return self.list([self.c("cons*")] + elems.map(self.element))
    }
    var parts: [Expr] = []
    var pending: [Expr] = []
    for elem in elems {
      if elem.spread {
        if !pending.isEmpty {
          parts.append(self.list([self.c("list")] + pending))
          pending = []
        }
        parts.append(self.element(elem))
      } else {
        pending.append(self.translate(elem.expr))
      }
    }
    if !pending.isEmpty {
      parts.append(self.list([self.c("list")] + pending))
    }
    return self.list([self.c("append")] + parts)
  }

  /// Translates an element; a spread element is converted into a list.
  private func element(_ elem: CSElement) -> Expr {
    let expr = self.translate(elem.expr)
    return elem.spread ? self.call("cs-spread", expr) : expr
  }

  /// Applies `fun` to the arguments, using `apply` for spread arguments.
  private func apply(_ fun: Expr, _ args: [CSElement]) -> Expr {
    guard args.contains(where: { $0.spread }) else {
      return self.list([fun] + args.map { self.translate($0.expr) })
    }
    if let last = args.last, last.spread, !args.dropLast().contains(where: { $0.spread }) {
      return self.list([self.c("apply"), fun] + args.map(self.element))
    }
    return self.call("apply", fun, self.listExpr(args))
  }

  // MARK: - Assignments [D9, F3, F4]

  private func translate(assignment target: CSTarget, _ value: Expr) -> Expr {
    switch target {
      case .variable(let name):
        return self.call("set!", self.u(name), value)
      case .index(let obj, let selector, _):
        return self.call("cs-set!", self.translate(obj), self.translate(selector), value)
      case .member(let obj, let name, _):
        return self.call("member-set!", self.translate(obj), self.quote(self.u(name)), value)
      case .values(let vars, _):
        let tmps = vars.names.map { _ in self.gensym("t") }
        let restTmp = vars.rest.map { _ in self.gensym("r") }
        var sets: [Expr] = []
        for (name, tmp) in zip(vars.names, tmps) {
          sets.append(self.call("set!", self.u(name), tmp))
        }
        if let rest = vars.rest, let tmp = restTmp {
          sets.append(self.call("set!", self.u(rest), tmp))
        }
        let formals = self.list(tmps, append: restTmp ?? .null)
        return self.list([self.c("let-values"),
                          self.list([self.list([formals, value])])] + sets)
    }
  }

  // MARK: - Error handling [F8]

  private func translate(try body: CSExpr, _ catches: [CSCatch], _ finally: CSExpr?) -> Expr {
    var expr = self.translate(body)
    if !catches.isEmpty {
      let sameName = Set(catches.map { $0.variable.name }).count == 1
      let variable = sameName ? self.u(catches[0].variable) : self.gensym("exception")
      var clauses: [Expr] = []
      for clause in catches {
        var test = clause.condition.map(self.translate) ?? .true
        var handler = self.translate(clause.handler)
        if !sameName {
          let binding = self.list([self.list([self.u(clause.variable), variable])])
          if clause.condition != nil {
            test = self.call("let", binding, test)
          }
          handler = self.call("let", binding, handler)
        }
        clauses.append(self.list([test, handler]))
      }
      expr = self.call("guard", self.list([variable] + clauses), expr)
    }
    if let finally = finally {
      expr = self.call("dynamic-wind",
                       self.call("lambda", .null, .false),
                       self.call("lambda", .null, expr),
                       self.call("lambda", .null, self.translate(finally)))
    }
    return expr
  }

  // MARK: - For loops and comprehensions [F2, F7]

  /// Wraps `loop` in a `call/cc` that binds the break procedure `brk`.
  private func withBreak(_ brk: CSName?, _ loop: Expr) -> Expr {
    guard let brk = brk else {
      return loop
    }
    let k = self.gensym("k")
    return self.call("call-with-current-continuation",
             self.call("lambda", self.list([k]),
               self.call("let",
                         self.list([self.list([self.u(brk),
                                               self.call("lambda", .null,
                                                         self.list([k, self.call("void")]))])]),
                         loop)))
  }

  /// Generates the loop for a for header; `body` is evaluated for every element that
  /// passes the test and the filter.
  private func loop(_ header: CSForHeader, body: Expr) -> Expr {
    var outer: [Expr] = []        // let* bindings evaluated once
    var loopVars: [Expr] = []     // (var init) of the named let
    var fetch: [Expr] = []        // let* bindings evaluated per iteration
    var exhausted: [Expr] = []    // conditions that end the loop
    var userVars: [Expr] = []     // let* bindings of the loop variables
    var next: [Expr] = []         // arguments of the recursive call
    for clause in header.clauses {
      switch clause {
        case .collection(let vars, let coll, _):
          let it = self.gensym("iterator")
          let value = self.gensym("value")
          outer.append(self.list([it, self.call("make-iterator", self.translate(coll))]))
          fetch.append(self.list([value, self.list([it])]))
          exhausted.append(self.call("cs-end?", value))
          switch vars {
            case .single(let name):
              userVars.append(self.list([self.u(name), value]))
            case .pair(let first, let second):
              userVars.append(self.list([self.u(first), self.call("cs-car", value)]))
              userVars.append(self.list([self.u(second), self.call("cs-cdr", value)]))
          }
        case .numeric(let name, let start, let kind, let bound, let step, _):
          let current = self.gensym(name.name)
          let stepVar = self.gensym("step")
          outer.append(self.list([stepVar,
                                  self.call("cs-check-step",
                                            step.map(self.translate) ?? .fixnum(1))]))
          if let kind = kind, let bound = bound {
            let boundVar = self.gensym("bound")
            outer.append(self.list([boundVar, self.translate(bound)]))
            exhausted.append(self.call("not",
                                       self.call("cs-in-bound?", current, boundVar, stepVar,
                                                 self.quote(self.u(kind.rawValue)))))
          }
          loopVars.append(self.list([current, self.translate(start)]))
          userVars.append(self.list([self.u(name), current]))
          next.append(self.call("+", current, stepVar))
        case .step(let name, let initial, let step, _):
          let current = self.gensym(name.name)
          loopVars.append(self.list([current, self.translate(initial)]))
          userVars.append(self.list([self.u(name), current]))
          next.append(self.translate(step))
      }
    }
    let loopName = self.gensym("loop")
    var iteration = self.list([self.c("begin"),
                               header.filter.map { self.call("if", self.translate($0), body) }
                                 ?? body,
                               self.list([loopName] + next)])
    if let test = header.test {
      let cond = self.translate(test.cond)
      iteration = self.call("if", test.isWhile ? cond : self.call("not", cond), iteration,
                            self.call("void"))
    }
    var inner = self.call("let*", self.list(userVars), iteration)
    if !exhausted.isEmpty {
      let done = exhausted.count == 1 ? exhausted[0] : self.list([self.c("or")] + exhausted)
      inner = self.call("if", done, self.call("void"), inner)
    }
    if !fetch.isEmpty {
      inner = self.call("let*", self.list(fetch), inner)
    }
    let namedLet = self.list([self.c("let"), loopName, self.list(loopVars), inner])
    return outer.isEmpty ? namedLet : self.call("let*", self.list(outer), namedLet)
  }

  /// Nests the loops of several for headers around `body`.
  private func loops(_ headers: [CSForHeader], body: Expr) -> Expr {
    var result = body
    for header in headers.reversed() {
      result = self.loop(header, body: result)
    }
    return result
  }

  private func comprehension(_ kind: CSCollectionKind,
                             _ elem: CSElement,
                             _ headers: [CSForHeader]) -> Expr {
    let acc = self.gensym("acc")
    let value = self.translate(elem.expr)
    let initial: Expr
    let add: Expr
    let result: Expr
    switch kind {
      case .list, .bytevector:
        initial = self.quote(.null)
        add = self.call("set!", acc,
                        elem.spread ? self.call("cs-reverse-append", value, acc)
                                    : self.call("cons", value, acc))
        result = kind == .list ? self.call("reverse", acc)
                               : self.call("apply", self.c("bytevector"),
                                           self.call("reverse", acc))
      case .vector:
        initial = self.call("gvector")
        add = elem.spread ? self.call("cs-gvector-add-all!", acc, value)
                          : self.call("gvector-add!", acc, value)
        result = acc
    }
    return self.call("let", self.list([self.list([acc, initial])]),
                     self.loops(headers, body: add), result)
  }

  private func mapComprehension(_ key: CSExpr,
                                _ value: CSExpr,
                                _ headers: [CSForHeader]) -> Expr {
    let acc = self.gensym("acc")
    let add = self.call("hashtable-set!", acc, self.translate(key), self.translate(value))
    return self.call("let", self.list([self.list([acc, self.call("make-equal-hashtable")])]),
                     self.loops(headers, body: add), acc)
  }

  // MARK: - Switch and match [D7, F10]

  private func translate(switch subject: CSExpr,
                         _ cases: [CSSwitchCase],
                         _ defaultBody: [CSStatement]?) -> Expr {
    let tmp = self.gensym("subject")
    var result = defaultBody.map(self.block) ?? self.call("void")
    for c in cases.reversed() {
      let tests = c.labels.map { self.call("cs-equal?", tmp, self.translate($0)) }
      let test = tests.count == 1 ? tests[0] : self.list([self.c("or")] + tests)
      result = self.call("if", test, self.block(c.body), result)
    }
    return self.call("let", self.list([self.list([tmp, self.translate(subject)])]), result)
  }

  /// Translates `match` into explicit matching code. The code uses the deconstruction
  /// protocol of `(lispkit datatype)` (`deconstruct-datatype`), so it works with
  /// `define-datatype`, `define-pattern` and CS record constructors. Unlike the `match`
  /// form of `(lispkit datatype)`, it checks the shape of lists, so a list pattern simply
  /// fails to match a shorter list, and it supports `as` at any depth. Literals are
  /// compared with `equal?`, and an error is raised if no case matches [F10].
  private func translate(match subject: CSExpr,
                         _ cases: [CSMatchCase],
                         _ defaultBody: [CSStatement]?) -> Expr {
    if self.readable != nil && cases.allSatisfy({ $0.patterns.allSatisfy(self.isReadable) }) {
      return self.readableMatch(subject, cases, defaultBody)
    }
    let x = self.gensym("subject")
    var result = defaultBody.map(self.block) ??
                 self.call("error", self.string("no matching case for $0"), x)
    for c in cases.reversed() {
      let next = self.gensym("next")
      let fail = self.list([next])
      var body = self.block(c.body)
      if let guardExpr = c.guardExpr {
        body = self.call("if", self.translate(guardExpr), body, fail)
      }
      var code: Expr
      if c.patterns.count == 1 {
        code = self.match(c.patterns[0], x, success: body, fail: fail)
      } else {
        // Alternatives share the body, which becomes a procedure of the pattern variables
        var seen: Set<String> = []
        let vars = c.patterns[0].variables.filter { seen.insert($0).inserted }.map(self.u)
        let bodyProc = self.gensym("body")
        let success = self.list([bodyProc] + vars)
        code = fail
        for pattern in c.patterns.reversed() {
          let alternative = self.gensym("alternative")
          code = self.call("let", self.list([self.list([alternative,
                                                       self.call("lambda", .null, code)])]),
                           self.match(pattern, x, success: success,
                                      fail: self.list([alternative])))
        }
        code = self.call("let", self.list([self.list([bodyProc,
                                                     self.list([self.c("lambda"),
                                                                self.list(vars), body])])]),
                         code)
      }
      result = self.call("let", self.list([self.list([next, self.call("lambda", .null, result)])]),
                         code)
    }
    return self.call("let", self.list([self.list([x, self.translate(subject)])]), result)
  }

  /// Generates code that matches the value of variable `value` against `pattern`; it
  /// evaluates to `success` with the pattern variables bound, or to `fail`.
  private func match(_ pattern: CSPattern, _ value: Expr, success: Expr, fail: Expr) -> Expr {
    switch pattern {
      case .variable(let name):
        if name.name == "_" {
          return success
        }
        return self.call("let", self.list([self.list([self.u(name), value])]), success)
      case .literal(let literal, _):
        return self.call("if", self.call("equal?", value, literal), success, fail)
      case .quoted(let datum, _):
        return self.call("if", self.call("equal?", value, self.quote(datum)), success, fail)
      case .value(let expr, _):
        return self.call("if", self.call("equal?", value, self.translate(expr)), success, fail)
      case .list(let patterns, let rest, _):
        return self.match(sequence: patterns[...], tail: rest.map { .variable($0) },
                          listTail: true, value, success: success, fail: fail)
      case .cons(let patterns, _):
        let elems = patterns.dropLast()
        switch patterns.last! {
          case .list(let tail, let rest, _):
            return self.match(sequence: elems + tail, tail: rest.map { .variable($0) },
                              listTail: true, value, success: success, fail: fail)
          case let last:
            return self.match(sequence: elems, tail: last, value, success: success, fail: fail)
        }
      case .variant(let name, let args, _):
        let params = self.gensym("params")
        return self.call("let",
                         self.list([self.list([params,
                                               self.call("deconstruct-datatype", self.u(name),
                                                         value)])]),
                         self.call("if", params,
                                   self.match(sequence: args[...], tail: nil, params,
                                              success: success, fail: fail),
                                   fail))
      case .binding(let pattern, let name, _):
        return self.call("let", self.list([self.list([self.u(name), value])]),
                         self.match(pattern, value, success: success, fail: fail))
    }
  }

  /// Matches a list against a sequence of element patterns followed by an optional tail
  /// pattern; without a tail pattern, the list must end after the elements. If `listTail`
  /// is true, the tail is the rest variable of a list pattern (`[x, rest...]`), which only
  /// matches a pair or the empty list. This check takes constant time, so that recursion
  /// over a list with such a pattern stays linear; it does not detect an improper list
  /// whose end is further away.
  private func match(sequence patterns: ArraySlice<CSPattern>,
                     tail: CSPattern?,
                     listTail: Bool = false,
                     _ value: Expr,
                     success: Expr,
                     fail: Expr) -> Expr {
    guard let first = patterns.first else {
      if let tail = tail {
        let matched = self.match(tail, value, success: success, fail: fail)
        guard listTail else {
          return matched
        }
        return self.call("if",
                         self.call("or", self.call("pair?", value), self.call("null?", value)),
                         matched,
                         fail)
      }
      return self.call("if", self.call("null?", value), success, fail)
    }
    let head = self.gensym("head")
    let rest = self.gensym("rest")
    return self.call("if", self.call("pair?", value),
                     self.call("let", self.list([self.list([head, self.call("car", value)]),
                                                 self.list([rest, self.call("cdr", value)])]),
                               self.match(first, head,
                                          success: self.match(sequence: patterns.dropFirst(),
                                                              tail: tail,
                                                              listTail: listTail, rest,
                                                              success: success, fail: fail),
                                          fail: fail)),
                     fail)
  }

  /// Returns true if `pattern` means the same in the `match` form of `(lispkit datatype)`.
  private func isReadable(_ pattern: CSPattern) -> Bool {
    switch pattern {
      case .variable(_), .literal(_, _), .quoted(_, _), .value(_, _):
        return true
      case .list(let patterns, _, _):
        return patterns.allSatisfy(self.isReadable)
      case .cons(let patterns, _):
        switch patterns.last! {
          case .variable(_), .list(_, _, _):
            return patterns.allSatisfy(self.isReadable)
          default:
            return false
        }
      case .variant(_, let args, _):
        return args.allSatisfy(self.isReadable)
      case .binding(let pattern, _, _):
        return self.isReadable(pattern)
    }
  }

  /// A `match` form of `(lispkit datatype)`.
  private func readableMatch(_ subject: CSExpr,
                             _ cases: [CSMatchCase],
                             _ defaultBody: [CSStatement]?) -> Expr {
    var clauses: [Expr] = []
    for c in cases {
      let patterns = c.patterns.map(self.translate(pattern:))
      var clause = [patterns.count == 1 ? patterns[0] : self.list([self.u("or")] + patterns)]
      if let guardExpr = c.guardExpr {
        clause.append(self.u("where"))
        clause.append(self.translate(guardExpr))
      }
      clauses.append(self.list(clause + self.caseBody(c.body)))
    }
    if let defaultBody = defaultBody {
      clauses.append(self.list([self.u("else")] + self.caseBody(defaultBody)))
    }
    return self.list([self.c("match"), self.translate(subject)] + clauses)
  }

  /// The body of a case as a sequence of expressions.
  private func caseBody(_ statements: [CSStatement]) -> [Expr] {
    let hasDefinitions = statements.contains {
      if case .definition(_) = $0 { return true } else { return false }
    }
    if statements.isEmpty || hasDefinitions {
      return [self.block(statements)]
    }
    return self.body(statements)
  }

  /// The `(lispkit datatype)` form of a pattern, used for `define-pattern`.
  private func translate(pattern: CSPattern) -> Expr {
    switch pattern {
      case .variable(let name):
        return self.u(name)
      case .literal(let value, _):
        return value
      case .quoted(let datum, _):
        return self.quote(datum)
      case .value(let expr, _):
        return self.list([self.c("unquote"), self.translate(expr)])
      case .list(let patterns, let rest, _):
        return self.list([self.c("list")] + patterns.map(self.translate(pattern:)),
                         append: rest.map(self.u) ?? .null)
      case .cons(let patterns, _):
        var elems = patterns.dropLast().map(self.translate(pattern:))
        switch patterns.last! {
          case .list(let tail, let rest, _):
            elems.append(contentsOf: tail.map(self.translate(pattern:)))
            return self.list([self.c("list")] + elems, append: rest.map(self.u) ?? .null)
          case let last:
            return self.list([self.c("list")] + elems, append: self.translate(pattern: last))
        }
      case .variant(let name, let args, _):
        return self.list([self.u(name)] + args.map(self.translate(pattern:)))
      case .binding(let pattern, let name, _):
        return self.list([self.translate(pattern: pattern), self.c("as"), self.u(name)])
    }
  }

  // MARK: - Dates, references and tables [F5, F11, F13]

  private func translate(date: CSDate) -> Expr {
    var args: [Expr] = []
    if let zone = date.zone {
      args.append(self.string(zone))
    }
    args.append(contentsOf: [.fixnum(Int64(date.year)), .fixnum(Int64(date.month)),
                             .fixnum(Int64(date.day))])
    if let hour = date.hour, let minute = date.minute {
      args.append(contentsOf: [.fixnum(Int64(hour)), .fixnum(Int64(minute))])
      if let second = date.second {
        args.append(.fixnum(Int64(second)))
        if let nano = date.nanosecond {
          args.append(.fixnum(Int64(nano)))
        }
      }
    }
    return self.list([self.c("date-time")] + args)
  }

  private func coordinate(_ value: Int?) -> Expr {
    return value.map { .fixnum(Int64($0)) } ?? .false
  }

  private func translate(reference ref: CSReference, sheet: Expr) -> Expr {
    if ref.isInvalid {
      return self.call("cs-invalid-reference")
    }
    if ref.isCell {
      return self.call("cell-ref", sheet, self.coordinate(ref.from.column),
                       self.coordinate(ref.from.row), .makeBoolean(ref.from.columnAbsolute),
                       .makeBoolean(ref.from.rowAbsolute))
    }
    let to = ref.to ?? ref.from
    return self.list([self.c("range-ref"), sheet,
                      self.coordinate(ref.from.column), self.coordinate(ref.from.row),
                      self.coordinate(to.column), self.coordinate(to.row),
                      .makeBoolean(ref.from.columnAbsolute), .makeBoolean(ref.from.rowAbsolute),
                      .makeBoolean(to.columnAbsolute), .makeBoolean(to.rowAbsolute)])
  }

  private func translate(table columns: [CSColumnSpec], _ rows: CSTableRows?) -> Expr {
    let names = self.quote(self.list(columns.map { self.string($0.name) }))
    let types = self.quote(self.list(columns.compactMap { column in
      column.type.map { Expr.pair(self.string(column.name), self.u($0)) }
    }))
    var rowsExpr: Expr = self.quote(.null)
    switch rows {
      case .some(.rows(let rows)):
        rowsExpr = self.list([self.c("list")] + rows.map(self.listExpr))
      case .some(.comprehension(let elem, let headers)):
        rowsExpr = self.comprehension(.list, elem, headers)
      case .none:
        break
    }
    return self.call("cs-table", names, rowsExpr, types)
  }
}
