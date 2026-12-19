;;; LispKit CS Prelude
;;;
;;; Library `(lispkit cs runtime)` implements the runtime support for LispKit CS, the
;;; conventional syntax for LispKit: equality and ordering, `&`, indexing, member access, the
;;; iteration protocol of `for` loops and comprehensions, CS records and datatype
;;; registrations. Code generated from CS syntax refers to it through the CS core
;;; environment. Library `(lispkit cs)` exports its public part, which CS programs import by
;;; default; the helpers that only generated code uses are not part of it.
;;;
;;; Tables (F11) are data frames of `(lispkit data-frame)`, with void for missing values.
;;; Every table feature is a procedure of this library or of `(lispkit data-frame)`, so
;;; tables remain usable from Scheme code.
;;;
;;; Spreadsheet references (F5, F12) read cells of sheets, which are host objects
;;; implemented in Swift (`CSSheet`). Cell identifiers and ranges are records of this
;;; library; reading cells, evaluating formulas and recording what they read is done
;;; together with `(lispkit cs native)`.
;;;
;;; The printer (F9) and `cs-load`, which loads CS files, are implemented natively by
;;; `(lispkit cs native)`.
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

(define-library (lispkit cs runtime)

  (export cs-equal?
          cs-less?
          cs-less-equal?
          cs-greater?
          cs-greater-equal?
          cs-append
          cs-string
          cs-write
          cs-display
          cs-write-string
          cs-display-string
          cs-load
          cs-ref
          cs-set!
          ??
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
          table?
          make-table
          table-columns
          table-size
          table-rows
          table-with-column
          table-filter
          table-select
          table-sort
          table-append
          table-ref
          range->table
          cell-ref
          range-ref
          cs-invalid-reference
          cell-id
          cell-id?
          cell-id-sheet
          cell-id-column
          cell-id-row
          cell-range
          cell-range?
          cell-range-sheet
          cell-range-column1
          cell-range-row1
          cell-range-column2
          cell-range-row2
          range-values
          current-sheet
          sheet?
          sheet-name
          formula?
          cell-name
          range-name
          name->cell-id
          name->cell-range
          cs-evaluate-formula)

  (import (lispkit base)
          (lispkit hashtable)
          (lispkit record)
          (lispkit gvector)
          (lispkit date-time)
          (lispkit internal)
          (lispkit data-frame)
          (lispkit cs native))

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
            ((and (data-frame? a) (data-frame? b))
              (and (equal? (data-frame-column-names a) (data-frame-column-names b))
                   (cs-equal? (data-frame->rows a (void)) (data-frame->rows b (void)))))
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

    (define (cs-append a . rest)
      (let loop ((res a) (rest rest))
        (if (pair? rest)
            (loop (cs-append2 res (car rest)) (cdr rest))
            res)))

    (define (cs-append2 a b)
      (cond ((and (list? a) (list? b))
              (append a b))
            ((and (cs-vector? a) (cs-vector? b))
              (let ((res (gvector)))
                (cs-gvector-add-all! res a)
                (cs-gvector-add-all! res b)
                res))
            ((and (bytevector? a) (bytevector? b))
              (bytevector-append a b))
            ((and (data-frame? a) (data-frame? b))
              (data-frame-append a b))
            (else
              (string-append (cs-string a) (cs-string b)))))

    ;; Printer (F9): implemented natively by `(lispkit cs native)`

    (define (cs-string x)
      (cs-display-string x))

    (define (cs-write x . port)
      (write-string (cs-write-string x) (if (pair? port) (car port) (current-output-port))))

    (define (cs-display x . port)
      (write-string (cs-display-string x) (if (pair? port) (car port) (current-output-port))))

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

    (define (cs-ref obj key . default)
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
              ;; A missing key yields the default, or void (`m[k] ?? d`)
              (hashtable-ref obj key (if (pair? default) (car default) (void))))
            ((data-frame? obj)
              (cond ((exact-integer? key)
                      (if (cs-check-index obj key (data-frame-row-count obj) default)
                          (data-frame-row obj key (void))
                          (car default)))
                    ((or (string? key) (symbol? key))
                      (cond ((data-frame-has-column? obj key) (cs-table-column obj key))
                            ((pair? default) (car default))
                            (else (error "table has no column $0" key))))
                    (else
                      (error "cannot index a table with $0; use a row index or a column name"
                             key))))
            ((cs-record? obj)
              (if (symbol? key)
                  (member-ref obj key)
                  (let ((n (length (record-type-field-names (record-type obj) #t))))
                    (if (cs-check-index obj key n default)
                        (record-ref obj key)
                        (car default)))))
            (else
              (error "cannot index $0 with $1" obj key))))

    (define (cs-set! obj key value)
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
            ((data-frame? obj)
              (error "cannot modify a table: tables are immutable"))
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

    ;; `a ?? b`: the value of `a`, or the value of `b` if `a` is void; `b` is only
    ;; evaluated if needed. `(?? a b c)` is `(?? a (?? b c))`.
    (define-syntax ??
      (syntax-rules ()
        ((_ a) a)
        ((_ a b c ...)
          (let ((x a))
            (if (void? x) (?? b c ...) x)))))

    ;; Member access (F4)

    (define (member-ref obj name)
      (cond ((cs-record? obj)
              (record-ref obj (record-type-field-index (record-type obj) name)))
            ((hashtable? obj)
              ;; A missing key yields void, as for `m['name]`
              (hashtable-ref obj name (void)))
            ((data-frame? obj)
              (if (data-frame-has-column? obj name)
                  (cs-table-column obj name)
                  (error "table has no column $0" name)))
            ((sheet? obj)
              (table-ref obj name))
            ((cs-type-id obj)
              (cs-datatype-member obj name))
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
            ((data-frame? obj)
              (error "cannot set column $0 of a table: tables are immutable" name))
            ((sheet? obj)
              (error "cannot set member $0 of sheet $1: sheets are read-only" name obj))
            ((cs-variant-name obj)
              (error "cannot set member $0 of $1: datatype values are immutable" name obj))
            (else
              (error "cannot set member $0 of $1" name obj)))
      (void))

    ;; Datatypes (F10)

    ;; Maps the type ids of datatypes defined in CS to a list of
    ;; (constructor parameter ...) lists
    (define cs-datatypes (make-eq-hashtable))

    (define (cs-register-datatype! type variants)
      (hashtable-set! cs-datatypes type variants)
      (void))

    ;; Returns the argument of datatype value `obj` for parameter `name` of its variant
    (define (cs-datatype-member obj name)
      (let ((variants (hashtable-ref cs-datatypes (cs-type-id obj) #f)))
        (if (not variants)
            (error "$0 has no member $1" obj name)
            (let loop ((variants variants))
              (if (null? variants)
                  (error "$0 has no member $1" obj name)
                  (let ((args (deconstruct-datatype (caar variants) obj)))
                    (if args
                        (let find ((params (cdar variants)) (args args))
                          (cond ((or (null? params) (null? args))
                                  (error "variant $0 has no member $1" (cs-variant-name obj) name))
                                ((eq? (car params) name)
                                  (car args))
                                (else
                                  (find (cdr params) (cdr args)))))
                        (loop (cdr variants)))))))))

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
            ((data-frame? coll)
              (make-index-iterator coll
                                   data-frame-row-count
                                   (lambda (t i) (data-frame-row t i (void)))))
            ((cell-range? coll)
              (cs-range-iterator coll))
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
          (reverse (cs-reverse-append coll '()))))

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

    ;; Tables (F11)

    ;; Tables are data frames of `(lispkit data-frame)`. Void denotes a missing value, both
    ;; when tables are created and when their values are read.

    (define table? data-frame?)

    ;; The column types of `(lispkit data-frame)` which tables support
    (define cs-column-types '(integer double boolean string date data array object))

    ;; Returns column name `name`, a string or symbol, as a string
    (define (cs-column-name name)
      (cond ((string? name) name)
            ((symbol? name) (symbol->string name))
            (else (error "invalid column name $0; column names are strings or symbols" name))))

    ;; Returns column type `type`, a symbol or string, as a symbol
    (define (cs-column-type type)
      (let ((type (if (string? type) (string->symbol type) type)))
        (if (memq type cs-column-types)
            type
            (error "unknown column type $0; the column types are $1" type cs-column-types))))

    ;; Converts `types`, an association list or a map from column names to column types,
    ;; into an association list mapping strings to symbols
    (define (cs-column-types-alist types)
      (map (lambda (entry)
             (cons (cs-column-name (car entry)) (cs-column-type (cdr entry))))
           (if (hashtable? types) (hashtable->alist types) types)))

    ;; Returns #t if `x` can be stored in a table. Exact rationals and bignums are stored as
    ;; floating-point numbers, symbols as strings and vectors as lists.
    (define (cs-table-storable? x)
      (or (real? x) (string? x) (symbol? x) (bytevector? x) (date-time? x) (null? x)
          (pair? x) (cs-vector? x)))

    ;; Checks that column `name` with column type `type` (#f if inferred) can store `values`.
    ;; In `(lispkit data-frame)`, `#f` is a missing value in all but boolean columns, so
    ;; false may only appear in boolean columns.
    (define (cs-check-column name values type)
      (let loop ((vals values) (false #f) (other #f))
        (if (pair? vals)
            (let ((v (car vals)))
              (cond ((eq? v #f)
                      (loop (cdr vals) #t other))
                    ((or (eq? v #t) (eq? v (void)))
                      (loop (cdr vals) false other))
                    ((cs-table-storable? v)
                      (loop (cdr vals) false (or other v)))
                    (else
                      (error "column $0 cannot store $1" name v))))
            (cond ((and other (eq? type 'boolean))
                    (error "column $0 of type boolean cannot store $1" name other))
                  ((and false (or other (and type (not (eq? type 'boolean)))))
                    (error "column $0 mixes false with values of other types; {} is the missing value"
                           name))))))

    ;; Returns the rows of a table as a list of columns, each a list of values
    (define (cs-transpose rows n)
      (let ((columns (make-vector n '())))
        (for-each (lambda (row)
                    (let loop ((i 0) (row row))
                      (if (pair? row)
                          (begin
                            (vector-set! columns i (cons (car row) (vector-ref columns i)))
                            (loop (+ i 1) (cdr row))))))
                  (reverse rows))
        (vector->list columns)))

    ;; Creates a table with column names `names`, the given `rows`, and column types
    ;; `types`, an association list or map from column names to types. Table literals map
    ;; to calls of this procedure.
    (define (cs-table names rows types)
      (let* ((names (map cs-column-name (cs-spread names)))
             (types (cs-column-types-alist types))
             (n (length names))
             (rows (map (lambda (row)
                          (let ((row (if (or (list? row) (cs-vector? row))
                                         (cs-spread row)
                                         (error "table row $0 is not a list of values" row))))
                            (if (= (length row) n)
                                row
                                (error "table row $0 has $1 values, but there are $2 columns"
                                       row (length row) n))))
                        (cs-spread rows)))
             (columns (cs-transpose rows n)))
        (for-each (lambda (name values)
                    (let ((type (assoc name types)))
                      (cs-check-column name values (and type (cdr type)))))
                  names columns)
        (make-data-frame (map cons names columns) types)))

    (define (make-table names rows . types)
      (cs-table names rows (if (pair? types) (car types) '())))

    ;; Returns column `name` of table `t` as a growable vector
    (define (cs-table-column t name)
      (vector->gvector (data-frame-column t name (void))))

    (define (table-columns t)
      (data-frame-column-names t))

    (define (table-size t)
      (data-frame-row-count t))

    (define (table-rows t)
      (data-frame->rows t (void)))

    ;; Returns a table in which column `name` of `t` has the given values; the column is
    ;; added if `t` has no column `name`
    (define (table-with-column t name values . type)
      (let ((name (cs-column-name name))
            (values (cs-spread values))
            (type (and (pair? type) (cs-column-type (car type)))))
        (cs-check-column name values type)
        (if type
            (data-frame-set-column t name values type)
            (data-frame-set-column t name values))))

    ;; Returns a table with the rows of `t` for which `pred` returns true
    (define (table-filter t pred)
      (let ((n (data-frame-row-count t)))
        (let loop ((i 0) (indices '()))
          (if (< i n)
              (loop (+ i 1) (if (pred (data-frame-row t i (void))) (cons i indices) indices))
              (data-frame-select-rows t (reverse indices))))))

    ;; Returns a table with the columns `names` of `t`, in this order
    (define (table-select t names)
      (data-frame-select-columns t (map cs-column-name (cs-spread names))))

    ;; Returns `t` sorted by the given keys; a key is a column name or a pair
    ;; `name :: 'descending`
    (define (table-sort t key . keys)
      (data-frame-sort t (cons key keys)))

    (define (table-append t . ts)
      (apply data-frame-append t ts))

    ;; Spreadsheet references (F5, F12)

    ;; Sheets are host objects (`sheet?`, `sheet-name`); `current-sheet` returns the sheet
    ;; of the formula being evaluated, and `table-ref` a named table of a sheet. A sheet of
    ;; `#f` stands for the current sheet. Coordinates are zero-based.

    ;; Cell identifiers: the sheet is a sheet object, never #f
    (define-record-type <cell-id>
      (make-cell-id sheet column row)
      cell-id?
      (sheet cell-id-sheet)
      (column cell-id-column)
      (row cell-id-row))

    ;; Ranges: whole columns and rows have #f for the missing coordinates
    (define-record-type <cell-range>
      (make-cell-range sheet column1 row1 column2 row2)
      cell-range?
      (sheet cell-range-sheet)
      (column1 cell-range-column1)
      (row1 cell-range-row1)
      (column2 cell-range-column2)
      (row2 cell-range-row2))

    ;; The fields of cell identifiers and ranges are immutable
    (cs-register-record! <cell-id> '())
    (cs-register-record! <cell-range> '())

    (define (cs-check-coordinate x)
      (if (and (exact-integer? x) (>= x 0))
          x
          (error "invalid sheet coordinate $0; coordinates are non-negative exact integers" x)))

    (define (cell-id sheet column row)
      (make-cell-id (cs-sheet sheet) (cs-check-coordinate column) (cs-check-coordinate row)))

    (define (cs-min a b)
      (and a (if (< b a) b a)))

    (define (cs-max a b)
      (and a (if (> b a) b a)))

    ;; Creates a range; the corners are normalized, so `C3:A1` is the range `A1:C3`
    (define (cell-range sheet column1 row1 column2 row2)
      (let ((sheet (cs-sheet sheet)))
        (for-each (lambda (x) (if x (cs-check-coordinate x))) (list column1 row1 column2 row2))
        (cs-reference-name column1 row1 column2 row2) ; checks the kinds of the coordinates
        (make-cell-range sheet
                         (cs-min column1 column2) (cs-min row1 row2)
                         (cs-max column1 column2) (cs-max row1 row2))))

    ;; Records range `r` as a dependency of the formula being evaluated
    (define (cs-record-range r)
      (cs-record-range! (cell-range-sheet r)
                        (cell-range-column1 r) (cell-range-row1 r)
                        (cell-range-column2 r) (cell-range-row2 r)))

    ;; Returns the value of a cell; `(cell-ref id)` or `(cell-ref sheet column row ...)`.
    ;; References map to `(cell-ref sheet column row column-abs row-abs)`.
    (define (cell-ref sheet . args)
      (cond ((and (cell-id? sheet) (null? args))
              (cs-read-cell (cell-id-sheet sheet) (cell-id-column sheet) (cell-id-row sheet) #t))
            ((and (pair? args) (pair? (cdr args)) (<= (length args) 4))
              (cs-read-cell (cs-sheet sheet)
                            (cs-check-coordinate (car args))
                            (cs-check-coordinate (cadr args))
                            #t))
            (else
              (error "cell-ref expects a cell identifier, or a sheet, a column and a row"))))

    ;; The invalid reference `#REF` maps to `(cs-invalid-reference)`
    (define (cs-invalid-reference)
      (error "invalid reference #REF: the referenced cells were deleted or lie off the sheet"))

    ;; Returns a range; references map to
    ;; `(range-ref sheet column1 row1 column2 row2 column1-abs row1-abs column2-abs row2-abs)`
    (define (range-ref sheet column1 row1 column2 row2 . abs)
      (let ((r (cell-range sheet column1 row1 column2 row2)))
        (cs-record-range r)
        r))

    ;; Reads the cell at `column` and `row` of `sheet`; a pending formula cell is computed
    ;; first. If `record` is true, the cell is recorded as a dependency.
    (define (cs-read-cell sheet column row record)
      (let ((v (cs-sheet-cell sheet column row record)))
        (if (formula? v)
            (cs-compute-cell sheet column row v)
            v)))

    ;; Evaluates `formula` and returns `(ok . value)` or `(error . obj)`
    (define (cs-run-formula formula)
      (guard (e (#t (cons 'error e)))
        (cons 'ok ((cs-formula-procedure formula)))))

    ;; Computes the pending formula of a cell within the current evaluation; errors of the
    ;; formula are raised in the code that reads the cell
    (define (cs-compute-cell sheet column row formula)
      (cs-begin-formula! sheet column row)
      (let ((outcome (cs-run-formula formula)))
        (cs-end-formula! outcome)
        (if (eq? (car outcome) 'ok)
            (cdr outcome)
            (raise (cdr outcome)))))

    ;; Evaluates a formula for `CSContext.evaluate`; `column` and `row` are #f for a formula
    ;; that does not belong to a cell
    (define (cs-evaluate-formula sheet column row formula)
      (cs-begin-formula! sheet column row)
      (cs-end-formula! (cs-run-formula formula)))

    ;; Returns the bounds `(column1 row1 column2 row2)` of range `r`, with whole columns and
    ;; rows limited to the used area of the sheet, or #f if `r` contains no cells
    (define (cs-range-bounds r)
      (let ((c1 (cell-range-column1 r))
            (r1 (cell-range-row1 r))
            (c2 (cell-range-column2 r))
            (r2 (cell-range-row2 r)))
        (if (and c1 r1)
            (list c1 r1 c2 r2)
            (let ((area (cs-used-area (cell-range-sheet r))))
              (and area
                   (list (or c1 (car area)) (or r1 (cadr area))
                         (or c2 (caddr area)) (or r2 (cadddr area))))))))

    ;; Returns an iterator over the cells of range `r` in row-major order, yielding
    ;; `(id . value)` pairs; empty cells are included with a void value
    (define (cs-range-iterator r)
      (cs-record-range r)
      (let ((bounds (cs-range-bounds r))
            (sheet (cell-range-sheet r)))
        (if (not bounds)
            (lambda () cs-end)
            (let ((c1 (car bounds))
                  (c2 (caddr bounds))
                  (r2 (cadddr bounds))
                  (column (car bounds))
                  (row (cadr bounds)))
              (lambda ()
                (if (> row r2)
                    cs-end
                    (let ((cell (cons (make-cell-id sheet column row)
                                      (cs-read-cell sheet column row #f))))
                      (if (< column c2)
                          (set! column (+ column 1))
                          (begin (set! column c1) (set! row (+ row 1))))
                      cell)))))))

    ;; Returns the values of the non-empty cells of range `r` in row-major order
    (define (range-values r)
      (let ((next (cs-range-iterator r)))
        (let loop ((acc '()))
          (let ((cell (next)))
            (cond ((cs-end? cell) (reverse acc))
                  ((void? (cdr cell)) (loop acc))
                  (else (loop (cons (cdr cell) acc))))))))

    ;; Returns the rows of range `r` as lists of values
    (define (cs-range-rows r)
      (cs-record-range r)
      (let ((bounds (cs-range-bounds r))
            (sheet (cell-range-sheet r)))
        (if (not bounds)
            '()
            (let loop ((row (cadddr bounds)) (rows '()))
              (if (< row (cadr bounds))
                  rows
                  (loop (- row 1)
                        (cons (let cols ((column (caddr bounds)) (values '()))
                                (if (< column (car bounds))
                                    values
                                    (cols (- column 1)
                                          (cons (cs-read-cell sheet column row #f) values))))
                              rows)))))))

    ;; Returns the named table `name` of `sheet`. A table that is a region of the sheet is
    ;; read from its cells, like `range->table`; other tables are data frames given by the
    ;; sheet.
    (define (table-ref sheet name)
      (let ((area (cs-table-area sheet name)))
        (if area
            (range->table (make-cell-range (cs-sheet sheet)
                                           (car area) (cadr area) (caddr area) (cadddr area)))
            (cs-sheet-table sheet name))))

    ;; Converts range `r`, whose first row holds the column names, into a table
    (define (range->table r)
      (let ((rows (cs-range-rows r)))
        (if (null? rows)
            (error "range $0 has no header row" r))
        (for-each (lambda (name)
                    (if (not (and (string? name) (> (string-length name) 0)))
                        (error "the header row of range $0 contains $1, which is not a column name"
                               r name)))
                  (car rows))
        (cs-table (car rows) (cdr rows) '())))

    ;; Cell and range names (F5)

    (define (cell-name id)
      (if (cell-id? id)
          (cs-reference-name (cell-id-column id) (cell-id-row id))
          (error "$0 is not a cell identifier" id)))

    (define (range-name r)
      (if (cell-range? r)
          (cs-reference-name (cell-range-column1 r) (cell-range-row1 r)
                             (cell-range-column2 r) (cell-range-row2 r))
          (error "$0 is not a range" r)))

    (define (name->cell-id sheet name)
      (let ((ref (cs-parse-reference name)))
        (if (eq? (car ref) 'cell)
            (make-cell-id (cs-sheet sheet) (cadr ref) (caddr ref))
            (error "invalid cell name $0" name))))

    (define (name->cell-range sheet name)
      (let ((ref (cdr (cs-parse-reference name))))
        (cell-range sheet (car ref) (cadr ref) (caddr ref) (cadddr ref))))
  )
)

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
          cs-load
          cs-ref
          cs-set!
          ??
          member-ref
          member-set!
          make-iterator
          cs-register-datatype!
          inf
          nan
          cs-table
          table?
          make-table
          table-columns
          table-size
          table-rows
          table-with-column
          table-filter
          table-select
          table-sort
          table-append
          table-ref
          range->table
          cell-ref
          range-ref
          cell-id
          cell-id?
          cell-id-sheet
          cell-id-column
          cell-id-row
          cell-range
          cell-range?
          cell-range-sheet
          cell-range-column1
          cell-range-row1
          cell-range-column2
          cell-range-row2
          range-values
          current-sheet
          sheet?
          sheet-name
          formula?
          cell-name
          range-name
          name->cell-id
          name->cell-range)

  (import (lispkit cs runtime))
)
