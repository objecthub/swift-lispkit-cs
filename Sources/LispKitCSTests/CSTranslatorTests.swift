//
//  CSTranslatorTests.swift
//  LispKitCSTests
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Testing
import LispKit
@testable import LispKitCS

/// Golden tests for the mapping of CS syntax to LispKit expressions. Qualified symbols are
/// written as plain names and uninterned symbols with a `%` prefix.
@Suite(.serialized) struct CSTranslatorTests {

  @Test func definitions() {
    #expect(translation("x := 1 + 2") == "(define x (+ 1 2))")
    #expect(translation("f(a, b) := a * b") == "(define (f a b) (* a b))")
    #expect(translation("f(a, b = 1) := a * b") ==
            "(define f (opt*-lambda (a (b 1)) (* a b)))")
    #expect(translation("f(a, rest...) := rest") == "(define (f a . rest) rest)")
    #expect(translation("g(x) := { y := x; y + 1 }") == "(define (g x) (define y x) (+ y 1))")
    #expect(translation("(q, r) := floor/(17, 5)") == "(define-values (q r) (floor/ 17 5))")
    #expect(translation("(a, rest...) := values(1, 2)") ==
            "(define-values (a . rest) (values 1 2))")
  }

  @Test func bodies() {
    #expect(translation("{ f(); x := 1; x }") ==
            "(let () (f) (let () (define x 1) x))")
    #expect(translation("{ x := 1 }") == "(let () (define x 1) (void))")
    #expect(translation("{ f(); g() }") == "(begin (f) (g))")
    #expect(translation("{}") == "(void)")
    #expect(translation("{ x := 1; x := 2; x }").hasPrefix("errors: `x` is defined twice"))
    #expect(translation("let x := 1, y := x in x + y") ==
            "(let () (define x 1) (define y x) (+ x y))")
  }

  @Test func operators() {
    #expect(translation("a == b") == "(cs-equal? a b)")
    #expect(translation("a != b") == "(not (cs-equal? a b))")
    #expect(translation("a < b < c") == "(cs-less? a b c)")
    #expect(translation("1 < x <= 3") ==
            "(let ((%t x)) (and (cs-less? 1 %t) (cs-less-equal? %t 3)))")
    #expect(translation("a & b") == "(cs-append a b)")
    #expect(translation("a :: b :: c") == "(cons a (cons b c))")
    #expect(translation("-7 % 3") == "(floor-remainder -7 3)")
    #expect(translation("a mod b + a rem b") == "(+ (modulo a b) (remainder a b))")
    #expect(translation("-x ^ 2") == "(- (expt x 2))")
    #expect(translation("-2 ^ 2") == "(- (expt 2 2))")
    #expect(translation("2 ^ -1") == "(expt 2 -1)")
    #expect(translation("a && b || not c") == "(or (and a b) (not c))")
    #expect(translation("!a") == "(not a)")
  }

  @Test func calls() {
    #expect(translation("f(1, xs...)") == "(apply f 1 (cs-spread xs))")
    #expect(translation("f(xs..., 1)") == "(apply f (append (cs-spread xs) (list 1)))")
    #expect(translation("f(x for x in xs)") ==
            "(f (let ((%acc (quote ()))) (let* ((%iterator (make-iterator xs))) " +
            "(let %loop () (let* ((%value (%iterator))) (if (cs-end? %value) (void) " +
            "(let* ((x %value)) (begin (set! %acc (cons x %acc)) (%loop))))))) (reverse %acc)))")
    #expect(translation("obj.f(x)") == "((member-ref obj (quote f)) x)")
    #expect(translation("xs[0]") == "(multi-ref xs 0)")
  }

  @Test func assignments() {
    #expect(translation("x = 1") == "(set! x 1)")
    #expect(translation("xs[0] = 1") == "(multi-set! xs 0 1)")
    #expect(translation("p.y = 1") == "(member-set! p (quote y) 1)")
    #expect(translation("(a, b) = (b, a)") ==
            "(let-values (((%t %t) (values b a))) (set! a %t) (set! b %t))")
  }

  @Test func lambdas() {
    #expect(translation("x => x + 1") == "(lambda (x) (+ x 1))")
    #expect(translation("(a, b = 2) => a") == "(opt*-lambda (a (b 2)) a)")
    #expect(translation("=> 1") == "(lambda () 1)")
    #expect(translation("() => { f(); 1 }") == "(lambda () (f) 1)")
  }

  @Test func collections() {
    #expect(translation("[]") == "(quote ())")
    #expect(translation("[1, 2]") == "(list 1 2)")
    #expect(translation("[1, xs...]") == "(cons* 1 (cs-spread xs))")
    #expect(translation("[1, xs..., 2]") == "(append (list 1) (cs-spread xs) (list 2))")
    #expect(translation("#[1, 2]") == "(gvector 1 2)")
    #expect(translation("#u8[1, 2]") == "(bytevector 1 2)")
    #expect(translation("[:]") == "(alist->equal-hashtable (list))")
    #expect(translation("[a: 1, \"b\": 2, (c): 3]") ==
            "(alist->equal-hashtable (list (cons (quote a) 1) (cons \"b\" 2) (cons c 3)))")
    #expect(translation("'(a b)") == "(quote (a b))")
    #expect(translation("'abc") == "(quote abc)")
    #expect(translation("@(+ 1 2)") == "(+ 1 2)")
  }

  @Test func control() {
    #expect(translation("if a then b else c") == "(if a b c)")
    #expect(translation("if a then b") == "(if a b)")
    #expect(translation("while a do f()") == "(while a (f))")
    #expect(translation("while a unless stop do f()") == "(while a unless stop (f))")
    #expect(translation("throw x") == "(raise x)")
    #expect(translation("try f() catch e => g(e)") == "(guard (e (#t (g e))) (f))")
    #expect(translation("try f() catch e if s?(e) => 1 catch e => 2") ==
            "(guard (e ((s? e) 1) (#t 2)) (f))")
    #expect(translation("try f() finally g()") ==
            "(dynamic-wind (lambda () #f) (lambda () (f)) (lambda () (g)))")
    #expect(translation("switch x { case 1: a case 2, 3: b default: c }") ==
            "(let ((%subject x)) (if (cs-equal? %subject 1) a " +
            "(if (or (cs-equal? %subject 2) (cs-equal? %subject 3)) b c)))")
  }

  @Test func loops() {
    #expect(translation("for i from 1 to n do f(i)") ==
            "(let* ((%step (cs-check-step 1)) (%bound n)) (let %loop ((%i 1)) " +
            "(if (not (cs-in-bound? %i %bound %step (quote to))) (void) " +
            "(let* ((i %i)) (begin (f i) (%loop (+ %i %step)))))))")
    #expect(translation("for (k, v) in m do f(k, v)") ==
            "(let* ((%iterator (make-iterator m))) (let %loop () " +
            "(let* ((%value (%iterator))) (if (cs-end? %value) (void) " +
            "(let* ((k (cs-car %value)) (v (cs-cdr %value))) (begin (f k v) (%loop)))))))")
    #expect(translation("for p = a then n(p) until d?(p) do f(p)") ==
            "(let %loop ((%p a)) (let* ((p %p)) " +
            "(if (not (d? p)) (begin (f p) (%loop (n p))) (void))))")
    #expect(translation("for x in xs unless stop do f(x)").hasPrefix(
            "(call-with-current-continuation (lambda (%k) (let ((stop (lambda () (%k (void)))))"))
  }

  @Test func definitionsOfTypes() {
    #expect(translation("record Point(x, mutable y)") ==
            "(begin (define-record-type (<Point> #f) %make-Point Point? (x %Point-x) " +
            "(y %Point-y %set-Point-y!)) " +
            "(define Point (cs-record-constructor <Point> %make-Point (quote Point))) " +
            "(define %registration (cs-register-record! <Point> (quote (y)))))")
    #expect(translation("datatype T { case A(); case B(x) where x > 0 }") ==
            "(begin (define-datatype <T> T? (A) (B x) where (cs-greater? x 0)) " +
            "(define %registration (cs-register-datatype! <T> " +
            "(list (list A) (list B (quote x))))))")
    #expect(translation("pattern P(x) := B(x)") == "(define-pattern (P x) (B x))")
  }

  @Test func matching() {
    #expect(translation("match x { case [a]: a }") ==
            "(let ((%subject x)) (let ((%next (lambda () " +
            "(error \"no matching case for $0\" %subject)))) " +
            "(if (pair? %subject) (let ((%head (car %subject)) (%rest (cdr %subject))) " +
            "(let ((a %head)) (if (null? %rest) a (%next)))) (%next))))")
    #expect(translation("match x { case B(1): 0 default: 1 }") ==
            "(let ((%subject x)) (let ((%next (lambda () 1))) " +
            "(let ((%params (deconstruct-datatype B %subject))) " +
            "(if %params (if (pair? %params) (let ((%head (car %params)) " +
            "(%rest (cdr %params))) (if (equal? %head 1) (if (null? %rest) 0 (%next)) " +
            "(%next))) (%next)) (%next)))))")
  }

  @Test func imports() {
    #expect(translation("import lispkit.base, (srfi.1 only fold, reduce)") ==
            "(import (lispkit base) (only (srfi 1) fold reduce))")
    #expect(translation("import (a.b prefix p- rename x as y)") ==
            "(import (rename (prefix (a b) p-) (x y)))")
  }

  @Test func dates() {
    #expect(translation("#date[2024-03-31]") == "(date-time 2024 3 31)")
    #expect(translation("#date[2024-01-15T09:00 Europe/Zurich]") ==
            "(date-time \"Europe/Zurich\" 2024 1 15 9 0)")
  }

  @Test func hygiene() {
    // User definitions of names that the mapping uses are plain symbols
    #expect(translation("list := 5\n[1, 2]") == "(define list 5)\n(list 1 2)")
  }
}
