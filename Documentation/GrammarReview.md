# LispKit CS grammar review — revision 14

This document accompanies `Sources/LispKitCS/Grammar.bnf`. Revision 14 encloses import modifiers in parentheses, reserves `extends`, and makes lines starting with `-` or `+` after a complete statement an error (L11). Revision 13 made semicolons optional at the end of a line. The decisions are applied to the grammar; this document records them, explains the resulting design, and lists corner cases and the questions that are still open. Markers such as **[L1]** also appear as comments in `Grammar.bnf`.

`Grammar.bnf` has four parts:

- **Part 1.1**: the R7RS lexical syntax (R7RS draft 7, section 7.1.1), unchanged since revision 1.
- **Part 1.2**: the LispKit CS lexical syntax, following the Dylan approach (L1).
- **Part 2**: the syntactic grammar, with all decisions applied.
- **Part 3**: the R7RS datum syntax (section 7.1.2) for embedded s-expressions.

---

## Decision log

### Defaults for missing keys (after milestone 10)

| Item | Decision | Where |
|---|---|---|
| `cs-ref` | `multi-ref` and `multi-set!` are renamed `cs-ref` and `cs-set!`, without aliases, so that CS programs never need the old names; the `cs-` prefix marks them as procedures of `(lispkit cs)` and avoids clashes with names in Scheme code. `cs-ref` keeps its optional default | D9, prelude |
| Missing keys | Looking up a key that a map does not contain yields void, with `m[k]` as with `m.k`, as Swift dictionaries yield `nil`. Indices out of range for lists, vectors, strings and bytevectors, unknown record fields and table columns remain errors | D9, F4 |
| `??` | `a ?? b` is `a` unless `a` is void, then `b`; `b` is only evaluated if needed. It is right-associative and lies between the comparisons and `::`, as Swift's `??` lies between comparisons and ranges, so `(m[k] ?? 0) + 1` needs parentheses. It translates to the syntax `(?? a b)` of `(lispkit cs)`, which accepts more operands for chains | D3, D5 |

### Formatter and syntax conversion (milestone 7)

| Item | Decision | Where |
|---|---|---|
| Layout | A Wadler-style layout engine (`CSLayout`); two spaces per level, 92 columns (`CSFormatOptions`). Groups that fit stay on one line; bodies of `:=` move to the next line when they do not fit | — |
| What formatting keeps | Comments, single blank lines, parentheses, `@(…)`, the spelling of literals and operators. Semicolons at line ends are removed. Programs with syntax errors are not formatted | — |
| Comments in expressions | A comment inside an expression moves to the line before its innermost statement or element; comments between statements and at the ends of lines stay where they are | — |
| CS to LispKit | Readable Scheme from the translator: plain names, flattened `+ - * / cs-append`, `cond`, `when`, `let*`, `match`; imports for the libraries of the names used. For loops, comprehensions, spreads and table literals have no readable form and are converted to their full translation with a warning | D12 |
| LispKit to CS | Read with LispKit's reader; forms and macros without CS form are embedded with `@( … )` and a warning. `(current-sheet)` becomes `self`, `(table-ref S 'T)` becomes `S.T` | D11, F12 |
| Comparisons | `=`, `<`, `<=`, `>`, `>=` become `==`, `<`, …; `equal?` stays a call, since CS's `==` is `cs-equal?` | D5 |
| `cs-append` | Variadic, a left fold, so that `a & b & c` converts to one call | D5 |
| Tools | REPL flags `--format`, `--to-lispkit`, `--to-cs`; in CS Sheets, Format Script (⇧⌥F) and converting a formula cell between `=` and `#=` | F9 |

### Sheet changes (milestone 10)

| Item | Decision | Where |
|---|---|---|
| Invalid references | `#REF` is a reference token for cells that do not exist; it can be qualified (`Data.#REF`) and is written `|#REF|`, `|Data.#REF|` in LispKit syntax, since LispKit's reader ends a symbol at `#`. It translates to `(cs-invalid-reference)`, which raises an error when evaluated; editors mark it with a warning | F5 |
| Relocation off the sheet | `relocated(columns:rows:)` turns references that leave the sheet into `#REF` instead of throwing | F5 |
| Inserting and deleting | `CSSheetChange` (insert or delete rows or columns); `CSReference`, `CSArea` and `CSFormula` have `adjusted(for:)`. References follow the cells regardless of `$`; ranges grow and shrink; references whose cells are all deleted become `#REF`. Unqualified references are adjusted only in formulas of the changed sheet, `self.A1` likewise, `Data.A1` where `Data` is the changed sheet | F5 |
| Programs | References in the program are not adjusted, as macro code in other spreadsheets is not | F12 |
| Region tables | A named table may be a region of its sheet: `CSSheet.tableArea(named:)` returns its area, header row first, and `table-ref` reads it from the cells like `range->table`, recording the table and its range. Regions follow inserted and deleted rows and columns; deleting the header row removes the table | F12 |
| Copying cells | `CSGridSheet` implements `copy`, `paste` and `fill`, relocating formulas; `CSCellClip` holds the inputs with their origin and converts to and from TSV | — |

### After milestone 4

| Item | Decision | Where |
|---|---|---|
| `self` | The keyword for the current sheet is `self`, not `Self`, in line with the lowercase keywords of CS. With references enabled, `self` is reserved and cannot name variables or parameters | F12, L9 |
| Formulas in LispKit syntax | `CSOptions.syntax` (`.cs` or `.lispkit`) says in which syntax a program or formula is written; `CSOptions.lispkitFormula` is LispKit syntax with references. Users enter a formula in LispKit syntax with `#=` instead of `=`. It is one datum read by LispKit's reader | F12 |
| Reference symbols | In LispKit syntax with references, every symbol shaped like a reference (`A1`, `$B$3`, `A1:C9`, `B*`, `*3`, `Data.A1`, `self.A1`) becomes the call that the CS reference translates to; the part before the last `.` is a variable holding a sheet. Quoted data and vector literals are left alone, unquoted parts of quasiquoted data are code. There is no binding analysis, as in CS. `self` alone is an ordinary symbol, and the current sheet is `(current-sheet)`; tables are read with `table-ref` | F5, F12 |
| Printing values of formulas | Values are written in the syntax of their formula: `#t` and `(1 2)` for `#=` formulas, `true` and `[1, 2]` for `=` formulas (`CSContext.write(_:syntax:)`, `display(_:syntax:)`, `CSFormula.syntax`) | F9, F12 |
| `cs-load` | Loads CS files in CS syntax, also when called from code in LispKit syntax; references are enabled as in the calling code | F12 |
| Map keys | Keys are ordinary expressions, evaluated like values: `[k: v for (k, v) in t]` uses the value of `k`, and symbol keys are quoted, `['width: 3]`. This replaces identifier keys that denoted symbols and parenthesized keys for computed values | D10, F7 |
| Quoted collections | `'[a, b, c]` and `'[a: 1, b: [x, y]]` are list and map literals of data: identifiers are symbols, nested collections are data. Lists are constants; maps and vectors are created fresh | D11 |
| Printing symbols | As in LispKit, symbols are written as names, also within collections and as map keys: `'[a, b]`, `['a, 'b]` both print as `[a, b]`, and `['a: 1]` as `[a: 1]`. The written form of data is a quoted collection without its quote | F9 |

### Spreadsheet references and host model (milestone 4)

| Item | Decision | Where |
|---|---|---|
| Sheets | A host subclasses `CSSheet`, which answers reads of cells, the used area and named tables from the host's own model; sheets are LispKit values | F12 |
| Sheet names | Bound as variables in the environment of the formulas (`CSContext.bind(sheet:in:)`); a definition of the same name hides the sheet | F5, F12 |
| Hosts | Implemented in Swift; sheets implemented in Scheme are left for later | F12 |
| Formulas | `CSContext.makeFormula` parses and translates a formula once; `CSContext.evaluate` returns its value or error and its dependencies, and never throws | F12 |
| Dependencies | Recorded as cells, ranges and tables are read: a cell by `cell-ref`, a whole range by `range-ref` (also if it is never iterated), a table by `table-ref`; also for failed evaluations | F12 |
| Pending cells | A sheet returns a formula cell whose value is unknown as pending; CS evaluates it within the evaluation that reads it and reports the result back to the sheet | F12 |
| Cycles | CS detects circular references among pending cells; every formula on the cycle fails | F12 |
| Current sheet | Dynamic: the sheet of the innermost formula being evaluated, so functions called from a formula see its sheet; `CSContext.defaultSheet` outside of formulas | F12 |
| Relocation | Formulas keep their references with `$` markers and source positions; `relocated(columns:rows:)` moves the relative ones | F5 |
| Reference implementation | `CSWorkbook` with `CSGridSheet`; the REPL loads CSV files as sheets with `--sheet` | — |
| Procedures | `cell-ref`, `range-ref`, `cell-id`, `cell-range` and their predicates and accessors, `range-values`, `range->table`, `table-ref`, `current-sheet`, `sheet?`, `sheet-name`, `formula?`, `cell-name`, `range-name`, `name->cell-id`, `name->cell-range` | prelude |

### Tables (milestone 3)

| Item | Decision | Where |
|---|---|---|
| Scheme access | Tables stay usable from Scheme: every table feature is a procedure of `(lispkit cs)` or `(lispkit data-frame)`, and the translation only emits calls to them | F11 |
| Representation | A table is a plain data frame, without a wrapper | F11 |
| Missing values | Void is a missing value of `(lispkit data-frame)` itself, in every column type; its reading procedures take an optional value for missing cells | F11 |
| Values | Values a data frame cannot store are errors; rationals become doubles, symbols strings, vectors lists; `false` only in boolean columns | F11 |
| Equality, `&` | Equal names, row counts and cells (column types ignored); `&` appends rows | F11 |
| Procedures | `table?`, `make-table`, `table-columns`, `table-size`, `table-rows`, `table-with-column`, `table-filter`, `table-select`, `table-sort`, `table-append` | F11 |
| REPL | One row per line; tables longer than 20 rows are abbreviated | F9 |

### Round 13 (answers to the open questions of revision 13)

| Question | Decision | Where |
|---|---|---|
| Q1 | Import modifiers go inside parentheses: `import lispkit.base, (srfi.1 only fold, reduce)`; `extends` becomes a reserved keyword | D14, L9, L11 |
| Q2 | A line starting with `-`, `−` or `+` after a complete statement is an error (rule N4) | L11 |

### Round 12 (optional semicolons)

| Item | Decision | Where |
|---|---|---|
| L11 | Line breaks separate statements where the innermost bracket is `{` or at the top level, unless the statement is unfinished or the next line continues it | Part 1.2, `Sep` |
| W2 | A member access `.` may start a new line, so member chains can span lines | Part 1.2 |

### Round 11 (answers to the open questions of revision 11)

| Question | Decision | Where |
|---|---|---|
| Q1 | No date arithmetic with `+` and `-`; use `date-time-add` and `date-time-diff-seconds` | F13 |
| Q2 | Date literals without a zone use the device's time zone | F13 |
| Q3 | No literals for durations or times of day | F13 |

### Round 10 (answers to the open questions of revision 10)

| Question | Decision | Where |
|---|---|---|
| Q1 | Date literals: `#date[2024-01-15T10:30 Europe/Zurich]` | F13 |
| Q2 | Records defined in Scheme cannot be used as patterns | F4 |

### Round 9 (answer to open question 1 of revision 9)

| Question | Decision | Where |
|---|---|---|
| Q1 | Table rows stay lists; no row views | F11 |

### Round 8 (answers to the open questions of revision 8)

| Question | Decision | Where |
|---|---|---|
| Q1 | Tables are always qualified by their sheet; `self` denotes the current sheet (`self.Sales`) | F12 |
| Q2 | Table rows are not maps, since maps lose the column order | F11 |
| Q3 | `match` supports records defined in CS, through protocol-aware constructors | F4, F10 |
| Q4 | `cell-name`, `range-name` and parsers for names | F5 |

### Round 7 (answer to open question 1 of revision 7)

| Question | Decision | Where |
|---|---|---|
| Q1 | Sheets use the host's own model; named tables within sheets are data frames (option C) | F12 |

### Round 6 (answers to the open questions of revision 6)

| Question | Decision | Where |
|---|---|---|
| Q1 | Variants without parameters keep their parentheses: `Empty()` | F10 |
| Q2 | Literal patterns use `equal?`; `match` of `(lispkit datatype)` is reused | F10 |
| Q3 | Member access on datatype values (`n.left`) | F4, F10 |
| Q4 | Tables are data frames of `(lispkit data-frame)` | F11 |
| Q5 | Zero-based coordinates and indices everywhere, including references (`A1` is column 0, row 0); this supersedes the one-based coordinates of round 2 | F5, F11 |
| Q6 | Sheet representation: options and tradeoffs for discussion | F12 |

### Round 5 (answers to the open questions of revision 5)

| Question | Decision | Where |
|---|---|---|
| Q1 | No list patterns in for headers | F2 |
| Q2 | Empty cells display as `""`, so `"Total: " & A1` works; arithmetic on void stays an error | F5, F9 |
| Q3 | Ranges evaluate to `cell-range` records, printed as `A1:C3` | F5 |
| Q4 | Sheets and cells are read-only; no assignment to references. Tables are data frames; table literals proposed | F5, F11 |
| Q5 | The printer sorts map entries by key | D10, F9 |
| — | Algebraic datatypes, derived patterns and `match` (new request) | F10 |

### Round 4 (answers to the open questions of revision 4)

| Question | Decision | Where |
|---|---|---|
| Q1 | Complex numbers with a non-zero imaginary part are not ordered | D5 |
| Q2 | Strings and characters compare by Unicode code points | D5 |
| Q3 | Cell identifiers are `cell-id` records of the prelude, printed as `A1` or `Data.A1` | F5, F9 |
| Q4 | A two-variable pattern in a for header destructures a pair; hashtable entries are pairs | F2 |
| Q5 | Iteration includes empty cells, with a void value | F5 |
| Q6 | Maps keep `equal?` keys, not `cs-equal?` | D10 |
| Q7 | Maps do not preserve insertion order | D10 |
| Q8 | No bare `throw` | F8 |

### Round 3 (answers to the open questions of revision 3)

