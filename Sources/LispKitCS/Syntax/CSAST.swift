//
//  CSAST.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import LispKit

///
/// The abstract syntax of LispKit CS, produced by `CSParser` and consumed by `CSTranslator`.
/// The cases follow the nonterminals of Part 2 of `Grammar.bnf`. Every node carries the
/// position of its first token.
///

/// A top-level item or a statement of a body.
public indirect enum CSStatement {
  case expression(CSExpr)
  case definition(CSDefinition)
  case importDecl([CSImportSet], CSPosition)

  public var pos: CSPosition {
    switch self {
      case .expression(let e): return e.pos
      case .definition(let d): return d.pos
      case .importDecl(_, let p): return p
    }
  }
}

/// An import set [D14].
public indirect enum CSImportSet {
  case library([Expr], CSPosition)
  case only(CSImportSet, [String], CSPosition)
  case except(CSImportSet, [String], CSPosition)
  case prefix(CSImportSet, String, CSPosition)
  case rename(CSImportSet, [(String, String)], CSPosition)
}

/// A named entity with a position (a parameter, variable, field, ...).
public struct CSName: CustomStringConvertible {
  public let name: String
  public let pos: CSPosition

  public init(_ name: String, _ pos: CSPosition) {
    self.name = name
    self.pos = pos
  }

  public var description: String {
    return self.name
  }
}

/// Parameters of functions and lambdas [D1].
public struct CSParameters {
  public var required: [CSName] = []
  public var optional: [(CSName, CSExpr)] = []
  public var rest: CSName? = nil

  public var names: [CSName] {
    return self.required + self.optional.map { $0.0 } + (self.rest.map { [$0] } ?? [])
  }
}

/// Variables binding multiple values [F3].
public struct CSVariables {
  public var names: [CSName] = []
  public var rest: CSName? = nil

  public var all: [CSName] {
    return self.names + (self.rest.map { [$0] } ?? [])
  }
}

/// A field of a record definition [F4].
public struct CSField {
  public let name: CSName
  public let mutable: Bool
}

/// A variant of a datatype definition [F10].
public struct CSVariant {
  public let name: CSName
  public let params: [CSName]
  public let invariant: CSExpr?
}

/// Definitions [P1, D1, F3, F4, F10].
public indirect enum CSDefinition {
  case variable(CSName, CSExpr, CSPosition)
  case function(CSName, CSParameters, CSExpr, CSPosition)
  case values(CSVariables, CSExpr, CSPosition)
  case record(CSName, [CSField], CSName?, CSPosition)
  case datatype(CSName, [CSVariant], CSPosition)
  case pattern(CSName, [CSName], CSPattern, CSPosition)

  public var pos: CSPosition {
    switch self {
      case .variable(_, _, let p), .function(_, _, _, let p), .values(_, _, let p),
           .record(_, _, _, let p), .datatype(_, _, let p), .pattern(_, _, _, let p):
        return p
    }
  }

  /// The names this definition binds in its body.
  public var definedNames: [CSName] {
    switch self {
      case .variable(let n, _, _), .function(let n, _, _, _):
        return [n]
      case .values(let vars, _, _):
        return vars.all
      case .record(let n, _, _, let p):
        return [CSName("<\(n.name)>", p), n, CSName("\(n.name)?", p)]
      case .datatype(let n, let variants, let p):
        return [CSName("<\(n.name)>", p), CSName("\(n.name)?", p)] + variants.map { $0.name }
      case .pattern(let n, _, _, _):
        return [n]
    }
  }
}

/// An argument of a call or an element of a collection; `spread` marks `e...`.
public struct CSElement {
  public let expr: CSExpr
  public let spread: Bool

  public init(_ expr: CSExpr, spread: Bool = false) {
    self.expr = expr
    self.spread = spread
  }
}

/// Assignment targets [D9, F3, F4].
public indirect enum CSTarget {
  case variable(CSName)
  case index(CSExpr, CSExpr, CSPosition)
  case member(CSExpr, CSName, CSPosition)
  case values(CSVariables, CSPosition)
}

/// The variables of a collection clause in a for header [F2].
public enum CSForVariables {
  case single(CSName)
  case pair(CSName, CSName)
}

