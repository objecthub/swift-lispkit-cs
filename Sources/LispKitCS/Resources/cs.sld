;;; LispKit CS Prelude
;;;
;;; Library `(lispkit cs)` implements the runtime support for LispKit CS, the conventional
;;; syntax for LispKit: equality and ordering, `&`, indexing, member access, the iteration
;;; protocol of `for` loops and comprehensions, CS records and datatype registrations.
;;;
;;; The printer (F9), tables (F11) and spreadsheet references (F5, F12) are not implemented
;;; yet. `cs-write`, `cs-display` and `cs-string` are provisional; the table and reference
;;; procedures raise "not yet supported" errors.
;;;
;;; Author: Matthias Zenger
;;; Copyright © 2026 Matthias Zenger. All rights reserved.
;;;
;;; Licensed under the Apache License, Version 2.0 (the "License"); you may not use this
;;; file except in compliance with the License. You may obtain a copy of the License at
;;;
;;;   http://www.apache.org/licenses/LICENSE-2.0
;;;
;;; Unless required by applicable law or agreed to in writing, software distributed under
;;; the License is distributed on an "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
;;; KIND, either express or implied. See the License for the specific language governing
;;; permissions and limitations under the License.

(define-library (lispkit cs)

  (export cs-equal?
          cs-less?
          cs-less-equal?
          cs-greater?
          cs-greater-equal?
          cs-append
          cs-string
          cs-write
          cs-display
          multi-ref
          multi-set!
          member-ref
          member-set!
          make-iterator
          cs-end?
          cs-car
          cs-cdr
          cs-check-step
          cs-in-bound?
          cs-spread
          cs-reverse-append
          cs-gvector-add-all!
          cs-record-constructor
          cs-register-record!
          cs-register-datatype!
          inf
          nan
          cs-table
          table-ref
          range->table
          cell-ref
          range-ref
          cell-id
          cell-range
          current-sheet
          cell-name)

  (import (lispkit base)
          (lispkit hashtable)
          (lispkit record)
          (lispkit gvector)
          (lispkit date-time)
          (lispkit internal))

  (begin

    ;; Vectors: CS treats fixed and growable vectors alike

    (define (cs-vector? x)
      (or (vector? x) (gvector? x)))

    (define (cs-vector-length v)
      (if (gvector? v) (gvector-length v) (vector-length v)))

    (define (cs-vector-ref v i)
      (if (gvector? v) (gvector-ref v i) (vector-ref v i)))

    ;; A unique value for missing hashtable entries
    (define cs-missing (list 'missing))

    ;; Records defined in CS (excluding record types themselves)
    (define (cs-record? x)
      (and (record? x) (record-type x) #t))

    ;; Equality (D5): numbers with `=`, date-times by point in time, fixed and growable
    ;; vectors alike, and everything else structurally like `equal?`.

    (define (cs-equal? a b)
      (cond ((and (number? a) (number? b))
              (= a b))
            ((and (date-time? a) (date-time? b))
              (date-time=? a b))
            ((and (pair? a) (pair? b))
              (and (cs-equal? (car a) (car b)) (cs-equal? (cdr a) (cdr b))))
            ((and (cs-vector? a) (cs-vector? b))
              (let ((n (cs-vector-length a)))
                (and (= n (cs-vector-length b))
                     (let loop ((i 0))
                       (or (= i n)
                           (and (cs-equal? (cs-vector-ref a i) (cs-vector-ref b i))
                                (loop (+ i 1))))))))
            ((and (hashtable? a) (hashtable? b))
              (and (= (hashtable-size a) (hashtable-size b))
                   (let loop ((entries (hashtable->alist a)))
                     (or (null? entries)
                         (let ((value (hashtable-ref b (caar entries) cs-missing)))
                           (and (not (eq? value cs-missing))
                                (cs-equal? (cdar entries) value)
                                (loop (cdr entries))))))))
            (else
              (equal? a b))))

    ;; Ordering (D5): reals with reals, strings with strings, characters with characters
    ;; and date-times with date-times; every other combination is an error.

    (define (cs-incomparable a b)
      (error "cannot compare $0 with $1" a b))

    (define (cs-less2? a b)
      (cond ((and (real? a) (real? b)) (< a b))
            ((and (string? a) (string? b)) (string<? a b))
            ((and (char? a) (char? b)) (char<? a b))
            ((and (date-time? a) (date-time? b)) (date-time<? a b))
            (else (cs-incomparable a b))))

    (define (cs-less-equal2? a b)
      (cond ((and (real? a) (real? b)) (<= a b))
            ((and (string? a) (string? b)) (string<=? a b))
            ((and (char? a) (char? b)) (char<=? a b))
            ((and (date-time? a) (date-time? b)) (date-time<=? a b))
            (else (cs-incomparable a b))))

    (define (cs-chain test)
      (lambda (a b . rest)
        (let loop ((a a) (b b) (rest rest))
          (and (test a b)
               (or (null? rest) (loop b (car rest) (cdr rest)))))))

    (define cs-less? (cs-chain cs-less2?))
    (define cs-less-equal? (cs-chain cs-less-equal2?))
    (define cs-greater? (cs-chain (lambda (a b) (cs-less2? b a))))
    (define cs-greater-equal? (cs-chain (lambda (a b) (cs-less-equal2? b a))))

    ;; Concatenation `&` (D5)

    (define (cs-append a b)
      (cond ((and (list? a) (list? b))
              (append a b))
            ((and (cs-vector? a) (cs-vector? b))
              (let ((res (gvector)))
                (cs-gvector-add-all! res a)
                (cs-gvector-add-all! res b)
                res))
            ((and (bytevector? a) (bytevector? b))
              (bytevector-append a b))
            (else
              (string-append (cs-string a) (cs-string b)))))

    ;; Provisional printer (F9). It writes the common values in CS syntax; maps are not
    ;; sorted yet, and datatype values, tables and cell identifiers are written in
    ;; LispKit's form.

    (define (cs-scheme-string x)
      (let ((port (open-output-string)))
        (write x port)
        (get-output-string port)))

    (define (cs-number-string x)
      (cond ((nan? x) "nan")
            ((infinite? x) (if (positive? x) "inf" "-inf"))
            (else (number->string x))))

    (define (cs-join strs)
      (if (null? strs)
          ""
          (let loop ((res (car strs)) (strs (cdr strs)))
            (if (null? strs)
                res
                (loop (string-append res ", " (car strs)) (cdr strs))))))

    (define (cs-written x)
      (cond ((eq? x #t) "true")
            ((eq? x #f) "false")
            ((void? x) "{}")
            ((number? x) (cs-number-string x))
            ((symbol? x) (string-append "'" (symbol->string x)))
            ((null? x) "[]")
            ((list? x) (string-append "[" (cs-join (map cs-written x)) "]"))
            ((pair? x)
              (string-append (if (and (pair? (car x)) (not (list? (car x))))
                                 (string-append "(" (cs-written (car x)) ")")
                                 (cs-written (car x)))
                             " :: "
                             (cs-written (cdr x))))
            ((cs-vector? x)
              (let loop ((i (- (cs-vector-length x) 1)) (acc '()))
                (if (< i 0)
                    (string-append "#[" (cs-join acc) "]")
                    (loop (- i 1) (cons (cs-written (cs-vector-ref x i)) acc)))))
            ((bytevector? x)
              (let loop ((i (- (bytevector-length x) 1)) (acc '()))
                (if (< i 0)
                    (string-append "#u8[" (cs-join acc) "]")
                    (loop (- i 1) (cons (number->string (bytevector-u8-ref x i)) acc)))))
            ((hashtable? x)
              (if (zero? (hashtable-size x))
                  "[:]"
                  (string-append
                    "["
                    (cs-join (map (lambda (e)
                                    (string-append (if (symbol? (car e))
                                                       (symbol->string (car e))
                                                       (cs-written (car e)))
                                                   ": "
                                                   (cs-written (cdr e))))
                                  (hashtable->alist x)))
                    "]")))
            ((cs-record? x)
              (let* ((type (record-type x))
                     (n (length (record-type-field-names type #t))))
                (let loop ((i (- n 1)) (acc '()))
                  (if (< i 0)
                      (string-append (record-type-name type) "(" (cs-join acc) ")")
                      (loop (- i 1) (cons (cs-written (record-ref x i)) acc))))))
            (else (cs-scheme-string x))))

    (define (cs-string x)
      (cond ((string? x) x)
            ((char? x) (string x))
            ((symbol? x) (symbol->string x))
            ((void? x) "")
            (else (cs-written x))))

    (define (cs-write x . port)
      (write-string (cs-written x) (if (pair? port) (car port) (current-output-port))))

    (define (cs-display x . port)
      (write-string (cs-string x) (if (pair? port) (car port) (current-output-port))))

    ;; Indexing (D9)

    (define (cs-check-index obj idx n default)
      (cond ((not (exact-integer? idx))
              (error "index $0 of $1 is not an exact integer" idx obj))
            ((and (>= idx 0) (< idx n))
              #t)
            ((pair? default)
              #f)
            ((zero? n)
              (error "index $0 out of range; $1 is empty" idx obj))
            (else
              (error "index $0 out of range for $1; valid indices are 0 to $2" idx obj (- n 1)))))

    (define (multi-ref obj key . default)
      (cond ((list? obj)
              (if (cs-check-index obj key (length obj) default)
                  (list-ref obj key)
                  (car default)))
            ((cs-vector? obj)
              (if (cs-check-index obj key (cs-vector-length obj) default)
                  (cs-vector-ref obj key)
                  (car default)))
            ((string? obj)
              (if (cs-check-index obj key (string-length obj) default)
                  (string-ref obj key)
                  (car default)))
            ((bytevector? obj)
              (if (cs-check-index obj key (bytevector-length obj) default)
                  (bytevector-u8-ref obj key)
                  (car default)))
            ((hashtable? obj)
              (let ((value (hashtable-ref obj key cs-missing)))
                (cond ((not (eq? value cs-missing)) value)
                      ((pair? default) (car default))
                      (else (error "key $0 not found in $1" key obj)))))
            ((cs-record? obj)
              (if (symbol? key)
                  (member-ref obj key)
                  (let ((n (length (record-type-field-names (record-type obj) #t))))
                    (if (cs-check-index obj key n default)
                        (record-ref obj key)
                        (car default)))))
            (else
              (error "cannot index $0 with $1" obj key))))

    (define (multi-set! obj key value)
      (cond ((or (null? obj) (pair? obj))
              (error "cannot modify $0: lists are immutable" obj))
            ((gvector? obj)
              (cs-check-index obj key (gvector-length obj) '())
              (gvector-set! obj key value))
            ((vector? obj)
              (cs-check-index obj key (vector-length obj) '())
              (vector-set! obj key value))
            ((string? obj)
              (cs-check-index obj key (string-length obj) '())
              (string-set! obj key value))
            ((bytevector? obj)
              (cs-check-index obj key (bytevector-length obj) '())
              (bytevector-u8-set! obj key value))
            ((hashtable? obj)
              (hashtable-set! obj key value))
            ((cs-record? obj)
              (if (symbol? key)
                  (member-set! obj key value)
                  (let ((names (record-type-field-names (record-type obj) #t)))
                    (cs-check-index obj key (length names) '())
                    (member-set! obj (list-ref names key) value))))
            (else
              (error "cannot index $0 with $1" obj key)))
      (void))

    ;; Records (F4)

    ;; Maps record types defined in CS to the list of their mutable fields
    (define cs-record-types (make-eq-hashtable))

    (define (cs-register-record! type mutable-fields)
      (hashtable-set! cs-record-types type mutable-fields)
      (void))

    ;; Returns #t if field `name` of record type `type` may be modified. Fields of record
    ;; types that were not defined in CS are assumed to be mutable.
    (define (cs-field-mutable? type name)
      (let loop ((t type))
        (cond ((not (record-type? t))
                #t)
              ((memq name (record-type-field-names t))
                (let ((mutable (hashtable-ref cs-record-types t cs-missing)))
                  (or (eq? mutable cs-missing) (and (memq name mutable) #t))))
              (else
                (loop (record-type-parent t))))))

    ;; Returns a constructor for record type `type` that calls `make` and that supports the
    ;; deconstruction protocol of `(lispkit datatype)`, so that records can be matched.
    (define (cs-record-constructor type make name)
      (let ((n (length (record-type-field-names type #t))))
        (lambda args
          (if (datatype-deconstruction? args)
              (let ((v (cadr args)))
                (if (record? v type)
                    (let loop ((i (- n 1)) (fields '()))
                      (if (< i 0)
                          fields
                          (loop (- i 1) (cons (record-ref v i) fields))))
                    #f))
              (if (= (length args) n)
                  (apply make args)
                  (error "$0 expects $1 arguments, but received $2" name n (length args)))))))

    ;; Member access (F4)

    (define (member-ref obj name)
      (cond ((cs-record? obj)
              (record-ref obj (record-type-field-index (record-type obj) name)))
            ((hashtable? obj)
              (let ((value (hashtable-ref obj name cs-missing)))
                (if (eq? value cs-missing)
                    (error "$0 has no member $1" obj name)
                    value)))
            (else
              (error "$0 has no member $1" obj name))))

    (define (member-set! obj name value)
      (cond ((cs-record? obj)
              (let ((type (record-type obj)))
                (if (cs-field-mutable? type name)
                    (record-set! obj (record-type-field-index type name) value)
                    (error "cannot modify immutable field $0 of $1" name obj))))
            ((hashtable? obj)
              (hashtable-set! obj name value))
            (else
              (error "cannot set member $0 of $1" name obj)))
      (void))

    ;; Datatypes (F10)

    ;; Maps datatypes defined in CS to a list of (constructor parameter ...) lists
    (define cs-datatypes (make-eq-hashtable))

    (define (cs-register-datatype! type variants)
      (hashtable-set! cs-datatypes type variants)
      (void))

    ;; Iteration protocol (F2, F7)

    (define cs-end (list 'end))

    (define (cs-end? x)
      (eq? x cs-end))

    (define (make-index-iterator coll len ref)
      (let ((i 0))
        (lambda ()
          (if (< i (len coll))
              (let ((x (ref coll i)))
                (set! i (+ i 1))
                x)
              cs-end))))

    ;; Returns a procedure that yields the next element of `coll` on every call, or the
    ;; end marker (see `cs-end?`) once all elements have been returned.
    (define (make-iterator coll)
      (cond ((or (null? coll) (pair? coll))
              (let ((xs coll))
                (lambda ()
                  (if (pair? xs)
                      (let ((x (car xs)))
                        (set! xs (cdr xs))
                        x)
                      cs-end))))
            ((gvector? coll)
              (make-index-iterator coll gvector-length gvector-ref))
            ((vector? coll)
              (make-index-iterator coll vector-length vector-ref))
            ((string? coll)
              (make-index-iterator coll string-length string-ref))
            ((bytevector? coll)
              (make-index-iterator coll bytevector-length bytevector-u8-ref))
            ((hashtable? coll)
              (make-iterator (hashtable->alist coll)))
            ((procedure? coll)
              (lambda ()
                (let ((x (coll)))
                  (if (eof-object? x) cs-end x))))
            (else
              (error "$0 is not iterable" coll))))

    (define (cs-car x)
      (if (pair? x) (car x) (error "cannot destructure $0: not a pair" x)))

    (define (cs-cdr x)
      (if (pair? x) (cdr x) (error "cannot destructure $0: not a pair" x)))

    (define (cs-check-step step)
      (cond ((not (real? step))
              (error "loop step $0 is not a real number" step))
            ((zero? step)
              (error "loop step must not be zero"))
            (else
              step)))

    (define (cs-in-bound? i bound step kind)
      (case kind
        ((to) (if (positive? step) (<= i bound) (>= i bound)))
        ((below) (< i bound))
        (else (> i bound))))

    ;; Returns the elements of `coll` as a list (for spread arguments and elements)
    (define (cs-spread coll)
      (if (list? coll)
          coll
          (cs-reverse-append coll '())))

    ;; Conses the elements of `coll` onto `acc` in reverse order
    (define (cs-reverse-append coll acc)
      (let ((next (make-iterator coll)))
        (let loop ((acc acc))
          (let ((x (next)))
            (if (cs-end? x) acc (loop (cons x acc)))))))

    (define (cs-gvector-add-all! gv coll)
      (let ((next (make-iterator coll)))
        (let loop ()
          (let ((x (next)))
            (if (not (cs-end? x))
                (begin (gvector-add! gv x) (loop)))))))

    ;; Numbers

    (define inf +inf.0)
    (define nan +nan.0)

    ;; Not yet supported: tables (F11) and spreadsheet references (F5, F12)

    (define (cs-unsupported name)
      (lambda args
        (error "$0 is not yet supported" name)))

    (define cs-table (cs-unsupported 'table))
    (define table-ref (cs-unsupported 'table-ref))
    (define range->table (cs-unsupported 'range->table))
    (define cell-ref (cs-unsupported 'cell-ref))
    (define range-ref (cs-unsupported 'range-ref))
    (define cell-id (cs-unsupported 'cell-id))
    (define cell-range (cs-unsupported 'cell-range))
    (define current-sheet (cs-unsupported 'current-sheet))
    (define cell-name (cs-unsupported 'cell-name))
  )
)