| Question | Decision | Where |
|---|---|---|
| Q1 | Defining a name twice in one body is an error | D17 |
| Q2 | Forward references within a definition group (`letrec*`); no hoisting across groups | D17 |
| Q3 | No mixed-type comparisons; all real numbers compare with each other | D5 |
| Q4 | CS printer in the prelude; the REPL shows results in CS syntax | F9 |
| Q5 | `B*` and `*3` for whole columns and rows | F5 |
| Q6 | Range iteration yields cell objects `(id . value)` in row-major order | F5 |
| Q7 | Generator arguments `sum(x * x for x in xs)`, in addition to the bracketed form | F7 |
| Q8 | `throw e` | F8 |
| Q9 | Optional parameters with defaults `f(a, b = 1)`; no keyword parameters | D1 |
| Q10 | No string interpolation | — |
| Q11 | No early `return` | — |
| Q12 | Columns have at most three letters (`ZZZ`); no other limit | F5 |
| Q13 | Identifier keys are always symbols, also in comprehensions | F7 |

### Round 2 (answers to the open questions of revision 2)

| Question | Decision | Where |
|---|---|---|
| Q1 | Hygiene through a CS core environment (D12) | Part 2 header |
| Q2 | Definitions may follow expressions in blocks (D17) | `Body` |
| Q3 | `&` accepts non-strings and converts them | D5, prelude |
| Q4 | Generic comparisons through `cs-less?` and related procedures | operator table |
| Q5 | `%` and `mod` are both kept | operator table |
| Q6 | `$` markers in the AST, uppercase only, whole-column and whole-row ranges (`B*`, `*3`), one-based coordinates (zero-based since round 6) | F5, `colref`, `rowref` |
| Q7 | No pseudo-members | F4 |
| Q8 | No library definitions in CS | — |
| Q9 | No formula mode | L1 |
| Q10 | Comprehensions | F7 |
| Q11 | All vectors created by CS syntax are growable; no `#g[…]` | F1 |
| Q12 | `try e catch err => handler` (with `finally`) | F8 |

### Round 1 (feedback on revision 1)

| Item | Decision | Where |
|---|---|---|
| L1 | Dylan-style identifiers; binary operators need whitespace | Part 1.2, rule W1 |
| L2–L4 | Unsigned numbers, exact integer and rational literals (`1/3`), imaginary literals; numbers must end at a delimiter | Part 1.2, Numbers |
| L5 | Backquoted verbatim identifiers (Swift) | Part 1.2, Identifiers |
| L6 | `;` separates statements; `//` and nested `/* */` comments; trailing separators | Part 1.2, Part 2 |
| L9 | Case-sensitive keywords; `true`/`false`; Unicode aliases `≤ ≥ ≠ ¬ ∧ ∨ × ÷ −` | Part 1.2 |
| P1, P2 | Cover grammars for definitions, lambdas, assignments and multiple values | Part 2 |
| D1 | `x => e` has one parameter; `rest...` for rest parameters | `Parameters`, `Formals` |
| D2 | Keyword forms at the lowest level; `let` takes definitions | `Expression` |
| D3 | `::` is cons; `.` is member access | `ConsExpression`, `Suffix` |
| D4 | `-2 ^ 2` is -4; `not` binds more loosely than `==`; `!` binds tightly | operator table |
| D5 | Generic equality; `%` is `floor-remainder`; `/` is exact; `&` appends | operator table |
| D6 | Chained comparisons; `==`/`!=` are non-associative | `Comparison`, `Equality` |
| D7 | Multi-label `case`, optional final `default`, `switch` is a primary expression | `Switch` |
| D8 | Blocks: `begin`, `(let () …)` or spliced into bodies | `Block` |
| D9 | `cs-ref`/`cs-set!` in the prelude, indexed assignment | `Suffix`, `Target` |
| D10 | Keys are expressions, symbols are quoted; `equal?` hashtables, `[:]` | `Map` |
| D11 | Quote restricted to symbols, literals, `'( … )` and quoted collections `'[ … ]` | `Quote` |
| D13 | `while … unless ident do …` kept | `Expression` |
| D14 | Native import syntax (parenthesized modifiers since round 13: `import (srfi.1 only fold prefix s1-)`) | `Import` |
| D15 | Source positions via `.syntax`; not feasible with LispKit's compiler (see Implementation notes) | — |
| F1–F5 | Vectors, bytevectors, for loops, multiple values, records, spreadsheet references | Part 2 |

New in this revision: parenthesized import modifiers (D14) and rule N4 (L11). Revision 13 added optional semicolons (L11). Revision 12 settled the date questions (F13). Revision 11 added date literals (F13). Revision 10 kept table rows as lists (F11). Revision 9 added `self` (F12), record patterns (F4) and cell names (F5). Revision 8 added the sheet representation (F12). Revision 7 added member access on datatype values (F10), zero-based reference coordinates (F5) and the sheet options (F12). Revision 6 added algebraic datatypes and `match` (F10), table literals (F11) and range values (F5). Revision 5 added pair patterns in for headers (F2) and cell identifiers (F5). Revision 4 added optional parameters (D1), `throw` (F8), generator arguments (F7) and the CS printer (F9). Revision 3 added comprehensions (F7) and error handling (F8). The new open questions are at the end of this document.

---

## A short tour

The tour uses line breaks instead of semicolons (L11).

```
import lispkit.base, (srfi.1 only fold, reduce)

// Records and member access
record Point(x, mutable y)
norm(p) := sqrt(p.x ^ 2 + p.y ^ 2)
p := Point(3, 4)
p.y = 5

// Functions, lambdas and conditionals
fib(n) := if n < 2 then n else fib(n - 1) + fib(n - 2)
squares := map(x => x * x, [1, 2, 3, 4])
greet(name, greeting = "Hello") := greeting & ", " & name & "! You are " & age(name) & "."

// Blocks with definitions after expressions, loops and multiple values
report(xs) := {
  total := 0
  for x in xs if x > 0 do total = total + x
  display(total)
  average := total / length(xs)
  average
}
(q, r) := floor/(17, 5)
for i from 0 below 10 by 2, x in squares while x < 10 do display([i, x])

// Collections and comprehensions
v := #[1, 2, 3]
v[0] = 10
odd-squares := [x * x for x in xs if odd?(x)]
pairs := [[x, y] for x in xs for y in ys if x != y]
index := [name: string-length(name) for name in names]
total := sum(x * x for x in xs)

// Switch and error handling
size(n) := switch n {
  case 0: "none"
  case 1, 2, 3: "few"
  default: "many"
}
safe-div(a, b) := try a / b catch err => 0
check(x) := if x < 0 then throw ['negative, x] else x

// Algebraic datatypes and pattern matching
datatype Tree {
  case Empty()
  case Node(left, element, right) where Tree?(left) && Tree?(right)
}
insert(t, x) := match t {
  case Empty(): Node(Empty(), x, Empty())
  case Node(l, e, r) if x < e: Node(insert(l, x), e, r)
  case Node(l, e, r): Node(l, e, insert(r, x))
}
sum-list(xs) := match xs { case []: 0; case x :: rest: x + sum-list(rest) }

// Tables (immutable data frames)
people := #table[name, age: integer; "Alice", 34; "Bob", {}]

// Dates
due := #date[2024-03-31]
overdue?(d) := d < #date[2024-01-15T09:00 Europe/Zurich]
```

Spreadsheet cell formulas, with spreadsheet references enabled:

```
sum(A1:A10) / count(Data.B2:B20)
sum(self.Sales.amount) - sum(Budget.Costs.amount)
average(C*) + max(*3)
[v * 2 for (id, v) in $A$1:$A$5 if !void?(v) && v > 0]
```

---

## L — Lexical syntax

### [L1] Dylan-style identifiers and operators (decided)

The two Dylan rules that prevent token blending are adopted:

1. **Restricted identifier starts.** A word (identifier) starts with a letter or `_`, optionally preceded by the graphic characters `$ % * <`. After the first letter, it may contain digits and the operator characters `- + * / < > = ! ? $ % & ^ ~ @`. Most Scheme names can therefore be written directly: `string->symbol`, `null?`, `set-car!`, `call/cc`, `list->vector`, `*global*`, `<point>`. The characters `.`, `:`, `#`, `'`, `` ` ``, `|`, `,`, `;` and brackets never occur in words.
2. **Whitespace around binary operators** (rule W1, see L10).

| Input | Result |
|---|---|
| `a-b`, `x<y`, `a*b`, `x=>x+1` | one identifier each |
| `a - b`, `x => x + 1` | operator expressions |
| `a -b`, `a- b`, `f(x)+1`, `2^3` | errors (W1, or L4 for `2^3`) |
| `-x`, `!done`, `- x` | prefix operators (`-` and `!` cannot start a word) |
| `*global*`, `<Point>`, `$total`, `%tmp` | identifiers (graphic prefix followed by a letter) |
| `+`, `->x`, `1+`, `...`, `in` | not words; written as `` `+` ``, `` `->x` `` and so on (L5) |

Corner cases:

- **Mistakes surface late.** `total-1` is a valid identifier. A missing space is reported as "unbound variable `total-1`" by the compiler, not by the parser. Mitigation: when an unbound identifier contains an operator character and splitting it at that character yields bound names, the error message suggests inserting spaces. This is a diagnostic in the CS front end; it needs the environment, so it happens after parsing.
- **Member access absorbs hyphens.** `p.x-1` is the member `x-1` of `p`. `p.x - 1` is the intended subtraction.
- **Graphic prefixes.** `a *b` scans as `a` followed by the identifier `*b` (an error: missing operator). `a <b` is similar. With spreadsheet references enabled, `a *3` scans as `a` followed by the row reference `*3`, which is also an error.
- **The thunk arrow.** `=>e` scans as `=>` followed by `e`, because `=` cannot start a word. That is fine for the prefix form `=> e`. The lambda form `x => e` needs spaces on both sides (W1).
- **Comments inside words.** A word ends before `//` or `/*`, so `x//comment` is `x` followed by a comment. `a/b` and `call/cc` are words.
- **Unicode.** Letters of any script are allowed (`größe`, `π`). Unicode math symbols such as `∑` are not word characters; write them as `` `∑` ``. The aliases `≤ ≥ ≠ ¬ ∧ ∨ × ÷ −` are operator tokens. Unlike in LispKit's s-expression scanner, they are never part of identifiers.
- **Spreadsheet formulas.** There is no separate formula mode (decided), so `A1+B1` is an identifier in formulas as well. With references enabled, the scanner reports a word that starts with a cell reference followed by an operator character as an error with a fix-it ("insert spaces around `+`"). A formula editor can also offer to insert the spaces automatically.

### [L2] Numbers (decided)

- Unprefixed numbers are unsigned. A sign is a prefix operator, so D4 holds for literals as well: `-2 ^ 2` is -4. The parser folds a prefix `-` or `+` into a following numeric literal. This also yields the most negative fixnum: `-9223372036854775808` is first a bigint, then negated and normalized to a fixnum.
- Integer and rational literals are exact (`1/3`). Decimals and exponents are inexact (`1.5`, `1e10`). The only exponent marker is `e`; draft 7's `s f d l` are not accepted, because `2f` and `1d5` look like typos.
- Pure imaginary literals (`2i`, `0.5i`) are added. Complex numbers are written `1 + 2i`. A rectangular literal like `1+2i` without spaces is not supported. With it, `-1+2i` would mean `-(1+2i)`, which is surprising.
- Numbers with a non-empty prefix use the full R7RS syntax: `#x1F`, `#b-101`, `#e1.5`, `#d+inf.0`, `#d1@2`. The prelude provides `inf` and `nan` as more readable alternatives.

### [L3] Rational literals (decided: kept)

Because `/` must be surrounded by whitespace, `1/3` can only be a literal, and `x/2` is an identifier. `2 ^ 1/2` is `2 ^ (1/2)`. `1/2/3` is a lexical error (L4).

### [L4] Number termination

A number, and likewise a spreadsheet reference, must be followed by a `cs-delimiter`: intertoken space, a bracket, `,`, `;`, `:`, `"`, or the end of the input. Errors: `2x`, `2in`, `1.5.2`, `1-x`, `2^3`, `1/x`. A `.` that immediately follows an identifier, a cell reference or a closing bracket is always the member access token. So `srfi.1` (in imports) is `srfi` `.` `1`, and `x.5` is `x` `.` `5` (an error: member name expected). A `.` inside a number belongs to the number (`1.5`), and `1..2` is an error. A decimal can still start with a dot when the dot follows a space or an opening bracket: `[.5, 1.]`.

### [L5] Verbatim identifiers (decided)

`` `…` `` contains any characters except an unescaped backquote or a line break. The escapes are `` \` ``, `\\` and `\x…;`. A verbatim identifier is never a keyword or a spreadsheet reference. Under the Dylan rules it is only needed for operator names (`` `+` ``, `` `<=` ``), names starting with a digit, `-`, `+`, `!` or `.` (`` `1+` ``, `` `->string` ``, `` `...` ``), names containing `: . # |`, keywords (`` `not` ``, `` `in` ``), reference-shaped names when references are enabled (`` `MD5` ``, `` `B*` ``), and identifiers with spaces (`` `Q1 Data` ``).

### [L6] Separators and comments (decided)

- `;` separates statements, top-level items, block statements and `case` bodies; in most places a line break does too, so semicolons at the end of a line are optional (L11). A trailing `;` is allowed everywhere. A trailing `,` is allowed in all comma-separated lists, except between `let` definitions and `in`, and in import modifiers only directly before `)` (D14).
- `//` starts a line comment. `/* … */` are block comments and may be nested, as in Swift. Comment markers inside strings and verbatim identifiers are not comments.
- R7RS comments (`;`, `#| … |#`, `#;`) and directives exist only inside embedded s-expressions. Inside `@( … )`, `;` is a comment, not a separator. This is a pitfall worth a clear error message: an unbalanced `)` in `@(a ; b)` causes the rest of the line to be treated as a comment.

### [L7] Scanner modes (implementation note)

`'( … )` and `@( … )` contain R7RS data. The parser switches the scanner into s-expression mode after these tokens and back after the matching `)`, so the scanner must produce tokens lazily (at most one token ahead). Cover grammars (P1, P2) avoid scanning ahead across such regions. The CS scanner should implement both modes, and the CS parser should contain a small datum reader for Part 3. LispKit's `Parser` cannot be reused directly, because it owns its `Scanner`.

### [L8] Library names (resolved by D14)

### [L9] Keywords and aliases (decided)