/// The kind of bound of a numeric for clause [F2].
public enum CSForBound: String {
  case to
  case below
  case above
}

/// A clause of a for header [F2].
public indirect enum CSForClause {
  case collection(CSForVariables, CSExpr, CSPosition)
  case numeric(CSName, CSExpr, CSForBound?, CSExpr?, CSExpr?, CSPosition)
  case step(CSName, CSExpr, CSExpr, CSPosition)
}

/// A for header: clauses, an optional end test and an optional filter [F2, F7].
public struct CSForHeader {
  public var clauses: [CSForClause]
  /// `while c` is `(true, c)`, `until c` is `(false, c)`
  public var test: (isWhile: Bool, cond: CSExpr)?
  public var filter: CSExpr?
  public var pos: CSPosition
}

/// A catch clause of a try expression [F8].
public struct CSCatch {
  public let variable: CSName
  public let condition: CSExpr?
  public let handler: CSExpr
}

/// A case of a switch [D7].
public struct CSSwitchCase {
  public let labels: [CSExpr]
  public let body: [CSStatement]
  public let pos: CSPosition
}

/// A case of a match [F10].
public struct CSMatchCase {
  public let patterns: [CSPattern]
  public let guardExpr: CSExpr?
  public let body: [CSStatement]
  public let pos: CSPosition
}

/// Quoted data [D11]: the content of a quoted list or map literal such as `'[a, b: [1, 2]]`.
public indirect enum CSDatum {
  /// A symbol, a literal, or a quoted datum such as `'a` or `'(a b)` within the data
  case constant(Expr)
  /// A list `[d, ...]`
  case list([CSDatum])
  /// A pair `d :: d`
  case pair(CSDatum, CSDatum)
  /// A growable vector `#[d, ...]`
  case vector([CSDatum])
  /// A map `[k: v, ...]` or `[:]`
  case map([(CSDatum, CSDatum)])
}

/// The kind of collection built by a comprehension [F7].
public enum CSCollectionKind {
  case list
  case vector
  case bytevector
}

/// A column of a table literal [F11].
public struct CSColumnSpec {
  public let name: String
  public let type: CSName?
  public let pos: CSPosition
}

/// The rows of a table literal [F11].
public indirect enum CSTableRows {
  case rows([[CSElement]])
  case comprehension(CSElement, [CSForHeader])
}

/// Patterns [F10].
public indirect enum CSPattern {
  /// A pattern variable or the wildcard `_`
  case variable(CSName)
  /// A literal compared with `equal?`
  case literal(Expr, CSPosition)
  /// A quoted symbol or list
  case quoted(Expr, CSPosition)
  /// A value pattern `(e)`
  case value(CSExpr, CSPosition)
  /// A list pattern `[p, ..., rest...]`
  case list([CSPattern], CSName?, CSPosition)
  /// A cons pattern `p1 :: p2 :: rest`
  case cons([CSPattern], CSPosition)
  /// A variant, derived or record pattern `C(p, ...)`
  case variant(CSName, [CSPattern], CSPosition)
  /// `p as x`
  case binding(CSPattern, CSName, CSPosition)

  public var pos: CSPosition {
    switch self {
      case .variable(let n): return n.pos
      case .literal(_, let p), .quoted(_, let p), .value(_, let p), .list(_, _, let p),
           .cons(_, let p), .variant(_, _, let p), .binding(_, _, let p):
        return p
    }
  }

  /// The variables bound by this pattern (without `_`).
  public var variables: [String] {
    return self.variableNames.map { $0.name }
  }

  /// The occurrences of the variables bound by this pattern (without `_`), in order.
  public var variableNames: [CSName] {
    switch self {
      case .variable(let n):
        return n.name == "_" ? [] : [n]
      case .literal(_, _), .quoted(_, _), .value(_, _):
        return []
      case .list(let ps, let rest, _):
        return ps.flatMap { $0.variableNames } +
               (rest.map { $0.name == "_" ? [] : [$0] } ?? [])
      case .cons(let ps, _), .variant(_, let ps, _):
        return ps.flatMap { $0.variableNames }
      case .binding(let p, let n, _):
        return p.variableNames + [n]
    }
  }
}

