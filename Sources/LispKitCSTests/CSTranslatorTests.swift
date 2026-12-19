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
    #expect(translation("a ?? b ?? c") == "(?? a (?? b c))")
    #expect(translation("a ?? b < c") == "(cs-less? (?? a b) c)")
    #expect(translation("a ?? b + 1") == "(?? a (+ b 1))")
    #expect(translation("a ?? b :: c") == "(?? a (cons b c))")
    #expect(translation("x :: a ?? b") == "(?? (cons x a) b)")
    #expect(translation("m[k] = 1") == "(cs-set! m k 1)")
    #expect(translation("m[k]") == "(cs-ref m k)")
  }

  @Test func calls() {
    #expect(translation("f(1, xs...)") == "(apply f 1 (cs-spread xs))")
    #expect(translation("f(xs..., 1)") == "(apply f (append (cs-spread xs) (list 1)))")
    #expect(translation("f(x for x in xs)") ==
            "(f (let ((%acc (quote ()))) (let* ((%iterator (make-iterator xs))) " +
            "(let %loop () (let* ((%value (%iterator))) (if (cs-end? %value) (void) " +
            "(let* ((x %value)) (begin (set! %acc (cons x %acc)) (%loop))))))) (reverse %acc)))")
    #expect(translation("obj.f(x)") == "((member-ref obj (quote f)) x)")
    #expect(translation("xs[0]") == "(cs-ref xs 0)")
  }

  @Test func assignments() {
    #expect(translation("x = 1") == "(set! x 1)")
    #expect(translation("xs[0] = 1") == "(cs-set! xs 0 1)")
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
    #expect(translation("['a: 1, \"b\": 2, c: 3, f(x) + 1: 4]") ==
            "(alist->equal-hashtable (list (cons (quote a) 1) (cons \"b\" 2) (cons c 3) " +
            "(cons (+ (f x) 1) 4)))")
    // The parenthesized keys of earlier revisions are ordinary grouping
    #expect(translation("[(k): v]") == "(alist->equal-hashtable (list (cons k v)))")
    // A spread is not a key
    #expect(translation("[xs...: 1]").hasPrefix("errors: "))
    #expect(translation("'(a b)") == "(quote (a b))")
    // Quoted list and map literals [D11]
    #expect(translation("'[a, b, c]") == "(quote (a b c))")
    #expect(translation("'[a, [1, \"s\"], b :: c, (d :: e) :: f, -1.5, true, [quote, x]]") ==
            "(quote (a (1 \"s\") (b . c) ((d . e) . f) -1.5 #t (quote x)))")
    #expect(translation("'[a: 1, b: [x, y]]") ==
            "(alist->equal-hashtable (list (cons (quote a) (quote 1)) " +
            "(cons (quote b) (quote (x y)))))")
    #expect(translation("'[[:], #[a], [b]]") ==
            "(list (alist->equal-hashtable (list)) (gvector (quote a)) (quote (b)))")
    #expect(translation("'[A1, B2:C3]", references: true) == "(quote (A1 B2:C3))")
    #expect(translation("'[f(x)]").hasPrefix("errors: "))
    #expect(translation("'[if]").hasPrefix("errors: "))
    // Quotes within quoted data are errors: identifiers already are symbols
    #expect(translation("'[1, 2, 'a, 'b]") == "errors: `a` is already a symbol in quoted " +
            "data; remove the `'`; `b` is already a symbol in quoted data; remove the `'`")
    #expect(translation("'[a, '[b]]").hasPrefix("errors: quoted data cannot contain a quote"))
    #expect(translation("'[a, '(b c)]").hasPrefix("errors: quoted data cannot contain a quote"))
    #expect(translation("'[a: 1, b]").hasPrefix("errors: "))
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

  /// Import modifiers, value groups and records with a parent
  @Test func moreImportsAndDefinitions() {
    #expect(translation("import (a.b except x, y)") == "(import (except (a b) x y))")
    #expect(translation("(1, f(x))") == "(values 1 (f x))")
    #expect(translation("record P3(z) extends <Point>") ==
            "(begin (define-record-type (<P3> <Point>) %make-P3 P3? (z %P3-z)) " +
            "(define P3 (cs-record-constructor <P3> %make-P3 (quote P3))) (define " +
            "%registration (cs-register-record! <P3> (quote ()))))")
  }

  /// Unicode and alternative operator spellings, and comparison chains
  @Test func operatorSpellings() {
    #expect(translation("a ≠ b") == "(not (cs-equal? a b))")
    #expect(translation("a ≤ b") == "(cs-less-equal? a b)")
    #expect(translation("a ≥ b") == "(cs-greater-equal? a b)")
    #expect(translation("a > b") == "(cs-greater? a b)")
    #expect(translation("a >= b") == "(cs-greater-equal? a b)")
    #expect(translation("a ∨ b") == "(or a b)")
    #expect(translation("a ∧ b") == "(and a b)")
    #expect(translation("¬a") == "(not a)")
    #expect(translation("a − b") == "(- a b)")
    #expect(translation("−a") == "(- a)")
    #expect(translation("a × b") == "(* a b)")
    #expect(translation("a ÷ b") == "(/ a b)")
    #expect(translation("a ** b") == "(expt a b)")
    #expect(translation("+a") == "(+ a)")
    #expect(translation("a / b") == "(/ a b)")
    #expect(translation("a < b > c") ==
            "(let ((%t b)) (and (cs-less? a %t) (cs-greater? %t c)))")
    #expect(translation("a <= b <= c") == "(cs-less-equal? a b c)")
  }

  /// try with catch and finally, and switch without default
  @Test func moreControl() {
    #expect(translation("try f() catch e => g(e) finally h()") ==
            "(dynamic-wind (lambda () #f) (lambda () (guard (e (#t (g e))) (f))) " +
            "(lambda () (h)))")
    #expect(translation("switch x { case 1: a }") ==
            "(let ((%subject x)) (if (cs-equal? %subject 1) a (void)))")
  }

  /// Numeric bounds, end tests, filters and parallel clauses
  @Test func forClauses() {
    #expect(translation("for i from 0 below n by 2 do f(i)") ==
            "(let* ((%step (cs-check-step 2)) (%bound n)) (let %loop ((%i 0)) (if " +
            "(not (cs-in-bound? %i %bound %step (quote below))) (void) (let* ((i " +
            "%i)) (begin (f i) (%loop (+ %i %step)))))))")
    #expect(translation("for i from 10 above 0 by -1 do f(i)") ==
            "(let* ((%step (cs-check-step -1)) (%bound 0)) (let %loop ((%i 10)) " +
            "(if (not (cs-in-bound? %i %bound %step (quote above))) (void) (let* " +
            "((i %i)) (begin (f i) (%loop (+ %i %step)))))))")
    #expect(translation("for i from 0 do f(i)") ==
            "(let* ((%step (cs-check-step 1))) (let %loop ((%i 0)) (let* ((i %i)) " +
            "(begin (f i) (%loop (+ %i %step))))))")
    #expect(translation("for x in xs while x > 0 do f(x)") ==
            "(let* ((%iterator (make-iterator xs))) (let %loop () (let* ((%value " +
            "(%iterator))) (if (cs-end? %value) (void) (let* ((x %value)) (if " +
            "(cs-greater? x 0) (begin (f x) (%loop)) (void)))))))")
    #expect(translation("for x in xs until x > 0 do f(x)") ==
            "(let* ((%iterator (make-iterator xs))) (let %loop () (let* ((%value " +
            "(%iterator))) (if (cs-end? %value) (void) (let* ((x %value)) (if (not " +
            "(cs-greater? x 0)) (begin (f x) (%loop)) (void)))))))")
    #expect(translation("for x in xs if odd?(x) do f(x)") ==
            "(let* ((%iterator (make-iterator xs))) (let %loop () (let* ((%value " +
            "(%iterator))) (if (cs-end? %value) (void) (let* ((x %value)) (begin " +
            "(if (odd? x) (f x)) (%loop)))))))")
    #expect(translation("for i from 0, x in xs do f(i, x)") ==
            "(let* ((%step (cs-check-step 1)) (%iterator (make-iterator xs))) (let " +
            "%loop ((%i 0)) (let* ((%value (%iterator))) (if (cs-end? %value) " +
            "(void) (let* ((i %i) (x %value)) (begin (f i x) (%loop (+ %i " +
            "%step))))))))")
  }

  /// Vector, bytevector and map comprehensions, nested headers and spreads
  @Test func comprehensions() {
    #expect(translation("#[f(x) for x in xs]") ==
            "(let ((%acc (gvector))) (let* ((%iterator (make-iterator xs))) (let " +
            "%loop () (let* ((%value (%iterator))) (if (cs-end? %value) (void) " +
            "(let* ((x %value)) (begin (gvector-add! %acc (f x)) (%loop))))))) " +
            "%acc)")
    #expect(translation("#u8[b for b in bs while b != 0]") ==
            "(let ((%acc (quote ()))) (let* ((%iterator (make-iterator bs))) (let " +
            "%loop () (let* ((%value (%iterator))) (if (cs-end? %value) (void) " +
            "(let* ((b %value)) (if (not (cs-equal? b 0)) (begin (set! %acc (cons " +
            "b %acc)) (%loop)) (void))))))) (apply bytevector (reverse %acc)))")
    #expect(translation("[k: v for (k, v) in m if v > 0]") ==
            "(let ((%acc (make-equal-hashtable))) (let* ((%iterator (make-iterator " +
            "m))) (let %loop () (let* ((%value (%iterator))) (if (cs-end? %value) " +
            "(void) (let* ((k (cs-car %value)) (v (cs-cdr %value))) (begin (if " +
            "(cs-greater? v 0) (hashtable-set! %acc k v)) (%loop))))))) %acc)")
    #expect(translation("[[x, y] for x in xs for y in ys]") ==
            "(let ((%acc (quote ()))) (let* ((%iterator (make-iterator xs))) (let " +
            "%loop () (let* ((%value (%iterator))) (if (cs-end? %value) (void) " +
            "(let* ((x %value)) (begin (let* ((%iterator (make-iterator ys))) (let " +
            "%loop () (let* ((%value (%iterator))) (if (cs-end? %value) (void) " +
            "(let* ((y %value)) (begin (set! %acc (cons (list x y) %acc)) " +
            "(%loop))))))) (%loop))))))) (reverse %acc))")
    #expect(translation("[xs... for xs in xss]") ==
            "(let ((%acc (quote ()))) (let* ((%iterator (make-iterator xss))) (let " +
            "%loop () (let* ((%value (%iterator))) (if (cs-end? %value) (void) " +
            "(let* ((xs %value)) (begin (set! %acc (cs-reverse-append xs %acc)) " +
            "(%loop))))))) (reverse %acc))")
  }

  /// Cons, rest, empty, quoted, literal, value, alternative, guarded, wildcard and `as` patterns
  @Test func patterns() {
    #expect(translation("match x { case h :: t: t }") ==
            "(let ((%subject x)) (let ((%next (lambda () (error \"no matching case " +
            "for $0\" %subject)))) (if (pair? %subject) (let ((%head (car " +
            "%subject)) (%rest (cdr %subject))) (let ((h %head)) (let ((t %rest)) " +
            "t))) (%next))))")
    #expect(translation("match x { case [a, rest...]: rest }") ==
            "(let ((%subject x)) (let ((%next (lambda () (error \"no matching case " +
            "for $0\" %subject)))) (if (pair? %subject) (let ((%head (car " +
            "%subject)) (%rest (cdr %subject))) (let ((a %head)) (if (or (pair? " +
            "%rest) (null? %rest)) (let ((rest %rest)) rest) (%next)))) (%next))))")
    #expect(translation("match x { case [xs...]: xs }") ==
            "(let ((%subject x)) (let ((%next (lambda () (error \"no matching case " +
            "for $0\" %subject)))) (if (or (pair? %subject) (null? %subject)) (let " +
            "((xs %subject)) xs) (%next))))")
    #expect(translation("match x { case []: 0 }") ==
            "(let ((%subject x)) (let ((%next (lambda () (error \"no matching case " +
            "for $0\" %subject)))) (if (null? %subject) 0 (%next))))")
    #expect(translation("match x { case 'a: 1 case '(a b): 2 }") ==
            "(let ((%subject x)) (let ((%next (lambda () (let ((%next (lambda () " +
            "(error \"no matching case for $0\" %subject)))) (if (equal? %subject " +
            "(quote (a b))) 2 (%next)))))) (if (equal? %subject (quote a)) 1 " +
            "(%next))))")
    #expect(translation("match x { case -1: 0 }") ==
            "(let ((%subject x)) (let ((%next (lambda () (error \"no matching case " +
            "for $0\" %subject)))) (if (equal? %subject -1) 0 (%next))))")
    #expect(translation("match x { case (k): 0 }") ==
            "(let ((%subject x)) (let ((%next (lambda () (error \"no matching case " +
            "for $0\" %subject)))) (if (equal? %subject k) 0 (%next))))")
    #expect(translation("match x { case 1, 2: 0 }") ==
            "(let ((%subject x)) (let ((%next (lambda () (error \"no matching case " +
            "for $0\" %subject)))) (let ((%body (lambda () 0))) (let ((%alternative " +
            "(lambda () (let ((%alternative (lambda () (%next)))) (if (equal? " +
            "%subject 2) (%body) (%alternative)))))) (if (equal? %subject 1) " +
            "(%body) (%alternative))))))")
    #expect(translation("match x { case n if n > 0: n }") ==
            "(let ((%subject x)) (let ((%next (lambda () (error \"no matching case " +
            "for $0\" %subject)))) (let ((n %subject)) (if (cs-greater? n 0) n " +
            "(%next)))))")
    #expect(translation("match x { case _: 0 }") ==
            "(let ((%subject x)) (let ((%next (lambda () (error \"no matching case " +
            "for $0\" %subject)))) 0))")
    #expect(translation("match x { case [a] as l: l }") ==
            "(let ((%subject x)) (let ((%next (lambda () (error \"no matching case " +
            "for $0\" %subject)))) (let ((l %subject)) (if (pair? %subject) (let " +
            "((%head (car %subject)) (%rest (cdr %subject))) (let ((a %head)) (if " +
            "(null? %rest) l (%next)))) (%next)))))")
  }

  /// Dates with seconds and zones, tables and postfix chains
  @Test func moreLiterals() {
    #expect(translation("#date[2024-01-15T10:30:05.25Z]") ==
            "(date-time \"UTC\" 2024 1 15 10 30 5 250000000)")
    #expect(translation("#date[2024-01-15T10:30 CET]") == "(date-time \"CET\" 2024 1 15 10 30)")
    #expect(translation("#table[name, age: integer; \"Alice\", 34; \"Bob\", {}]") ==
            "(cs-table (quote (\"name\" \"age\")) (list (list \"Alice\" 34) (list \"Bob\" " +
            "(void))) (quote ((\"age\" . integer))))")
    #expect(translation("#table[x, square; [i, i * i] for i from 1 to 10]") ==
            "(cs-table (quote (\"x\" \"square\")) (let ((%acc (quote ()))) (let* " +
            "((%step (cs-check-step 1)) (%bound 10)) (let %loop ((%i 1)) (if (not " +
            "(cs-in-bound? %i %bound %step (quote to))) (void) (let* ((i %i)) " +
            "(begin (set! %acc (cons (list i (* i i)) %acc)) (%loop (+ %i " +
            "%step))))))) (reverse %acc)) (quote ()))")
    #expect(translation("s.x.y = 1") == "(member-set! (member-ref s (quote x)) (quote y) 1)")
    #expect(translation("f(a)(b)[c].d") == "(member-ref (cs-ref ((f a) b) c) (quote d))")
  }

  /// Spreadsheet references, with references enabled
  @Test func references() {
    #expect(translation("A1", references: true) == "(cell-ref #f 0 0 #f #f)")
    #expect(translation("$B$3", references: true) == "(cell-ref #f 1 2 #t #t)")
    #expect(translation("A1:C9", references: true) == "(range-ref #f 0 0 2 8 #f #f #f #f)")
    #expect(translation("B*", references: true) == "(range-ref #f 1 #f 1 #f #f #f #f #f)")
    #expect(translation("B*:D*", references: true) == "(range-ref #f 1 #f 3 #f #f #f #f #f)")
    #expect(translation("*3", references: true) == "(range-ref #f #f 2 #f 2 #f #f #f #f)")
    #expect(translation("Data.A1", references: true) == "(cell-ref Data 0 0 #f #f)")
    #expect(translation("self.A1", references: true) == "(cell-ref #f 0 0 #f #f)")
    #expect(translation("self", references: true) == "(current-sheet)")
    #expect(translation("Data.Sales", references: true) == "(member-ref Data (quote Sales))")
    #expect(translation("sum(A1:A3)", references: true) ==
            "(sum (range-ref #f 0 0 0 2 #f #f #f #f))")
    #expect(translation("`A1` := 1", references: true) == "(define A1 1)")
  }

  /// Reference symbols in code written in LispKit syntax
  @Test func lispkitReferences() {
    #expect(lispkitTranslation("A1") == "(cell-ref #f 0 0 #f #f)")
    #expect(lispkitTranslation("(+ $B$3 A1:C9)") ==
            "(+ (cell-ref #f 1 2 #t #t) (range-ref #f 0 0 2 8 #f #f #f #f))")
    #expect(lispkitTranslation("(list B* *3 B*:D*)") ==
            "(list (range-ref #f 1 #f 1 #f #f #f #f #f) (range-ref #f #f 2 #f 2 #f #f #f #f) " +
            "(range-ref #f 1 #f 3 #f #f #f #f #f))")
    #expect(lispkitTranslation("(list Data.A1 self.A1 |Q1 Data.B2:C3|)") ==
            "(list (cell-ref Data 0 0 #f #f) (cell-ref #f 0 0 #f #f) " +
            "(range-ref |Q1 Data| 1 1 2 2 #f #f #f #f))")
    // Quoted data stays data; unquoted parts of quasiquoted data are code
    #expect(lispkitTranslation("(list 'A1 '(B2 C3) #(A1))") ==
            "(list (quote A1) (quote (B2 C3)) #(A1))")
    #expect(lispkitTranslation("`(A1 ,A1 ,@(list B2) `(C3 ,C3 ,,D4))") ==
            "(quasiquote (A1 (unquote (cell-ref #f 0 0 #f #f)) (unquote-splicing (list " +
            "(cell-ref #f 1 1 #f #f))) (quasiquote (C3 (unquote C3) (unquote (unquote " +
            "(cell-ref #f 3 3 #f #f)))))))")
    // Symbols that are not references
    #expect(lispkitTranslation("(* a.b self ... MD5x A0 a1 ZZZZ1 x.)") ==
            "(* a.b self ... MD5x A0 a1 ZZZZ1 x.)")
    // Without references, reference symbols are variables
    #expect(lispkitTranslation("(define A1 (+ B2 1))", references: false) ==
            "(define A1 (+ B2 1))")
    #expect(lispkitTranslation("(+ 1") .hasPrefix("error: "))
  }
}