The reserved keywords are `import let in if then else while for do unless switch case default try catch finally throw record extends datatype match and or not mod rem true false`. `extends` is reserved (since round 13) so that it can continue a record definition on the next line (L11). They are case-sensitive. Contextual keywords act as keywords only in specific positions and remain usable as identifiers elsewhere:

- import sets: `only except prefix rename as`, inside the parentheses of an import set (D14)
- record headers: `mutable`, inside the field list
- datatypes: `where`; `pattern` at the start of a statement when an identifier follows (two tokens of lookahead, since an identifier followed by an identifier is never an expression)
- patterns: `as`; the identifier `_` is the wildcard in patterns and an ordinary identifier elsewhere
- for headers: `from to above below by until`

With spreadsheet references enabled, `self` is also reserved; it denotes the current sheet (F12). Without references it is an ordinary identifier, like `A1`.

A contextual keyword is recognized wherever an identifier could not otherwise appear, for example directly after a complete expression. `true` and `false` are literals equivalent to `#t` and `#f`. The Unicode aliases are `≠ ≤ ≥ ¬ ∧ ∨ × ÷ −`. `¬` is an alias of `!` (tight binding), not of `not`.

`match` and `datatype` are reserved rather than contextual: `match x {` could only be told apart from a call `match(x)` after parsing the whole subject. `#table[` and `#date[` are single tokens found by longest match, so they never scan as the boolean `#t` followed by `able`, or as the number prefix `#d` followed by `ate`.

### [L10] Whitespace rules (decided)

The scanner records for each token whether intertoken space precedes and follows it. The parser checks:

- **W1.** Binary operators, including `:=`, `=` (also for parameter defaults), `=>` (lambda and `catch`), `::`, `&`, and the keyword operators, must have space on both sides. Line breaks and comments count as space.
- **W2.** `.` (member access), `...` and the `:` of a range must not be preceded by space. `.` and `'` must not be followed by space. Exception (decided): a member access `.` may be preceded by space that contains a line break, so that member chains can continue on the next line:

  ```
  names := people.filter(adult?)
                 .map(name-of)
  ```

  A `.` that follows space and precedes a digit still starts a decimal (`.5`).
- **W3.** No other constraints apply. Prefix operators may be followed by space (`- x`).

The parser, not the scanner, checks W1, because only the parser knows whether `-`, `+` or `=>` is binary. Error messages should name the operator and the missing side: "binary operator `-` must be followed by whitespace". For `a -b` they should also suggest the alternatives `a - b` and `a, -b`.

Corner cases:

- A line that starts with a prefix-looking operator, as in `x := a` followed by a line `-b`, is an error (rule N4, L11): it was most likely meant to continue the previous line. With `- b`, the line continues the statement as a binary minus.
- `[-1, - 2]` is valid (two prefix operators). `[a -1]` is an error.

### [L11] Line breaks as statement separators (decided)

Semicolons at the end of a line are optional. A line break separates two statements if:

- **N1. Brace context.** The innermost open bracket is `{` (a block, or the body of `switch`, `match` or `datatype`), or there is none (the top level). Inside `(`, `[`, `#[`, `#u8[`, `#table[`, `'(` and `@(`, line breaks are plain whitespace, as in Python, so multi-line calls, collections, comprehensions and tables are unaffected. A block nested in parentheses (`f({ … })`) gets the rule back inside its braces.
- **N2. Complete statement.** The statement before the line break could end there. Inside an unfinished construct a line break never separates: after `then`, `do`, `in`, `=>`, `:=`, `=`, `,` or a binary operator, within a for header before `do`, within a `let` before `in`, and within a `case` before its `:`.
- **N3. No continuation.** The next line does not start with a token that continues the statement: a binary operator followed by space (W1), `=>`, a member access `.` (W2), the keywords `else`, `catch`, `finally` and `extends`, or `where` in a datatype body (where only `case` can start a new variant).
- **N4. No ambiguous prefix operators** (decided). A statement that starts after a line-break separator must not start with `-`, `−` or `+`, the prefix operators that also exist as binary operators. The error message offers both fixes: `- b` to continue the previous statement, or `(-b)` (or an explicit `;` at the end of the previous line) to start a new one. `!`, `¬` and `not` have no binary form, so `!done` may start a line.

```
report(xs) := {
  total := 0
  for x in xs if x > 0 do
    total = total
          + x
  display(total)
  if total > 100 then "high"
  else "low"
}
```

Here `+ x` continues its statement (binary operator), `else` continues the `if`, and every other line break separates.

Why this design:

- **W1 does the hard part.** In most languages the trouble with optional semicolons is a line starting with `-` or `+`. In CS, W1 already distinguishes them: `- b` (space after) is binary and continues, `-b` is prefix and starts a new statement. Swift relies on the same property.
- **No continuation by `(` or `[`.** A line starting with `(` or `[` always starts a new statement, so `f` followed by a line `(a, b) := …` cannot turn into a call, the classic JavaScript pitfall. Calls and indexing must start on the line of their operand.
- **Leading operators work.** The rule is applied by the parser, which knows whether a statement is complete. A purely lexical rule, as in Go, would look only at the last token of a line; it would require operators at the end of continued lines and break `else`, `catch` and `finally` on their own lines.

Implementation:

- The scanner records, for each token, whether the intertoken space before it contains a line break. A line comment ends with one; a block comment spanning lines contains one.
- The parser keeps a stack of open brackets for N1. At each point where a statement may end, which a Pratt parser already has, it checks N2 and N3 for a token preceded by a line break.
- Blank lines and `;` followed by a line break each form one separator. `;` is still needed between statements on the same line. On one line, `case` also ends a case body without `;`: `match xs { case []: 0 case x :: r: x }` is valid, if not pretty.
- A REPL gets a natural rule for free: it evaluates when a line completes a statement and asks for more input otherwise.
- Error recovery (P5) gains synchronization points: a line break in a brace context after an erroneous statement is a likely place to resume.

Corner cases:

- No contextual keyword except `where` can occur at the start of a line in a brace context: import modifiers are inside parentheses (D14), `mutable` is inside a record's field list, and the keywords of for headers (`from`, `to`, …) and of patterns (`as`) occur only where a statement is unfinished (N2). So no rule depends on whether a contextual keyword continues a statement.
- `x := f` followed by a line `(y)` is two statements; write `f(y)` on one line.
- A lambda body starting on the next line works, because the statement is unfinished after `=>`: `square := x =>` followed by a line `x * x`.
- Inside parentheses, a block can still be used for statements: `map(x => {` followed by lines `y := x * 2` and `y + 1`, then `}, xs)`.

---

## G — Defects of the original grammar

All defects found in revision 1 (undefined `Bindings`, `BinaryExpressionSum` and `S-Expr-List`, no zero-argument calls, no `[]`, quoted `'ident'`, restricted import names, blocks ending in definitions, the `vector+map-ref` comment, the false claim about LispKit scanner terminals, `ident` inside `Literal`, and mixed notation) remain fixed. Several fixes were superseded by later decisions; for example `Bindings` was replaced by definitions (D2), and blocks may now end with a definition (D17).

---

## P — Parsing

### [P1] Definitions, assignments and lambdas via cover grammars (decided)

A statement is parsed as an expression first, then reinterpreted when one of `:=`, `=` or `=>` follows:

| Parsed prefix | Followed by `:=` | by `=` | by `=>` |
|---|---|---|---|
| `x` | `(define x …)` | `(set! x …)` | `(lambda (x) …)` |
| `f(a, b, r...)` | `(define (f a b . r) …)` | error: "cannot assign to a call" | error |
| `f(a, b = 1)` | `(define f (opt*-lambda (a (b 1)) …))` | error | error |
| `(a, b = 1)` | error (no defaults for values) | error | `(opt*-lambda (a (b 1)) …)` |
| `(a, b)`, `(a, r...)`, `()` | `(define-values …)` | multiple assignment | `(lambda …)` |
| `xs[i]` | error | `(cs-set! …)` | error |
| `p.x` | error | `(member-set! …)` | error |

Reinterpretation checks that the arguments of a call are plain identifiers or assignments `x = e` (which become parameters with defaults, D1), that no required parameter follows an optional one, that only the last one is a spread (which becomes the rest parameter), and that no identifier occurs twice. An assignment `x = e` in an argument list that is not reinterpreted is an error (there are no keyword arguments); `f((x = 1))` assigns explicitly. Errors are reported at the position of the offending argument. The spread notation `xs...` in calls and the rest notation `xs...` in parameters coincide, so the cover grammar needs no special case.

### [P2] Parenthesized lists (decided)

`'(' Arguments? ')'` is parsed into an internal list node:

- followed by `=>` or `:=`: formals or a definition pattern;
- followed by `=`: multiple assignment;
- otherwise, a single expression without spread: grouping;
- otherwise: `(values …)` (F3).

`()` that is not followed by `=>`, `:=` or `=` is an error.

### [P3] Remaining lookahead

- **Map versus list.** In `[` … the first element is parsed as an expression. If `:` follows, the expression is the first key and the parser continues with a map.
- **Literal versus comprehension.** After the first element (or mapping) of a collection literal, the keyword `for` starts a comprehension (F7). `for` is reserved, so one token decides. The same holds for a generator argument after the first argument of a call.
- **Contextual keywords.** These are recognized by position (see L9). `pattern` needs two tokens; no more than one token of lookahead is needed anywhere else.
- **Patterns.** After `case` inside `match`, the parser reads patterns with their own grammar (F10), not expressions; inside `switch`, case labels are expressions. The parser always knows which of the two it is in.

### [P4] Precedence parsing

The binary levels (operator table in Part 2) suit a precedence-climbing or Pratt parser. Two levels need special handling: comparisons build a chain node (D6), and the right operand of `^` is parsed at the `Unary` level (D4).

### [P5] Error recovery

With `;` and line breaks as statement separators (L11), panic-mode recovery can skip to the next separator at the current bracket depth, or to a closing bracket, and then insert an error placeholder node. Keywords that start statements (`import`, `let`, `if`, `while`, `for`, `try`, `throw`, `switch`, `match`, `record`, `datatype`) are additional synchronization points.

---

## D — Design and semantics

### [D1] Parameters (decided)

`x => e` is `(lambda (x) e)`. `(a, b) => e`, `() => e`, `(a, rest...) => e` and `(all...) => e` map to `(a b)`, `()`, `(a b . rest)` and `all`. `=> e` is the thunk `(lambda () e)`. Function definitions use the same parameter lists: `f(a, rest...) := e`.

**Optional parameters** (decided) have a default value:

```
f(a, b = 1) := e                  (define f (opt*-lambda (a (b 1)) e))
f(a, b = 1, rest...) := e         (define f (opt*-lambda (a (b 1) . rest) e))
(x, scale = 2 * x) => x * scale   (opt*-lambda (x (scale (* 2 x))) (* x scale))
```

- LispKit's `opt*-lambda` (in `(lispkit core)`) implements them. Its defaults are evaluated at call time, from left to right, and can refer to the parameters before them. A default is used only when the argument is missing, not when it is `false` or void.
- Optional parameters follow the required ones and precede a rest parameter. `f(a = 1, b)` is a syntax error.
- The single-parameter lambda `x => e` has no default; write `(x = 1) => e`.
- Defaults exist only for functions and lambdas, not for multiple values (`(a, b = 1) := e` is an error) or loop variables. The grammar separates `Parameters` (with defaults) from `Variables` (without).
- There are no keyword parameters (decided), and so no keyword arguments: `f(x = 1)` in an expression is a syntax error rather than an assignment passed as an argument (P1).

### [D2] Expression structure (decided)

`let`, `if`, `while`, `for`, `try`, `throw`, lambdas and assignments form the lowest level. Their bodies are full expressions. A dangling `else` binds to the nearest `if`, and `catch` and `finally` bind to the nearest `try`. `let` takes definitions, so it has `letrec*` semantics:

```
let f(n) := if n == 0 then 1 else n * f(n - 1), k := 5 in f(k)
⇒ (let () (define (f n) …) (define k 5) (f k))
```

Conditions (`if`, `while`, `switch`, for-header clauses, `catch … if`) are `Disjunction`s. Keyword forms inside conditions must therefore be parenthesized, and the clause keywords `then`, `do`, `to` and so on can never be swallowed by the condition.

### [D3] `::` and `.` (decided)

`a :: b` is `(cons a b)`. It is right-associative and binds more loosely than `&` and `+`, so `x + 1 :: xs` is `(cons (+ x 1) xs)`. `.` is member access (F4) and is also used in library names (D14) and sheet-qualified references (F5).

### [D4] Unary operators (decided)

`-2 ^ 2` is -4, `2 ^ -1` is 1/2, and `-x ^ 2` is `-(x ^ 2)`. `not` sits between `and` and `==` (Python): `not a == b` means `not (a == b)`. `!` and `¬` bind tightly: `!a == b` means `(!a) == b`.

### [D5] Operator semantics (decided)

| Operator | Maps to | Notes |
|---|---|---|
| `==`, `!=`, `≠` | `(cs-equal? a b)`, negated | Numbers with `=`, everything else structurally (see below). `1 == 1.0` is true. `switch` uses it too. |
| `<` `<=` `>` `>=` `≤` `≥` | `cs-less?`, `cs-less-equal?`, `cs-greater?`, `cs-greater-equal?` | Variadic. Real numbers of any representation compare with each other; strings with strings, characters with characters. Any other combination is an error (decided). |
| `%`, `mod` | `floor-remainder`, `modulo` | Both spellings kept; they compute the same result. `-7 % 3` is 2. |
| `rem` | `remainder` | `-7 rem 3` is -1. |
| `/` | `/` | Exactness preserved: `1 / 3` is exact 1/3, `1.0 / 3` is inexact. |
| `^`, `**` | `expt` | |
| `&&` `and` `∧`, `\|\|` `or` `∨` | `and`, `or` | Return the deciding operand, not a boolean. |
| unary `+` | `(+ a)` | Checks that the operand is a number; folded for literals. |
| `&` | `(cs-append a b)` | See below. |
| `??` | `(?? a b)` | `a` unless it is void, then `b`, which is only evaluated if needed. Right-associative, between the comparisons and `::`. Missing map keys yield void, so `m[k] ?? 0` supplies a default (decided after milestone 10). |