/// Expressions [D2].
public indirect enum CSExpr {
  // Literals and references
  case literal(Expr, CSPosition)
  case ident(CSName)
  case quote(Expr, CSPosition)
  /// A quoted list or map literal, `'[ ... ]`
  case quotedData(CSDatum, CSPosition)
  case sexpr(Expr, CSPosition)
  case date(CSDate, CSPosition)
  case reference(CSReference, CSPosition)
  case selfSheet(CSPosition)
  // Grouping and multiple values
  case group(CSExpr, CSPosition)
  case tuple([CSElement], CSPosition)
  // Postfix expressions
  case call(CSExpr, [CSElement], CSPosition)
  case generatorCall(CSExpr, CSElement, [CSForHeader], CSPosition)
  case index(CSExpr, CSExpr, CSPosition)
  case member(CSExpr, CSName, CSPosition)
  case sheetReference(CSExpr, CSReference, CSPosition)
  // Operators
  case unary(String, CSExpr, CSPosition)
  case binary(String, CSExpr, CSExpr, CSPosition)
  case comparison([CSExpr], [String], CSPosition)
  // Keyword forms
  case lambda(CSParameters, CSExpr, CSPosition)
  case assign(CSTarget, CSExpr, CSPosition)
  case ifExpr(CSExpr, CSExpr, CSExpr?, CSPosition)
  case letExpr([CSDefinition], CSExpr, CSPosition)
  case whileLoop(CSExpr, CSName?, CSExpr, CSPosition)
  case forLoop(CSForHeader, CSName?, CSExpr, CSPosition)
  case tryExpr(CSExpr, [CSCatch], CSExpr?, CSPosition)
  case throwExpr(CSExpr, CSPosition)
  // Primary forms
  case block([CSStatement], CSPosition)
  case list([CSElement], CSPosition)
  case vector([CSElement], CSPosition)
  case bytevector([CSElement], CSPosition)
  case comprehension(CSCollectionKind, CSElement, [CSForHeader], CSPosition)
  case map([(CSExpr, CSExpr)], CSPosition)
  case mapComprehension(CSExpr, CSExpr, [CSForHeader], CSPosition)
  case switchExpr(CSExpr, [CSSwitchCase], [CSStatement]?, CSPosition)
  case matchExpr(CSExpr, [CSMatchCase], [CSStatement]?, CSPosition)
  case table([CSColumnSpec], CSTableRows?, CSPosition)
  /// A placeholder for an expression that could not be parsed [P5]
  case error(CSPosition)

  public var pos: CSPosition {
    switch self {
      case .literal(_, let p), .quote(_, let p), .quotedData(_, let p), .sexpr(_, let p),
           .date(_, let p),
           .reference(_, let p), .selfSheet(let p), .group(_, let p), .tuple(_, let p),
           .call(_, _, let p), .generatorCall(_, _, _, let p), .index(_, _, let p),
           .member(_, _, let p), .sheetReference(_, _, let p), .unary(_, _, let p),
           .binary(_, _, _, let p), .comparison(_, _, let p), .lambda(_, _, let p),
           .assign(_, _, let p), .ifExpr(_, _, _, let p), .letExpr(_, _, let p),
           .whileLoop(_, _, _, let p), .forLoop(_, _, _, let p), .tryExpr(_, _, _, let p),
           .throwExpr(_, let p), .block(_, let p), .list(_, let p), .vector(_, let p),
           .bytevector(_, let p), .comprehension(_, _, _, let p), .map(_, let p),
           .mapComprehension(_, _, _, let p), .switchExpr(_, _, _, let p),
           .matchExpr(_, _, _, let p), .table(_, _, let p), .error(let p):
        return p
      case .ident(let n):
        return n.pos
    }
  }
}

///
/// The result of parsing CS source code.
///
public struct CSParseResult {
  /// The parsed top-level items
  public let statements: [CSStatement]
  /// All errors and warnings
  public let diagnostics: [CSDiagnostic]

  /// True if there is at least one error.
  public var hasErrors: Bool {
    return self.diagnostics.contains { $0.isError }
  }

  /// True if the input ended in the middle of a construct, so that a REPL should ask for
  /// more input.
  public var isIncomplete: Bool {
    return self.diagnostics.contains { $0.isError && $0.atEndOfInput }
  }
}