**Comparisons** (decided). `1 < 2.5`, `1/3 < 0.4` and `2 ** 100 > 1e30` compare by numerical value, whether the numbers are fixnums, bignums, rationals or flonums. `1 < "a"`, `"a" < #\b` and `true < false` are errors naming both operands. Comparisons involving NaN are false. Complex numbers with a non-zero imaginary part are not ordered and are an error (decided). Strings compare with `string<?` and characters with `char<?`, that is by Unicode code points (decided): `"B" < "a"` and `"Z" < "é"` are true. Case-insensitive or locale-aware ordering is available through explicit calls such as `string-ci<?`. Date-times compare with date-times by point in time (`date-time<?`, F13); comparing a date-time with a number is an error.

**Equality.** `cs-equal?` uses `=` for two numbers, and otherwise compares structurally like `equal?`, with two differences that keep `==` consistent with the CS printer (F9):

- Numbers inside lists, vectors and maps are also compared with `=`: `[1, 2] == [1.0, 2]` is true.
- Date-times are equal when they denote the same point in time (`date-time=?`, F13), also inside collections.
- Fixed and growable vectors with equal elements are equal. LispKit's `equal?` distinguishes them, but CS prints both as `#[…]`, and vectors from Scheme code (`@(#(1 2))`) are usually fixed.

`cs-append` decides by the types of its operands:

1. Two lists are appended (`append`), two vectors (of either kind) are appended into a new growable vector, and two bytevectors are appended (`bytevector-append`).
2. Otherwise both operands are converted to strings with the CS printer's display form (`cs-string`, F9) and concatenated, as Excel does. So `"Total: " & 42` is `"Total: 42"`, `"ok: " & true` is `"ok: true"`, and `[1, "a"] & "x"` is `"[1, \"a\"]x"`.

### [D6] Comparison chains (decided)

`a < b <= c` maps to `(let ((t b)) (and (cs-less? a t) (cs-less-equal? t c)))`. If all operators are the same, the chain maps to the variadic form: `a < b < c` is `(cs-less? a b c)`. `==` and `!=` are non-associative, so `a == b == c` is a syntax error.

### [D7] `switch` (decided)

```
switch subject { case l1, l2: body; …; default: body }
⇒ (let ((t subject)) (cond ((or (cs-equal? t l1) (cs-equal? t l2)) body …) … (else default …)))
```

Case labels are arbitrary expressions, evaluated in order until one matches. A case body is a `Body`, so it may contain definitions (D17). `default` is optional and must come last. `switch` is a primary expression, so `switch … { … } + 1` is valid.

`switch` compares values; `match` (F10) destructures them. They differ in two ways: `switch` uses `cs-equal?` and is void when no case matches, while `match` uses `equal?` for literals and raises an error when no case matches, as `(lispkit datatype)` does (decided).

A range is a single token (F5), so the `:` that ends a case label is never confused with it: `case A1:B3: …` has the range as its label, and `case A1: B3` has label `A1` and body `B3`. The only pitfall is `case A1:B3` written without a space when label `A1` and body `B3` were intended. That reads as a range followed by a missing `:`, and the parser can suggest the fix.

### [D8] Blocks (decided)

A block without definitions maps to `(begin …)`. A block with definitions maps to `(let () …)`, so blocks are scopes, including at the top level. A block that forms the entire body of a function, lambda or `case` is spliced into that body. `{}` is `(void)`.

### [D9] Indexing and the prelude (decided)

`xs[i]` maps to `(cs-ref xs i)`. `xs[i] = v` maps to `(cs-set! xs i v)`. Both live in the prelude `(lispkit cs)`:

| Type | `cs-ref` | `cs-set!` |
|---|---|---|
| list | `list-ref`; index must be an exact integer in range | error: LispKit lists are immutable |
| vector, gvector | `vector-ref` with a range check | `vector-set!` (an error for immutable vectors) |
| string | `string-ref` | `string-set!` (mutable strings only) |
| bytevector | `bytevector-u8-ref` | `bytevector-u8-set!` |
| hashtable | `hashtable-ref`; error if the key is missing | `hashtable-set!` |
| record | field by name (symbol) or index | field mutator; error for immutable fields |
| table | row by index (from 0) as a list; column by name as a vector | error: tables are immutable |

Index errors name the object, the index and the valid range. Negative indices are errors. Python-style counting from the end is not supported. A missing key of a map yields void, so `m[k] ?? 0` supplies a default; for other collections, `cs-ref(xs, i, 0)` returns a default instead of raising an error.

### [D10] Maps (decided)

`[k: v, …]` maps to `(alist->equal-hashtable (list (cons k v) …))`. The result is mutable and `equal?`-based. Keys are expressions, evaluated like values (decided, after milestone 4):

- `[k: v]` uses the value of the variable `k`, so `[k: v for (k, v) in t]` copies the entries of `t`;
- symbol keys are quoted: `['width: 3, 'height: 4]` has the keys `'width` and `'height`; a quoted map `'[width: 3, height: 4]` (D11) is the same map;
- literals and compound expressions need no parentheses: `["b": 2, 1 + 1: "two", f(x): y]`.

Revisions up to 14 read an identifier key as a symbol and required parentheses around computed keys (`[(k): v]`). That made the common case of computed keys in comprehensions awkward and error-prone, since `[k: v for (k, v) in t]` silently built a map with the single key `'k`. Parentheses are now ordinary grouping, so `[(k): v]` still works.

`[:]` is the empty map. Symbol keys can also be read with member access: `config.width`.

- **Key equality** (decided). Keys are compared with `equal?`, not with `cs-equal?`. So `1` and `1.0` are different keys, although `1 == 1.0` is true, and a fixed and a growable vector with the same elements are different keys.
- **Order** (decided). Maps do not preserve insertion order. Iteration order is unspecified and may change when entries are added. The printer sorts entries by key (F9), so printed maps are deterministic.

Corner cases:

- `[A1: 3]` with references enabled uses the value of cell A1 as the key; `` ['`A1`: 3] `` has the symbol `A1` as key.
- `[x:1]` is a map; `[A1:B3]` (references enabled) is a list containing a range, since a range is one token (W2), while `[A1 : B3]` is a map.
- A spread is not a key: `[xs...: 1]` is an error.

### [D11] Quote (decided)

`'sym`, `'3`, `'"str"`, `'true` and `'(datum …)`. Quasiquote is only available inside `@( … )`.

**Quoted collections** (decided, after milestone 4). A quote before a list, map or vector literal makes it data: `'[a, b, c]` is the list of the symbols `a`, `b` and `c`, and `'[a: 1, b: [x, y]]` is a map with the keys `'a` and `'b`. Within quoted data:

- identifiers are symbols, also identifiers shaped like references when references are enabled (`'[A1]`); keywords are written with backquotes (`` '[`if`] ``);
- literals are literals; a sign directly before a number is part of the number (`'[-1]`);
- nested `[ … ]`, `[k: v]`, `[:]` and `#[ … ]` are data; `d1 :: d2` is a pair, and parentheses group (`'[(1 :: 2) :: 3]`);
- quotes are errors, `'a` as well as `'( … )`: `'[1, 2, 'a, 'b]` would otherwise be the list `(1 2 (quote a) (quote b))`, as in Scheme, which is almost certainly a mistake. The parser reports "`a` is already a symbol in quoted data; remove the `'`". A list containing `(quote a)` can still be written as `'[[quote, a]]`;
- expressions are not allowed: `'[f(x)]` is an error.

Lists and pairs of data are constants, `(quote …)`, as in Scheme. Maps and vectors are created fresh on every evaluation, since maps and CS vectors are mutable: `'[a: 1]` translates to `(alist->equal-hashtable (list (cons 'a 1)))`.

The CS printer writes data as a quoted collection without its quote (F9), so `'[a, b, c]` and `['a, 'b, 'c]` both print as `[a, b, c]`, as in LispKit, and putting `'` in front of the written form of data gives a literal for an equal value.

### [D12] Hygiene (decided)

Every name introduced by a mapping (`define`, `lambda`, `if`, `cons`, `list`, `gvector`, `cs-equal?`, `cs-ref`, `while`, `guard`, …) is emitted as a lexically qualified symbol `Symbol(sym, coreEnv)`. LispKit's own compiler uses this mechanism. The CS core environment imports `(lispkit base)`, `(lispkit iterate)`, `(lispkit hashtable)`, `(lispkit record)`, `(lispkit gvector)`, `(lispkit dynamic)`, `(lispkit datatype)`, `(lispkit internal)` (for record patterns, F4), `(lispkit date-time)` and `(lispkit cs runtime)`. Tables need no import there, since table literals only call `cs-table`. User definitions such as `list := 5` therefore never change what `[1, 2]` means.

Macros of `(lispkit datatype)` recognize the literals `where`, `else`, `or`, `as`, `list`, `quote`, `unquote` and `_` by binding. The translator emits these literals as qualified symbols of the core environment, so they match the library's literals, and user definitions of names such as `as` or `list` cannot interfere.

### [D13] `while` (decided)

`while c unless brk do e` maps to `(while c unless brk e)` from `(lispkit iterate)`. `brk()` exits the loop. `for` loops support the same `unless` clause (F2).

### [D14] Imports (decided)

```
import lispkit.draw                                 (import (lispkit draw))
import (srfi.1 only fold, reduce)                   (import (only (srfi 1) fold reduce))
import (srfi.1 except map)                          (import (except (srfi 1) map))
import (lispkit.draw prefix draw-)                  (import (prefix (lispkit draw) draw-))
import (scheme.base rename car as first, cdr as rest)
                                                    (import (rename (scheme base) (car first) (cdr rest)))
import (srfi.1 only fold prefix s1-), lispkit.list  (import (prefix (only (srfi 1) fold) s1-) (lispkit list))
import ((srfi.1 only fold) prefix s1-)              nested parentheses, the same import
```

These cover all import set forms that LispKit's `ImportSet` supports (`only`, `except`, `prefix`, `rename`). Libraries themselves are written in Scheme; CS has no syntax for defining them (decided).

**Parenthesized modifiers** (decided in round 13). A library with modifiers is enclosed in parentheses, mirroring the R7RS form `(only (srfi 1) fold reduce)` but keeping the library first. Inside parentheses, line breaks are whitespace (L11, N1), so a long import can span lines without any rule about contextual keywords:

```
import lispkit.base,
       (srfi.1 only fold, reduce, delete-duplicates
               prefix s1-)
```

- Modifiers apply from left to right. Their names are separated by commas; an identifier that follows a name without a comma starts the next modifier. So `(srfi.1 only fold, prefix)` imports `fold` and `prefix`, while `(srfi.1 only fold prefix s1-)` imports `fold` with the prefix `s1-`.
- A trailing comma is allowed only directly before `)`: in `(srfi.1 only fold, prefix s1-)` the comma makes `prefix` a name, which then fails with "`s1-` is not a modifier".
- An import continues on the next line only after a `,` (N2): `import lispkit.base` followed by a line `(srfi.1 only fold)` is an import and a separate (erroneous) expression statement.

Corner cases:

- LispKit also accepts flonum library name components. CS supports them too: `mylib.1.5` scans as `mylib` `.` `1.5`, which maps to `(mylib 1.5)`.
- Library name parts that equal a reserved keyword need backquotes: ``import my.`match` ``. Modifier keywords need none, since a modifier never follows a `.`: `(my.only prefix m-)` imports the library `(my only)` with a prefix.
- `import` is only allowed at the top level, but anywhere there, as in the LispKit REPL.

### [D15] Source positions (decided)

The CS parser wraps every compound form and every identifier reference in `.syntax(SourcePosition, Expr)`. Generated helper symbols carry the position of the operator token they come from.

### [D16] Smaller points

- **Conditions** are `Disjunction`s, so `if x = 1 then` is a syntax error rather than a silent assignment.
- **Brace after a condition.** `{` cannot start a suffix, so `switch x {` and `while c do {` are unambiguous.
- **Lambdas in argument lists.** A lambda body stops at `,` and `)`, so `map(x => x * 2, xs)` works. A spread lambda (`f(x => x...)`) is grammatical but meaningless.

### [D17] Definitions after expressions (decided)

Bodies (blocks, `case` bodies, and function bodies written as blocks) may mix definitions and expressions freely. The parser groups consecutive definitions; a group that follows an expression opens a nested scope:

```
{ x := 1; print(x); y := x + 1; z := y * 2; z }
⇒ (let () (define x 1) (print x) (let () (define y (+ x 1)) (define z (* y 2)) z))
```

- **Visibility** (decided). The definitions of one group can refer to each other, so mutually recursive functions work: a group maps to consecutive internal `define`s, which LispKit compiles with `letrec*` semantics. A later group sees all earlier names. An earlier group cannot see a later group, and definitions are not hoisted: in `{ f() := g(); print(1); g() := 2; f() }`, `f` refers to a global `g`, if there is one. To make `f` and `g` mutually recursive, define them next to each other.
- **Duplicates** (decided). Defining the same name twice in one body is a syntax error, even in different groups. A nested block may redefine (shadow) a name of an enclosing body. The same rule applies to the definitions of a `let` expression.
- **Trailing definitions.** A body that ends with a definition has the value void: `{ x := 1; }` maps to `(let () (define x 1) (void))`.
- **Top level.** Top-level statements are global definitions and expressions as before. Only blocks introduce scopes. Global definitions can refer to each other in any order, because global variables are looked up when they are used, and redefining a global is allowed, as in the LispKit REPL.
- **Why nested scopes.** LispKit collects only the leading definitions of a body (`compileSeq`), so a definition after an expression must start a new `(let () …)`.

---

## F — Features

### [F1] Vectors and bytevectors (decided)

`#[1, 2, 3]` maps to `(gvector 1 2 3)`. All vectors created by CS syntax are growable: vector literals, vector comprehensions (F7) and `&` on vectors. Vectors coming from Scheme code (for example `@(#(1 2))` or `make-vector`) can still be fixed-size, so prelude procedures accept both kinds. `#u8[0, 255]` maps to `(bytevector 0 255)`. `#[]` and `#u8[]` are the empty forms. Elements may be spread: `#[xs...]` maps to `(list->gvector xs)`. `#\[` remains a character literal.

### [F2] For loops (decided)

```
for x in xs do …                                every element (lists, vectors, strings, bytevectors)
for (k, v) in table do …                        pair destructuring; hashtable entries are (key . value)
for (id, v) in A1:C3 do …                       cell objects (id . value), row-major (F5)
for i from 1 to 10 do …                         inclusive bound
for i from 0 below n by 2 do …                  exclusive upper bound
for i from 10 above 0 by -1 do …                exclusive lower bound
for i from 0, x in xs while x > 0 do …          parallel clauses and an end test
for x in xs if odd?(x) do …                     filter (shared with comprehensions)
for p = start then next(p) until done?(p) do …  explicit stepping
for x in xs unless stop do …                    stop() exits the loop
```

This follows Dylan's `for`:

- Clauses advance in parallel, and the loop ends when the first clause is exhausted.
- `while` or `until` is tested before each iteration, and the `if` filter after it.
- `from` without a bound counts forever.
- The loop's value is void.

The part from `for` up to the filter is the `ForHeader`, which comprehensions share (F7). Mapping: a named `let` over the prelude's iteration protocol. `(make-iterator coll)` returns a procedure that yields the next element or a unique end marker. Loops with `unless` are wrapped in `call/cc`.

**Pair patterns** (decided). A collection clause with two variables, `for (a, b) in coll`, destructures each element, which must be a pair: `a` is bound to its car and `b` to its cdr. It maps to `(let ((a (car e)) (b (cdr e))) …)`; an element that is not a pair is a runtime error naming the element.

- Iterating a hashtable yields its entries as pairs `(key . value)`, in unspecified order (D10). `for e in table` binds whole entries; `for (k, v) in table` destructures them.
- Ranges yield cell objects `(id . value)` (F5), so `for (id, v) in A1:C3` works the same way.
- The pattern has exactly two variables, with no rest variable and no defaults. Iteration no longer uses multiple values: every iterator yields one value per element.

Corner cases:

- Mutating a collection while iterating over it is unspecified.
- `for i from 1 to 10 by 0` loops forever. Report an error at runtime when the step is zero.
- `to` with a negative `by` counts down, as in Dylan.
- A pair pattern destructures pairs, not lists: `for (x, y) in [[1, 2], [3, 4]]` binds `y` to `[2]`, not `2`. There are no list patterns in for headers (decided); destructure with `match` (F10) in the loop body.

### [F3] Multiple values (decided)

```
(q, r) := floor/(17, 5);              (define-values (q r) (floor/ 17 5))
(first, rest...) := values(1, 2, 3);  (define-values (first . rest) …)
let (q, r) := floor/(a, b) in q + r   (let () (define-values (q r) …) (+ q r))
(a, b) = (b, a);                      (let-values (((t1 t2) (values b a))) (set! a t1) (set! b t2))
divmod(a, b) := (a / b, a % b);       (define (divmod a b) (values (/ a b) (floor-remainder a b)))
```

`(e1, e2, …)` maps to `(values e1 e2 …)`, and `(xs...)` maps to `(apply values xs)`. `(e)` is just grouping. LispKit has no `set!-values`, so multiple assignment uses fresh temporaries.

### [F4] Records and member access (decided)

`record Point(x, mutable y)` maps to:

```
(define-record-type <Point> Point Point? (x acc-x) (y acc-y mod-y))
```

It defines the type `<Point>`, the constructor `Point` and the predicate `Point?`. The accessors have hidden (hygienic) names. `record Point3D(z) extends <Point>` derives from `<Point>`, and the constructor takes all fields, the parent's first: `Point3D(1, 2, 3)`. This is supported by LispKit's `define-record-type` with `(type parent)`.

Member access `obj.name` maps to `(member-ref obj 'name)`, and `obj.name = v` maps to `(member-set! obj 'name v)`:

- **Records:** field by name, via `record-type-field-index`. The index can be cached per record type, for example in a weak hashtable inside the prelude.
- **Hashtables:** the symbol key `'name`.
- **Datatype values:** the parameter of that name of the value's variant (F10).
- **Tables:** the column of that name (F11).
- **Sheets:** the named table of that name, via the host hook `table-ref` (F12).
- **Anything else:** an error naming the object and the member. There are no pseudo-members such as `"abc".length` (decided); use `string-length("abc")`.

`obj.f(x)` reads the member `f` and calls its value, as in JavaScript. There are no methods.

**Record patterns** (decided). Records defined in CS can be matched like datatype variants: `case Point(x, y): …` (F10). `match` of `(lispkit datatype)` does not support records by itself: it takes a value apart by calling the pattern's constructor with a special tag argument, and only datatype constructors understand that call. CS therefore generates record constructors that follow the same protocol:

```
(define-record-type <Point> make Point? (x acc-x) (y acc-y mod-y))   ; make is hidden
(define (Point . args)
  (if (datatype-deconstruction? args)
      (let ((v (cadr args))) (if (Point? v) (list (acc-x v) (acc-y v)) #f))
      (apply make args)))
```

- A record pattern lists all fields in declaration order, parents' fields first: `case Point3D(x, y, z): …`.
- Subtypes match parent patterns: a `Point3D` value matches `Point(x, y)`, which binds its inherited fields. This follows from `Point?` accepting subtype instances.
- Mutable fields are read when matching; the pattern sees their current values.
- Derived patterns work on records too: `pattern Origin() := Point(0, 0)`.
- Records defined in Scheme have ordinary constructors. Using one in a pattern calls it with the tag and the value as arguments, which fails or creates a wrong record. This is not supported (decided), and there is no way to make an existing Scheme record type matchable; such records are read with member access (`p.x`).
- Costs: every constructor call goes through a variadic wrapper and one check. The procedure reports itself as variadic, so arity errors come from the inner constructor and name the hidden `make`; the prelude should give the wrapper the record's name for error messages. `datatype-deconstruction?` comes from `(lispkit internal)`, which the core environment imports for this purpose (D12).

Corner cases:

- A missing field and a field that exists only in other record types are both runtime errors. The parser cannot check them.
- Assignment to an immutable field is a runtime error.
- `p.x-1` is the member `x-1` (L1).

### [F5] Spreadsheet references (decided)

References are tokens only when the parser is configured with spreadsheet references enabled. Otherwise `A1` and `B*` are ordinary identifiers. References are always uppercase; `a1` is an identifier.

| Syntax | Meaning | Maps to |
|---|---|---|
| `A1`, `$A1`, `A$1`, `$A$1` | cell | `(cell-ref #f 0 0 ca ra)` |
| `A1:C9` | rectangular range | `(range-ref #f 0 0 2 8 c1a r1a c2a r2a)` |
| `B*`, `$B*` | whole column B | `(range-ref #f 1 #f 1 #f ca #f ca #f)` |
| `B*:D*` | columns B to D | `(range-ref #f 1 #f 3 #f c1a #f c2a #f)` |
| `*3`, `*$3` | whole row 3 | `(range-ref #f #f 2 #f 2 #f ra #f ra)` |
| `*1:*3` | rows 1 to 3 | `(range-ref #f #f 0 #f 2 #f r1a #f r2a)` |
| `Data.B2`, `` `Q1 Data`.A1:C9 `` | in another sheet | the sheet object replaces `#f` |

- **Coordinates** are zero-based (decided), like all CS indices, list and vector positions, and data-frame rows: `A1` denotes column 0, row 0; `Z` is column 25 and `AA` column 26; row label `10` is row 9. The labels in the source stay as users know them from spreadsheets; only the numbers in the AST, in `cell-id` and `cell-range` records, and in host hooks are zero-based. Columns have 1–3 letters and row labels start at 1.
- **Absolute markers.** The `…a` arguments are `#t` for coordinates marked with `$` and `#f` otherwise. They do not affect evaluation, but they are in the AST, so the host can use them for formula copying and dependency tracking without re-scanning the source.
- **Whole columns and rows** use `*` in place of the missing coordinate, and `#f` in the AST. Excel's `B:B` and `3:3` would collide with map entries (`[B:B]`) and case labels (`case 3:3`), so they are not used. `*` cannot otherwise follow a column letter in a reference-shaped word, and `*3` cannot otherwise start an operand. With references enabled, the identifier `B*` must be written as `` `B*` ``.
- **Sheets.** `#f` stands for the current sheet. A sheet is any expression that evaluates to a sheet object, which keeps sheet names out of the grammar. `self` (F12) is the current sheet, so `self.A1` means `A1` and maps to `(cell-ref #f 0 0 …)`.
- **Reading cells.** `cell-ref` and `range-ref` are procedures of the prelude. They read cells through the sheet object, which the host implements (F12). Spreadsheet functions such as `sum` and `average` are functions of the host or of a program that accept ranges; `range-values(r)` returns the values of the non-empty cells of a range in row-major order, so they are one line each.
- **Read-only** (decided). Sheets and cells are not mutable from CS. References are never assignment targets (`A1 = 5` is a syntax error), and there is no `cell-set!` hook. A host changes cells by its own means, for example by recomputing formulas. Sheets are host objects; named tables within them are data frames (F12).
- **Column limit** (decided). Columns have at most three letters, so the largest column is `ZZZ` (index 18277). The grammar imposes no other limit; a host with fewer columns or rows reports references beyond its sheet at runtime.

**Range iteration** (decided). Iterating over a range (`for`, comprehensions) yields cell objects in row-major order: `A1, B1, C1, A2, B2, …` for `A1:C3`. A cell object is a pair whose car is the cell identifier and whose cdr is the cell's value:

```
for (id, v) in A1:C3 do display(id.column :: v)
[v * 2 for (id, v) in $A$1:$A$5 if !void?(v) && v > 0]
```

- **Cell names** (decided). `cell-name(id)` returns the name of a cell identifier without its sheet, e.g. `"A1"`, and `range-name(r)` that of a range (`"A1:C3"`, `"B*"`, `"*1:*3"`). `name->cell-id(sheet, "B3")` and `name->cell-range(sheet, "A1:C3")` parse names; `$` markers are accepted and ignored, lowercase names and malformed names are errors. With these, scripts rarely need raw zero-based coordinates.
- **Cell identifiers** (decided). The car is a `cell-id` record of the prelude with the immutable fields `sheet`, `column` and `row`, so `id.row` and `id.column` work (F4). The sheet field holds the sheet object, never `#f`: the host resolves the current sheet when it creates the identifier, so an identifier stays valid when it is stored or passed elsewhere. Identifiers carry no `$` markers. They are `equal?` when sheet, column and row are, so they work as map keys. `cell-ref(id)` returns the value of an identified cell; this one-argument form complements the five-argument form that references map to.
- **Empty cells** (decided) are included, with a void value. `void?(v)` tests for them. A single reference to an empty cell (`A1`) also yields void.
- **Empty cells in expressions** (decided). Arithmetic on void is an error, so `A1 + 1` fails when `A1` is empty. Concatenation works: void displays as the empty string (F9), so `"Total: " & A1` is `"Total: "`. Host functions such as `sum` skip empty cells.
- **Whole columns and rows** (`B*`, `*3`) extend over the sheet's used area, the smallest rectangle that contains all non-empty cells. Iterating `B*` on an empty sheet yields nothing.

**Range values** (decided). `range-ref` returns a `cell-range` record of the prelude, with the immutable fields `sheet`, `column1`, `row1`, `column2` and `row2`. Its corners are normalized: `C3:A1` is the range `A1:C3`. Whole columns and rows have `#f` for the missing coordinates. Like cell identifiers, ranges hold the sheet object and carry no `$` markers. They are iterable (cell objects in row-major order), `equal?` when their fields are, and printed as `A1:C3`, `B*` or `Data.*1:*3` (F9). Host functions such as `sum` accept them. Because `A1:C3` evaluates to the range itself, its printed form is readable, unlike that of a cell identifier.

Corner cases:

- Enabling references turns names like `X1`, `MD5` and `SHA256` into references. Write `` `MD5` ``.
- `A1+B1` is an identifier under L1. The scanner reports it with a fix-it (L1).
- A range mixing kinds (`A1:C*`) is a lexical error.

### [F6] Spread arguments (decided)

`f(a, xs...)` maps to `(apply f a xs)`. A spread in another position maps to `(apply f (append (list a) xs (list b)))`. List, vector and bytevector literals and comprehensions support spreads in the same way.

### [F7] Comprehensions (decided)

A comprehension is a collection literal whose only element is followed by one or more for headers (the part of a for loop before `do`, F2). The bracket determines the result:

```
[x * x for x in xs if odd?(x)]           list
#[f(x) for x in xs]                      growable vector
#u8[b for b in bytes while b != 0]       bytevector
[k: v for (k, v) in table if v > 0]      map
[[x, y] for x in xs for y in ys]         nested: the last header varies fastest
[[i, x] for i from 1, x in xs]           parallel clauses within one header
[xs... for xs in xss]                    spread elements are appended (flattening)
sum(x * x for x in xs)                   generator argument, same as sum([x * x for x in xs])
```

Python-style order (element first) was chosen because it is the most widely known comprehension syntax, and because the for header can be reused unchanged. Semantics:

- Each header is a loop. Several headers nest, as in Python, and an inner header can refer to the variables of outer ones: `[[x, y] for x in xs for y in f(x)]`.
- `while`/`until` end the loop of their own header only, and `if` filters within it.
- Elements are collected in iteration order. For maps, a later duplicate key overwrites an earlier one.

Mapping: the same loop as for `for`, with an accumulator. Lists are accumulated in reverse and reversed at the end, vectors use `gvector-add!`, bytevectors are built from a list, and maps use `hashtable-set!`.

**Generator arguments** (decided). A call whose only argument is followed by a for header receives the list comprehension: `sum(x * x for x in xs)` means `sum([x * x for x in xs])`, which remains valid. This costs one grammar alternative (`'(' Expression Comprehension ')'` as a call suffix), and the parser decides on the reserved keyword `for` after the first argument. Rules:

- The comprehension must be the only argument: `f(x for x in xs, y)` is an error with the fix-it `f([x for x in xs], y)`.
- The element cannot be a spread: `f(xs... for xs in xss)` is an error, because `f(xs...)` already means `apply`.
- The list is built eagerly. There are no lazy generators.
- Only calls take a bare comprehension. `(x for x in xs)` as an expression is an error with the fix-it `[x for x in xs]`.

Corner cases:

- `[for x in xs do f(x)]` (a for loop as the element) is grammatical but a list containing void. The parser reports it and suggests `[f(x) for x in xs]`.
- The element expression ends at the keyword `for`, so `[if p then a else b for x in xs]` and `[y => y + x for x in xs]` work without parentheses.
- Spread elements are not allowed in map comprehensions.
- Keys of map comprehensions are expressions like all keys (D10): `[k: v for (k, v) in t]` uses the value of the loop variable `k`.

### [F8] Error handling (decided)

```
try e catch err => h                     (guard (err (#t h)) e)
try e catch err if c => h1 catch err => h2
                                         (guard (err (c h1) (#t h2)) e)
try e finally f                          (dynamic-wind (lambda () #f) (lambda () e) (lambda () f))
try e catch err => h finally f           (dynamic-wind … (lambda () (guard (err (#t h)) e)) …)
```

- **`catch`** binds the raised object. The first clause whose `if` condition holds (or that has no condition) handles it. If no clause applies, the object is raised again, as `guard` does. Clauses with different variable names map to a fresh `guard` variable that each clause rebinds.
- **`finally`** runs when control leaves the try expression, normally, through an exception, or through an escape such as a `while … unless` break. It maps to `dynamic-wind`, so re-entering the body through a continuation runs it again on every exit.
- **`throw e`** (decided) raises the value of `e`: `(raise e)`. Any value can be thrown. The operand is required: there is no bare `throw` that re-raises the caught object (decided); a handler writes `throw err`. It is a keyword form at the lowest level, like `if`, so `x > 0 || throw "bad"` needs parentheses: `x > 0 || (throw "bad")`. `throw` never returns; using it as an operand is allowed, as in `if x < 0 then throw "negative" else sqrt(x)`.
- **Error objects.** `error("message", irritants...)` creates and raises an error object in one call, so `throw error(…)` is redundant; `error(…)` alone suffices. `error-object-message(err)` and `error-object-irritants(err)` read a caught error object.

Corner cases:

- A `try` in a handler takes all following `catch` clauses, like a dangling `else`. Parenthesize the inner `try` to attach clauses to the outer one.
- `catch err => …` follows W1, so the `=>` needs spaces on both sides.
- `raise-continuable` has no syntax; call it directly.

### [F9] CS printer and REPL (decided)

The prelude contains a printer that writes values in CS syntax (decided). Its guiding rules (revised after milestone 4):

- **Data** (symbols, literals, and lists, pairs, maps and vectors of data) are written as in LispKit, with symbols as names, also within collections: `[a, b: 1]`. This is the content of a quoted collection (D11), so `'` before the written form of data is a literal for an equal value (`cs-equal?`).
- **Other values** are written as the CS expression that creates them, wherever one exists: `Point(3, 4)`, `#date[2024-01-15]`, tables as table literals.

Until revision 14, the printer wrote every symbol with a quote (`['a, 'b]`), so that the written form of every value was an expression. That made printed data noisy and differed from LispKit's own output for no benefit to readers.

| Value | Written form |
|---|---|
| booleans | `true`, `false` |
| exact numbers | `42`, `-7`, `1/3`, `123456789012345678901234567890` |
| inexact reals | `1.5`, `1e21`, `-0.0`, `inf`, `-inf`, `nan` |
| complex numbers | `1 + 2i`, `1.5 - 0.5i`, `2i` |
| characters | `#\a`, `#\space`, `#\x3bb` |
| strings | `"line\n"` (R7RS escapes) |
| symbols | `abc`; `` `hello world` `` and `` `in` `` if not a word or a keyword |
| lists | `[]`, `[1, 2, 3]`; improper lists `1 :: 2 :: 3` |
| vectors (fixed or growable) | `#[1, 2]` |
| bytevectors | `#u8[0, 255]` |
| hashtables | `[:]`, `[a: 1, "b": 2, [1, 2]: 3]`, entries sorted by key |
| datatype values | `Node(Empty(), 4, Empty())` (a constructor call) |
| tables | `#table[name, age: integer; "Alice", 34; "Bob", {}]` |
| cell ranges | `A1:C3`, `B*`, `Data.*1:*3` |
| date-times | `#date[2024-01-15T10:30 Europe/Zurich]`; displayed as `2024-01-15 10:30` (F13) |
| records | `Point(3, 4)` (a constructor call) |
| cell identifiers | `A1` for a cell of the current sheet, `Data.A1` or `` `Q1 Data`.A1 `` otherwise |
| void | `{}`; displayed as the empty string |
| multiple values | `(1, 2)` |
| procedures, ports, other objects | LispKit's form, e.g. `#<procedure fib>` (not readable) |

- **Procedures.** `cs-write(obj [, port])` writes, `cs-display(obj [, port])` displays, and `cs-string(obj)` returns the display form as a string (used by `&`, D5). Display differs from write only for a string, character or void at the top: `cs-display("a")` prints `a` and `cs-display({})` prints nothing (decided: empty cells print as `""`), but `cs-display(["a", {}])` prints `["a", {}]`, as Python's `str` does for containers.
- **Map order** (decided). Entries are sorted by key: booleans (`false` first), then real numbers by value, characters and strings by code point, symbols by name, and all other keys by their written form. Sorting happens only when printing; it costs O(n log n) per printed map, which is negligible next to formatting the entries.
- **Datatype values** are tagged values whose payload is the list `(constructor arg …)`. The printer writes them as constructor calls. Values of other types created with `make-type` (which have no such payload) use LispKit's form.
- **Tables** are written as table literals (F11). Column names that are not plain identifiers are written as strings. Column types are written only where inference would yield a different type: for `object` columns, whose values read back as arrays, and for columns without values, which would be inferred as boolean. Missing values are written as `{}`. The REPL writes a table at the top level with one row per line and abbreviates tables longer than 20 rows, marking the omitted rows with a comment (`/* 120 more rows */`).
- **REPL.** A CS REPL prints each result with `cs-write`. A void result prints nothing; multiple results print as `(1, 2)`. Error messages are unchanged.
- **Sub-expressions.** The printer adds parentheses where precedence requires them: an improper list whose car is itself an improper list prints as `(1 :: 2) :: 3`.
- **Cell identifiers** are the one deliberate exception to the guiding rule: `A1` evaluates to the cell's value, not to its identifier. The short form is far more readable in REPL output and error messages; `cell-id(Data, 1, 1)` would be the readable alternative.
- **Cycles.** Cyclic structures have no CS syntax (there are no datum labels). The printer marks a repeated container on the current path as `#<cycle>`.
- **Reference-shaped symbols.** Symbols that are spreadsheet references when references are enabled are always written with backquotes (`` `A1` ``, `` `self` ``), so that a quoted symbol such as `` '`A1` `` reads back whether references are enabled or not. The printer therefore needs no configuration.

### [F10] Algebraic datatypes and `match` (decided)

The syntax mirrors `(lispkit datatype)` feature by feature: `define-datatype` with predicates and invariants, `define-pattern`, and `match` with guards, alternatives, `else`, `as`, wildcards, literal, quoted, value and list patterns.

**Datatypes.**

```
datatype Tree {
  case Empty();
  case Node(left, element, right) where Tree?(left) && Tree?(right)
}
⇒ (define-datatype <Tree> Tree? (Empty) (Node left element right)
     where (and (Tree? left) (Tree? right)))
```

- As for records (F4), the type is bound to `<Tree>` and the predicate to `Tree?`. Each variant defines a constructor of its name, which also serves as its pattern: `Node(Empty(), 4, Empty())` creates a value.
- `where` attaches an invariant, which the constructor checks. A violation raises "cannot create datatype variant".
- Variants have plain parameters: no defaults, no rest parameters, no `mutable`. Datatype values are immutable.
- **Nullary variants need parentheses** (decided), in definitions, expressions and patterns alike: `Empty()`. `Empty` alone is the constructor procedure, and in a pattern it is a variable that matches anything. To catch the classic mistake `case Empty: …`, the CS front end warns when a pattern variable has the name of a datatype constructor in scope.

**Member access** (decided). `n.left` reads the parameter `left` of the variant that `n` is an instance of. `(lispkit datatype)` keeps no parameter names at runtime, so the translator adds a hidden definition after `define-datatype` that registers them:

```
(define tmp (cs-register-datatype! <Tree> (list (list Empty)
                                                (list Node 'left 'element 'right))))
```

- `member-ref` finds the registry entry of the value's type and the variant via `deconstruct-datatype` of `(lispkit internal)`, which returns a value's arguments if it was built by a given constructor. It then returns the argument at the parameter's position. The position can be cached per variant and name.
- A variant without that parameter is a runtime error naming the variant: `Empty()` has no `left`. Variants may use the same name at different positions.
- Datatype values are immutable, so `n.left = x` is an error.
- The registration is a definition, not an expression, so a datatype stays part of its definition group and can be used by mutually recursive functions defined next to it (D17).
- Datatypes defined in Scheme have no registered names; `cs-register-datatype!` is exported, so a Scheme library can opt in.
- Derived patterns (`pattern Single(x) := …`) define no members.

**Derived patterns.**

```
pattern Single(x) := Node(Empty(), x, Empty())
⇒ (define-pattern (Single x) (Node (Empty) x (Empty)))
```

`Single` can then be used both as a pattern (`case Single(x): …`) and as a constructor (`Single(6)`). The right-hand side must be a variant pattern; its wildcards become `#f` when `Single` is used as a constructor, as in LispKit. `pattern` is a contextual keyword.

**Match.**

```
match t {
  case Empty(): 0;
  case Single(x): 1;
  case Node(l, _, r) if l == r: 2 * size(l) + 1;
  case Node(l, _, r): size(l) + size(r) + 1
}
⇒ (match t ((Empty) 0) ((Single x) 1) ((Node l _ r) where (cs-equal? l r) …) ((Node l _ r) …))
```

- The subject is evaluated once. Cases are tried in order; the first case with a matching pattern and a true `if` guard wins. `default:` maps to `else`. Without `default`, a value that matches no case raises "no matching case".
- `case p1, p2: …` lists alternatives, like the labels of `switch`; it maps to `(or p1 p2)`. All alternatives must bind the same variables, which the parser checks.
- Case bodies are `Body`s and may contain definitions (D17); `match` is a primary expression, like `switch`.
- `if` introduces guards, as in comprehensions (F7) and `catch` (F8). Only `datatype` uses `where`, for invariants, where the word comes from LispKit.

**Patterns.**

| Pattern | Matches | Maps to |
|---|---|---|
| `x` | anything, binding `x` | `x` |
| `_` | anything | `_` |
| `42`, `-1`, `"a"`, `#\a`, `true` | an `equal?` literal | `42`, `-1`, `"a"`, `#\a`, `#t` |
| `'sym`, `'(1 2)` | a quoted datum | `'sym`, `'(1 2)` |
| `(e)` | the value of `e`, compared with `equal?` | `,e` |
| `[]`, `[p1, p2]` | a list of that length | `(list)`, `(list p1 p2)` |
| `[p1, rest...]`, `[p1, _...]` | a list with at least one element | `(list p1 . rest)`, `(list p1 . _)` |
| `p1 :: p2 :: rest` | the same, written with cons | `(list p1 p2 . rest)` |
| `Node(p1, p2, p3)` | a variant or derived pattern | `(Node p1 p2 p3)` |
| `p as x` | `p`, binding the whole value to `x` | `(p as x)` |

- A value pattern uses parentheses: `case (limit): …` matches the current value of `limit`, while `case limit: …` binds a new variable.
- In a cons pattern, the last element must be a variable, `_` or a list pattern: `x :: [y]` is `[x, y]`. `(lispkit datatype)` has no other tail patterns.
- `as` binds the whole pattern to its left. Within a cons chain, `as` applies to the whole chain: `x :: xs as l` binds `l` to the list.
- Records defined in CS can be matched with their constructor (F4). There are no vector, map or table patterns; `(lispkit datatype)` has none. Vector and map values can still be matched as values: `case (#[1, 2]): …`.

Corner cases:

- Literals are compared with `equal?` (decided), so `case 1:` does not match `1.0`, while `switch` would.
- `match` has no exhaustiveness check; it would need static knowledge of all variants.
- `match` works on any value, not only on datatype values: lists, numbers and strings can be matched with list and literal patterns.

### [F11] Tables (decided)

Tables are represented as immutable data frames of `(lispkit data-frame)` (decided), which is built on Apple's TabularData framework. Sheets themselves are not data frames; named tables within sheets are (F12). CS adds table literals, written row by row:

```
#table[name, city, age: integer;
       "Alice", "Zurich", 34;
       "Bob",   "Basel",  {}]
⇒ (cs-table '("name" "city" "age")
            (list (list "Alice" "Zurich" 34) (list "Bob" "Basel" (void)))
            '(("age" . integer)))

#table[x, square; [i, i * i] for i from 1 to 10]
```

- **Header.** Column names are identifiers or strings (`#table["first name", age]`). An optional `: type` gives the column type (`integer`, `double`, `boolean`, `string`, `date`, `data`, `array`, `object`); otherwise the type is inferred, as `rows->data-frame` does. Unknown types and duplicate column names are syntax errors.
- **Rows** are separated by `;`, values by `,`, and every row must have one value per column. Inside `#table[ … ]`, `;` separates rows, not statements. Elements may be spread (`#table[a, b; xs...]`).
- **Comprehensions.** Instead of literal rows, a comprehension can produce the rows; each element must be a list with one value per column.
- **Missing values.** CS uses void for missing values everywhere: `{}` in a literal is a missing value, and reading a missing value yields void. This keeps missing booleans apart from `false` and matches empty cells (F5). `(lispkit data-frame)` supports this directly (decided): when a data frame is created, void is a missing value in every column type, and type inference skips it; the reading procedures (`data-frame-ref`, `data-frame-row`, `data-frame-column`, `data-frame->rows`, `data-frame->columns`) take an optional last argument, the value returned for missing cells, which the prelude sets to void. Without it, they return `#f`, as before. A column without values is inferred as a boolean column, as in `rows->data-frame`.
- **Values** (decided). A table stores what a data frame can store; `cs-table` checks every value and reports the column of a value that cannot be stored:

  | CS value | Stored as | Read back as |
  |---|---|---|
  | fixnum | integer | the same |
  | float, rational, bignum | double | a float (`1/3` becomes `0.333…`) |
  | `true`, `false` | boolean | the same |
  | string, symbol | string | a string (`'a` becomes `"a"`) |
  | date | date (a point in time) | a date in the device's time zone |
  | bytevector | data | the same |
  | list, vector | array | a list |
  | void | missing | void |
  | character, map, record, datatype value, procedure | — (error) | — |

  `(lispkit data-frame)` also treats `#f` as missing in columns that are not boolean, so `false` may only appear in boolean columns: `#table[a; false; 1]` is an error, since `false` would silently become a missing value. Likewise, a boolean column only stores `true`, `false` and void. Columns of type `object` store association lists, e.g. `['k :: 1]`; they are read back as such lists, with symbol keys sorted by name.
- **Access.** `t[i]` is row `i`, counted from 0 as in all CS indexing (decided) and as in `(lispkit data-frame)`. `t["age"]`, `t['age]` and `t.age` are the column as a fresh growable vector, with void for missing values; a single value is `t[i][j]` or `t.age[i]`. An unknown column is an error. Iterating over a table yields its rows. Tables are immutable, so `t[i] = …` and `t.age = …` are errors.
- **Equality and `&`** (decided). Two tables are `==` if they have the same column names in the same order, the same number of rows, and cells that are equal with `cs-equal?`; column types are ignored, as `1 == 1.0` is true. A missing value only equals a missing value. `t & u` appends the rows of `u` to those of `t` (`data-frame-append`); both need the same column names and types.

**Rows** are lists of values in column order (decided), as `data-frame-row` returns them, with void for missing values. They are not maps, because maps do not preserve order (D10) and a row would lose the order of its columns. Views that also allow access by column name were considered and rejected in favor of plain lists. Columns are accessed by position, or by taking the row apart:

```
[r[0] for r in people if r[1] > 30]
for r in people do match r { case [name, age]: display(name & ": " & age) }
```

To work by name, use columns instead of rows: `people.age` is the column as a vector.
- **Printing.** Tables print as table literals (F9).
- **Procedures** (decided). `(lispkit cs)` adds a few table procedures with CS conventions (void for missing values, rows as lists). Everything else, such as grouping, joins, CSV and JSON, comes from `(lispkit data-frame)`, whose procedures CS code can call directly once it imports `lispkit.data-frame`.

  | Procedure | Result |
  |---|---|
  | `table?(x)` | whether `x` is a table (a data frame) |
  | `make-table(names, rows [, types])` | the function form of a table literal; `names` and `rows` are lists or vectors, `types` an association list or map from names to types |
  | `table-columns(t)`, `table-size(t)`, `table-rows(t)` | the column names, the number of rows, the rows as a list |
  | `table-with-column(t, name, values [, type])` | `t` with column `name` replaced or added |
  | `table-filter(t, pred)` | the rows for which `pred(row)` is true |
  | `table-select(t, names)` | the columns `names`, in this order |
  | `table-sort(t, key, …)` | the rows sorted by the keys; a key is a column name or `name :: 'descending` |
  | `table-append(t, u, …)` | the rows of all tables |
- **Scheme access** (decided). Tables must remain usable from LispKit code in s-expression syntax, e.g. by spreadsheet hosts and Scheme libraries. A table is therefore a plain data frame without a CS wrapper, and every table feature is provided by a procedure of `(lispkit cs)` or `(lispkit data-frame)`: the translation of CS syntax only emits calls to these procedures, never inline code that has no Scheme counterpart. The only CS-only part is the literal syntax `#table[…]`, which is itself a call of `cs-table`. Scheme code reads tables with the procedures of `(lispkit data-frame)`, where missing values follow LispKit's conventions, or uses the CS semantics through the same procedures CS code is translated to:

  | CS | Scheme |
  |---|---|
  | `#table[name, age: integer; "Alice", 34]` | `(cs-table '("name" "age") (list (list "Alice" 34)) '(("age" . integer)))` |
  | `t[i]` | `(cs-ref t i)` |
  | `t["age"]`, `t.age` | `(cs-ref t "age")`, `(member-ref t 'age)` |
  | `for r in t do …` | iteration with `(make-iterator t)` |
  | `t == u` | `(cs-equal? t u)` |
  | printing a table | `(cs-write t)`, `(cs-string t)` |

  Procedures added for tables later, such as table operations in `(lispkit cs)`, follow the same rule. Tests use a CS table from Scheme and a data frame created in Scheme from CS.

### [F12] Representing sheets (decided: option C)

Tables are data frames (F11). Sheets use the host's own model, and named tables within sheets are data frames (decided: option C below). The grammar does not depend on this choice: references always go through the `cell-ref` and `range-ref` hooks. The four options that were considered:

**A. One data frame per sheet, as a grid.** Columns are named `A`, `B`, `C`, …, and every cell is a data-frame value.

- For: a single model; sheets are immutable values that CS can pass around, filter and sort.
- Against: data-frame columns have one type, and `(lispkit data-frame)` rejects columns with mixed values. A typical sheet column, with a text header above numbers and a total below, cannot be stored except as strings, which loses the types and makes every read parse. Storage is dense: one value in `Z1000` allocates 26,000 cells.

**B. Data frames extended with an `any` column type.** As A, but `(lispkit data-frame)` gains a column type holding arbitrary LispKit values (TabularData's columns are generic, so this is possible).

- For: a single model without A's type problem; data-frame operations work on whole sheets.
- Against: it needs a LispKit extension. Type inference, numeric aggregation (`mean`, `sum`), and CSV/JSON typing do not apply to `any` columns, so they need special cases. Storage stays dense. Each edit creates a new data frame; copy-on-write copies only the edited column, which is fine for interactive edits but slow for bulk updates unless the host batches them.

**C. A sheet model of the host, with data frames for tables (hybrid).** The host stores sheets in its own sparse model (values, formulas, formats per cell), and CS reads cells through the hooks. Rectangular regions with a header row can be declared as named tables, as in Excel and Numbers. CS sees a named table as a data frame: `Sales` is the data frame, `Sales.amount` a column, `Sales[0]` the first data row.

- For: free-form sheets with mixed types, sparse storage and per-cell formulas, as users expect from a spreadsheet; data frames exactly where data is tabular; no change to LispKit.
- Against: two models. Reading a table region builds a data frame, which the host should cache and invalidate per edit. Data-frame operations are not available on arbitrary ranges; a prelude function `range->table(A1:D20)` can convert a range whose first row holds the column names.

**D. Structured sheets (database-like, as in Airtable).** Every sheet is a data frame with named, typed columns and no free-form cells. Formulas are computed columns rather than cell formulas.

- For: the simplest mapping, strong typing and data-frame operations everywhere; immutable snapshots come naturally.
- Against: it is a different product from a classic spreadsheet. A1 references fit poorly, because the header is not a cell and row label 1 becomes the first data row; references by column name (`amount` in the current row) would serve better and would need new syntax.

Considerations common to all options:

- **Snapshots.** In every option, CS code sees an immutable state during an evaluation, which suits read-only references (F5). Mutation stays with the host.
- **Missing values** are void in CS. Since milestone 3, void is also the missing value of data frames (F11), so no conversion is needed.
- **Indexing.** With zero-based coordinates (F5), `A1` is row 0 of the grid in A, B and C, while in C a table's row 0 is its first data row below the header. In D they coincide.

**Decision: C.** It keeps the spreadsheet familiar and needs no LispKit change, while giving CS data frames wherever data is tabular. B remains possible later if whole-sheet data-frame operations prove necessary.

What C means for CS:

- **Sheets** are host objects. CS uses them only as the first argument of the hooks (`Data.A1`) and through member access (below). They are not data frames and are not iterable; ranges are.
- **Cells** are read through `cell-ref` and `range-ref` (F5). The host answers them from its sparse model: an empty cell is void, and a formula cell yields its computed value.
- **Named tables** are rectangular regions with a header row, which the user declares in the app. The header row gives the column names; it is not part of the data, so row 0 of a table is the first row below the header. The host infers or stores the column types. A table is read as a data frame snapshot, which the host caches until the region changes.
- **Referring to tables** (decided). A table is always reached by member access on its sheet, which the prelude's `member-ref` delegates to `table-ref sheet 'Sales`, which asks the sheet. Tables are never bound as variables: user definitions cannot shadow them, and table names never collide with references.
- **`self`** (decided) denotes the current sheet: `self.Sales` is a table of the current sheet, `sum(self.Sales.amount)` sums one of its columns, and `self.A1` equals `A1`. With references enabled, `self` is a reserved keyword that maps to `(current-sheet)`, so it cannot be redefined. In code that runs without a current sheet (a script outside a formula), `(current-sheet)` raises an error.
- **Ad-hoc tables.** `range->table(A1:D20)` converts a range whose first row holds the column names into a data frame, so data-frame operations also work on ranges that were not declared as tables.
- **Dependencies.** A formula that refers to a table depends on its whole region, as it would on a range. CS records the tables, ranges and cells a formula reads and returns them with its result (below).

**The host interface** (decided, milestone 4). A host implements its sheets in Swift as subclasses of `CSSheet`:

```swift
open class CSSheet: NativeObject {
  open var name: String                                      // Data.A1 prints with it
  open func cell(column: Int, row: Int) throws -> CSCell     // .value(v), void if empty, or .pending(formula)
  open var usedArea: CSArea?                                 // extent of B* and *3; nil if empty
  open func table(named name: String) throws -> DataFrame?   // a named table, or nil
  open func computed(_ result: CSFormulaResult, column: Int, row: Int)   // a formula's result
}
```

- **Sheets** are LispKit values, bound by name in the environment of the formulas with `CSContext.bind(sheet:in:)`, so `Data.A1` and `` `Q1 Data`.A1 `` reach them without sheet names in the grammar. A user definition `Data := 5` in that environment hides the sheet. There is no global host object: every read goes to the sheet it concerns.
- **Errors.** `cell(column:row:)` and `table(named:)` may throw, e.g. for a reference beyond the sheet or a cell whose formula failed; the error is raised in the code that reads the cell, where `try`/`catch` can handle it.
- **Formulas.** `CSContext.makeFormula(source, in: env)` parses and translates a formula once, and compiles it on first use. `CSContext.evaluate(formula, sheet:, column:, row:)` evaluates it with `sheet` as the current sheet and returns a `CSFormulaResult`: the value or the error (syntax errors are thrown by `makeFormula`; nothing else is thrown), and the dependencies. If the formula belongs to a cell, the result is also passed to `computed`, as for pending cells.
- **Pending cells.** A sheet need not compute its formulas ahead of time: `cell(column:row:)` returns a formula cell whose value is unknown as `.pending(formula)`. CS evaluates the formula within the evaluation that reads the cell, records its dependencies separately, reports the result with `computed`, and returns the value, or raises the error, in the formula that read the cell. A formula that reaches its own cell again fails with `circular reference: A1 → B1 → A1`, and so does every formula on the cycle that is read.
- **Dependencies** are recorded per evaluation, in the order in which they are first read: a cell for `cell-ref` (also `cell-ref(id)`), the whole range for `range-ref` (also when a range is iterated or converted with `range->table`), and the table for `table-ref`. They follow the path the evaluation takes, and are also recorded for evaluations that fail, so that a formula that failed on an empty cell is recomputed when the cell changes. Ranges of whole columns and rows depend on the whole column or row, not only on its used area.
- **The current sheet** is dynamic: `self` and references without a sheet refer to the sheet of the innermost formula being evaluated, so a function defined in a program and called from a formula reads that formula's sheet. Outside of formulas, `CSContext.defaultSheet` is the current sheet (the REPL sets it with `--sheet`); without one, `current-sheet()` raises an error.
- **Snapshots.** The host must not change cells while a formula is evaluated, and must not call `evaluate` from within `cell(column:row:)`; evaluation is synchronous.
- **Copying formulas.** `CSFormula.references` lists the references of a formula with their `$` markers, source positions and sheet names, and `relocated(columns:rows:)` returns the source with the relative coordinates moved, as when a formula is copied to another cell.
- **Reference implementation.** `CSWorkbook` holds in-memory sheets (`CSGridSheet`) whose cells are values or formulas; it caches formula results and, when a cell or table changes, clears the results that depend on it, across sheets. Cells can be loaded from CSV, where fields starting with `=` are formulas, and files `Name.Table.csv` next to `Name.csv` become named tables. The tests, the examples `Budget.lcs` and `Store.lcs` and the REPL's `--sheet` option use it.
- **Guide.** [Sheets.md](Sheets.md) explains the sheet model, the evaluation model with the requirements for host applications, the API and formulas, with a guided tour of `Store.lcs`.


### [F13] Date literals (decided)

Dates are values of `(lispkit date-time)`, which data frames use for `date` columns. A date literal is a single token that contains an ISO 8601 date, an optional time and an optional time zone:

```
#date[2024-01-15]                          (date-time 2024 1 15)
#date[2024-01-15T10:30]                    (date-time 2024 1 15 10 30)
#date[2024-01-15T10:30:05.25Z]             (date-time "UTC" 2024 1 15 10 30 5 250000000)
#date[2024-01-15 Europe/Zurich]            (date-time "Europe/Zurich" 2024 1 15)
#date[2024-01-15T18:00 America/New_York]   (date-time "America/New_York" 2024 1 15 18 0)
```

- **Syntax.** The date is `YYYY-MM-DD`. The time follows after `T` as `hh:mm`, `hh:mm:ss` or `hh:mm:ss.fff`. The zone is `Z` (UTC) directly after the time, or a time zone identifier or abbreviation after a space (`Europe/Zurich`, `CET`). The `#date[` prefix follows `#u8[` and `#table[`; unlike those, its content is not a list of expressions but fixed text, scanned as one token.
- **Why `#date[…]`.** A bare `2024-01-15` would be the subtraction `2024 - 1 - 15` if spaced, and an error otherwise (L4); a string with a conversion call (`date("2024-01-15")`) is only checked at runtime. The prefix makes dates visible to the scanner, which checks them early.
- **Checks.** The scanner checks the ranges of all components, including the length of the month and leap years: `#date[2023-02-29]` is a lexical error. The time zone is checked when the literal is evaluated, since the set of zones belongs to the platform.
- **Missing parts.** A literal without a time denotes 00:00. LispKit has no date-only type, so a date is a date-time at midnight. A literal without a zone uses the device's time zone when it is evaluated, as `date-time` does (decided).
- **Calendar numbers.** Months and days count from 1, as in ISO 8601 and as `date-time-month` returns them. The zero-based rule (F5) applies to positions in collections and sheets, not to calendar fields.
- **Comparisons.** `<`, `<=`, `>` and `>=` compare date-times by point in time, and `==` is true for the same point in time in any zone (`date-time=?`), consistent with `1 == 1.0` (D5). As map keys, date-times are compared with `equal?` (D10).
- **Printing.** `cs-write` writes the literal form, always with the zone, so the result reads back as the same point in time: `#date[2024-01-15T10:30 Europe/Zurich]`. Seconds and fractions appear only when they are non-zero, and the time only when it is not midnight. `cs-display` and `&` use the readable form without prefix and zone: `"Due: " & due` is `"Due: 2024-03-31"`.
- **Not literals.** Date literals are primary expressions, not `Literal`s: they create a new date-time object when evaluated and cannot be quoted. In patterns they are written as value patterns: `case (#date[2024-01-01]): …`. As map keys they are written as they are: `[#date[2024-01-01]: "New Year"]`.
- **Arithmetic** (decided). `+` and `-` do not accept dates; `d + 7` is an error naming both operands. Dates are shifted with `date-time-add(d, 7)` (days, with optional hours, minutes and seconds) and compared in time with `date-time-diff-seconds(d2, d1)`. Arithmetic operators therefore stay plain numeric procedures.
- **No other time literals** (decided). There are no literals for durations or times of day; durations are numbers of seconds, and times of day are date-times or numbers, built with ordinary functions.
- **Tables.** Date literals fit into table literals: `#table[day: date, amount; #date[2024-01-15], 120]`.

Corner cases:

- `#date[2024-1-5]` is an error: ISO 8601 requires two-digit months and days. The error message suggests `#date[2024-01-05]`.
- Times such as `24:00` and leap seconds (`23:59:60`) are rejected.
- A literal without a zone denotes different points in time on devices in different time zones. This is intended (decided): a date without a zone means local time wherever the sheet is opened. Spreadsheet files that must denote the same instant everywhere use explicit zones.

---

## The `(lispkit cs)` prelude

| Name | Used by | Semantics |
|---|---|---|
| `cs-equal?` | `==`, `!=`, `switch` | numbers with `=` at any depth, otherwise structural (D5) |
| `cs-less?`, `cs-less-equal?`, `cs-greater?`, `cs-greater-equal?` | `<`, `<=`, `>`, `>=` | variadic; real numbers, strings, characters or date-times, not mixed (D5, F13) |
| `cs-append` | `&` | D5 |
| `cs-write`, `cs-display`, `cs-string` | REPL, `&` | CS printer (F9); void displays as `""` |
| `cs-ref`, `cs-set!` | `xs[i]`, `xs[i] = v` | D9 |
| `member-ref`, `member-set!` | `p.x`, `p.x = v` | records, maps, datatype values, tables (F4) |
| `cs-register-datatype!` | datatype definitions | parameter names for member access (F10); exported |
| `make-iterator` | `for`, comprehensions | F2, F7 |
| `cell-ref`, `range-ref` | references | read cells through the sheet (F5, F12); `cell-ref(id)` for a cell identifier |
| `cell-id`, `cell-id?` | range iteration | record type `<cell-id>` with fields `sheet`, `column`, `row` (F5); accessors `cell-id-sheet` etc. |
| `cell-range`, `cell-range?` | ranges | record type `<cell-range>` with fields `sheet`, `column1`, `row1`, `column2`, `row2` (F5); accessors `cell-range-sheet` etc. |
| `range-values` | — | the values of the non-empty cells of a range, in row-major order (F5) |
| `cs-table` | table literals | `make-data-frame` with void as missing values, after checking every value (F11) |
| `table?`, `make-table`, `table-columns`, `table-size`, `table-rows`, `table-with-column`, `table-filter`, `table-select`, `table-sort`, `table-append` | — | table procedures (F11) |
| `range->table` | — | a range with a header row as a data frame (F12) |
| `table-ref` | `Data.Sales` | a named table of a sheet as a data frame (F12) |
| `current-sheet` | `self` | the current sheet (F12) |
| `sheet?`, `sheet-name`, `formula?` | — | sheets and formulas of the host (F12) |
| `cell-name`, `range-name`, `name->cell-id`, `name->cell-range` | — | cell and range names (F5) |
| `inf`, `nan` | — | `+inf.0`, `+nan.0` |
| `cs-load` | — | `cs-load(path [, env])` evaluates a CS file, like `load` for Scheme files; by default in the environment of the calling CS code |

Everything else used by the mappings comes from existing LispKit libraries.

The prelude consists of two libraries in `cs.sld`. `(lispkit cs runtime)` contains everything, including the helpers that only code generated from CS syntax uses (`cs-end?`, `cs-car`, `cs-spread`, `cs-record-constructor` and others); the CS core environment imports it. `(lispkit cs)` exports the names of the table above, and CS programs import it by default. Generated code refers to the helpers through the core environment, so a program can define a name such as `` `cs-end?` `` without affecting CS syntax.

---

## Implementation notes

The first implementation milestone (scanner, parser, translator and the core of the prelude) departs from the decisions above in these points:

- **Source positions (D15).** LispKit's compiler does not accept `.syntax` nodes: compiling one ends in `preconditionFailure("cannot push syntax onto stack")`. The translator therefore emits plain expressions. Syntax errors and translation errors carry exact CS positions; runtime errors carry none.
- **`match` (F10).** The translator compiles `match` into explicit matching code instead of using the `match` form of `(lispkit datatype)`. It uses the same deconstruction protocol (`deconstruct-datatype`), so datatypes, CS records and `define-pattern` work unchanged, and the decided semantics stay: literals compare with `equal?`, and no matching case is an error. The `match` form has three bugs that CS patterns would hit:
  - `(p as v)` expands into the pattern `(cons p q)`, so `cons` becomes a pattern variable and the patterns after it are not bound.
  - A list pattern applied to a shorter list raises a type error (`car` of `()`) instead of failing to match.
  - A list pattern applied to a value that is not a list raises a type error instead of failing to match.
- **Library names (D14).** Keywords are valid parts of library names, as in `import lispkit.datatype` or `import lispkit.record`; Grammar.bnf is updated. A keyword cannot be imported by name; `` (lispkit.match only `match`) `` uses a verbatim identifier.
- **Uncaught raises.** LispKit returns an object that is raised but not caught, and is not an error object, as the result of the evaluation. `CSContext` wraps top-level expressions so that such a raise becomes an error. (Replaced in the third milestone, see below.)
- **Spread arguments and elements** accept any iterable collection, not only lists (`cs-spread`).
- **Record constructors** check the number of arguments themselves, so arity errors name the record.

The second milestone (printer, REPL and datatype member access) adds these points:

- **Native printer (F9).** The printer is written in Swift (`CSPrinter`) and reaches the prelude through the native library `(lispkit cs native)`. It asks the CS scanner whether a symbol is a plain identifier, so the printer and the parser always agree on when backquotes are needed. `CSContext.printer` exposes it to hosts; it is shared by all CS contexts of a LispKit context.
- **Complex numbers.** LispKit's complex numbers are always inexact, so their parts are written without a trailing `.0`: `1 + 2i`, as in the F9 table. Parts that are infinite or NaN have no CS literal and fall back to `@(make-rectangular …)`.
- **Values without CS syntax.** An empty symbol is written as `@(string->symbol "")`; boxes, mutable pairs, procedures and other objects use LispKit's form.
- **Cycles.** LispKit lists are immutable, so only vectors, records and maps can be cyclic; the printer tracks those on the current path.
- **Map keys.** Keys are written like values: symbols as names (`` [`in`: 1] ``), other keys in their written form (`[[1, 2]: 3]`).
- **REPL.** `CSRepl` prints nothing for input that ends in a definition or an import; LispKit itself returns the defined name. An empty line ends incomplete input, which then reports its syntax error.
- **Datatype members (F10).** `member-ref` finds the type's registry entry through the value's type tag; the error for a missing member names the variant.

The third milestone (hardening of the core language) adds these points:

- **Uncaught raises.** LispKit continues with the next top-level expression when an object that no handler catches was raised with `raise` or `error`, so `z := 5; throw 3; z` returned 5. `CSContext` now evaluates the top-level expressions itself and stops at the first uncaught exception; a raised object that is not an error object becomes the error `uncaught exception: obj`. This replaces the wrapper of the first milestone.
- **Call traces.** `CSContext.printableDescription(of:)` formats errors without the frames of the procedures that evaluate top-level expressions and without the frames that `raise` leaves behind for `throw`: `g(1)` reports `(/ …), (f 1), (g 1)`. The REPL uses it.
- **Bootstrapping.** `try`/`catch` only catches errors raised by primitives (`1 / 0`) once the LispKit context is bootstrapped. `CSContext` bootstraps the context unless the host has done so.
- **User environment.** CS programs import `(lispkit cs)`, the public part of the prelude, instead of all of it (see the prelude section).
- **Rest patterns (F10).** The rest of a list pattern, `[p, rest...]` or `[xs...]`, only matches a pair or the empty list, as the pattern table says ("a list"). The check takes constant time, so it does not detect an improper list whose end is further away. `h :: t` still matches any pair.
- **Semantic errors.** Pattern variables that occur twice in a pattern, variants defined twice in a datatype, loop variables that occur twice in one for header (nested headers may shadow), and unknown time zones in date literals are errors. Every semantic error is reported once.
- **Strings.** A string literal ends at the end of its line: an unclosed string is reported as "unterminated string" with a hint, instead of swallowing the following lines up to the next `"`. A `\` before the line ending continues the string on the next line; as in R7RS, the whitespace around the line ending is dropped (LispKit's reader keeps the whitespace on the next line and rejects whitespace before the line ending, so the scanner removes continuations before calling it). Other malformed strings name the reason, e.g. "invalid string literal: illegal escape sequence".
- **Error recovery.** A statement that fails at its first token is skipped up to its end, so a stray `case` or `}` no longer causes a second error on the same line.
- **Loading CS files.** `cs-load(path [, env])` evaluates a CS file and returns the value of its last top-level item (void if that is a definition or an import). It resolves `path` like `load` and appends `.lcs` if needed. CS files use the extension `.lcs` ("LispKit with conventional syntax", `CSContext.fileExtension`) rather than `.cs`, which editors associate with C#. Without `env`, it evaluates the file in the environment of the CS code that calls it, e.g. the REPL's, so the definitions of the file become available there; `CSContext` keeps track of the environments of the evaluations in progress for this. As with `load`, every top-level item is compiled after the previous one was evaluated, `source-directory()` is the directory of the file, and loading ends with the first syntax error (reported with its position in the file) or uncaught exception.
- **One CS context per LispKit context.** LispKit creates one instance of the native library `(lispkit cs native)` per LispKit context; it owns the CS context of that LispKit context and creates it on first request. Hosts get it with `CSContext.shared(in:)`, and `cs-load` uses the same object. The CS context refers to its LispKit context with `unowned`, as LispKit's own environments and libraries do. It neither bootstraps the LispKit context nor requires it to be bootstrapped: as for Scheme code, bootstrapping is the host's job, and only `try`/`catch` of errors raised by primitives depends on it. Whether spreadsheet references are enabled is an option of each call that parses code (`CSOptions`): programs default to no references and cell formulas to references, so one CS context serves both. `cs-load` parses a file with the options of the code that calls it.
- **Default environment.** CS code is evaluated in the interaction environment of the LispKit context unless the host passes another environment, so that CS and Scheme code share their definitions, and Scheme procedures that default to the interaction environment (`load`, `interaction-environment`, `macroexpand` and `compile` of `(lispkit debug)`) work as expected. On first use, only `(lispkit cs)` is imported into it. The translation of CS syntax refers only to the CS core environment, so CS code needs no other library; which procedures it can call by name, e.g. those of `(lispkit base)` or only those of `(scheme base)`, is the host's choice, as for Scheme code. `makeEnvironment` creates separate environments, e.g. one per document, with `(lispkit cs)` and the given libraries (by default `(lispkit base)` and `(lispkit date-time)`). The REPL tool imports `(lispkit base)` and `(lispkit date-time)`, or `(scheme base)` with `--r7rs`. Two LispKit fixes made this possible: function definitions generated by macros (as in `define-record-type`) referred to `lambda` in the environment of the code being compiled, and library files were evaluated in the interaction environment, where the declarations of a library leaked into it if `define-library` was not bound there.
- **Tests.** Every mapping comment of Grammar.bnf has a golden test; the tour (without the table) evaluates end to end, and also line by line in the REPL; truncated and randomly mutated programs check that the parser terminates without crashing and reports errors at positions within the source.

Milestone 4 of the roadmap (spreadsheet references and the host model, see the decision log) adds these points:

- **Nested evaluation in Scheme.** A pending cell is evaluated by prelude code within the evaluation that reads it, not by the host calling back into LispKit from `cell(column:row:)`. A Swift procedure that calls LispKit's virtual machine again cannot catch the errors raised by primitives without corrupting the machine's stack, and `try`/`catch` in the nested formula would not see them; in Scheme, both work. `evaluate` therefore returns an error, and `eval` throws one, when they are called while LispKit is evaluating code (LispKit itself would stop with a precondition failure). A formula that calls `exit` fails with the error `formula … called exit`; an aborted evaluation fails with `abortion`.
- **Formula outcomes.** Each formula runs within a `guard` that turns any raised object into its result, so evaluations end normally even when they fail; `cs-begin-formula!` and `cs-end-formula!` of `(lispkit cs native)` keep the stack of formulas in progress, which `CSContext` resets after each evaluation.
- **Records.** `cell-id` and `cell-range` are records of `(lispkit cs runtime)`, registered as CS records without mutable fields, so `id.row = 1` is an error. The printer writes them as references, with the sheet name if the sheet is not the current sheet.
- **Names.** Cell and range names are parsed and formatted natively (`CSReferenceName`), with the same rules as the scanner; `name->cell-range` normalizes the corners like `cell-range`.

Milestone 7 (formatting and syntax conversion) adds these points:

- **Converted programs run unchanged.** The tests convert every example into LispKit syntax and run it, and convert that back into CS and run it again; all three print the same output. Names that the translation introduces, such as loop variables, get fresh names that neither the program nor the core environment uses (`loop` is a macro of `(lispkit iterate)`).
- **Records and datatypes.** A CS record translates to three forms (`define-record-type`, the protocol-aware constructor and its registration) and a datatype to two; the conversion back to CS recognizes these groups and writes one `record` or `datatype` definition.
- **List patterns with a rest.** `(list p ... . rest)` matches any tail, like `::`, while CS's `[p, rest...]` only matches a list; the conversion to CS therefore writes `p :: rest`.

## Open questions

1. **`(lispkit datatype)`.** The three `match` bugs above are being fixed upstream in swift-lispkit (decided). CS does not depend on the fix.

Decided after the first milestone: runtime errors stay without CS source positions.
