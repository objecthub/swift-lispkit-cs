# Sheets in LispKit CS

LispKit CS is meant to be the formula and scripting language of spreadsheet applications.
This document explains how sheets are integrated into the language:

1. [The sheet model](#1-the-sheet-model): what a sheet is to CS, how named tables fit in,
   and how cells, ranges and sheets are identified.
2. [The evaluation model](#2-the-evaluation-model): how a host application evaluates its
   program and the formulas of its sheets, how it reacts to changes, and what it has to
   implement.
3. [Accessing sheets](#3-accessing-sheets): the syntax and the procedures that CS provides
   to read sheets, cells, ranges and tables.
4. [Formulas](#4-formulas): what formulas can do, the current sheet, pending cells,
   dependencies, and formulas in LispKit syntax.
5. [A guided tour](#5-a-guided-tour-the-store-dashboard): an example program that works
   on a sheet with two tables.

The design decisions behind this are recorded in [GrammarReview.md](GrammarReview.md)
(sections F5 and F12, and the decision log); the syntax is specified in
[Grammar.bnf](../Sources/LispKitCS/Grammar.bnf).

---

## 1. The sheet model

### Sheets belong to the host

CS does not store sheets. A spreadsheet application (the *host*) keeps its sheets in its
own model, with values, formulas and formats per cell, and CS reads from that model
through a small interface: the Swift class `CSSheet`, which the host subclasses (section
3 shows how). To CS code, a sheet is an opaque value with a name. It is not a collection
and cannot be iterated; ranges of it can.

A sheet is a sparse grid of cells:

- **Coordinates are zero-based.** Columns and rows are numbered from 0, like all positions
  in CS: `A1` is column 0, row 0, `Z` is column 25, `AA` is column 26, and the row
  labelled `10` is row 9. The labels that users write (`B3`) stay as they know them from
  spreadsheets; only the numbers in records, procedures and the Swift interface are
  zero-based. Columns have one to three letters, so the largest column is `ZZZ` (index
  18277); a host with smaller sheets rejects references beyond them when they are read.
- **Cells hold LispKit values**: numbers, strings, booleans, dates, lists, or any other
  value. A cell may also hold a *formula*, whose value is computed (sections 2 and 4).
- **Empty cells are void**, written `{}` in CS. `void?(v)` tests for it. Void displays as
  the empty string, so `"Total: " & A1` works for an empty `A1`, while `A1 + 1` is an
  error.
- **The used area** is the smallest rectangle that contains all non-empty cells. Whole
  columns (`B*`) and whole rows (`*3`) extend over it when they are iterated.
- **Sheets are read-only for CS.** CS code reads cells but never changes them: references
  are not assignment targets, and there is no procedure that sets a cell. The host
  changes cells by its own means, and never while CS code is being evaluated, so CS code
  always sees a consistent snapshot.

### Named tables

Many sheets contain tabular data: a header row with column names and rows of records
below it. A host can declare such data as a *named table* of a sheet, as Excel and
Numbers do. CS sees a named table as a *table*, i.e. a data frame of
`(lispkit data-frame)`:

- **A table is reached through its sheet**, by member access: `Data.Sales` is the table
  `Sales` of the sheet `Data`, and `self.Sales` the table of the current sheet. Tables are
  never variables, so user definitions cannot hide them and table names never collide
  with references.
- **Tables are values.** `Data.Sales.amount` is a column (a vector), `Data.Sales[0]` the
  first row (a list in column order), `for row in Data.Sales` iterates over rows, and all
  table procedures of `(lispkit cs)` and `(lispkit data-frame)` apply. Row 0 is the first
  data row: the header is not part of the data.
- **Columns are typed**, as data-frame columns are (`integer`, `double`, `string`, …);
  missing values are void, as are empty cells.
- **Tables are snapshots.** Reading a table returns an immutable data frame. The host may
  build it once and cache it until the table changes.
- **Any range can become a table.** `range->table(A1:D20)` turns a range whose first row
  holds the column names into a table, for data that was not declared as a table.

Where the data of a named table lives is up to the host:

- **A region of the sheet.** Most tables are rectangles of cells whose first row holds the
  column names. The sheet reports the region with `tableArea(named:)`, and CS reads the
  table from its cells as `range->table` does, so formulas in the region are computed
  first. Since the region is part of the grid, it follows changes to the grid: inserting
  a row inside it makes the table longer (see [Changing the sheet](#changing-the-sheet)).
- **Other data**, such as an imported file or a database query. The sheet returns the data
  frame with `table(named:)`.

### Identifiers

| What | Written | Value | Example |
|---|---|---|---|
| A cell | `A1`, `$B$3`, `Data.B3` | the cell's value | `B3 * 2` |
| A range | `A1:C9`, `Data.A1:C9` | a `cell-range` record | `sum(A1:C9)` |
| A whole column | `B*`, `B*:D*` | a `cell-range` record with rows `false` | `range-values(B*)` |
| A whole row | `*3`, `*1:*3` | a `cell-range` record with columns `false` | `[v for (_, v) in *3]` |
| A cell identifier | — | a `cell-id` record | yielded when iterating a range |
| A sheet | its name, `self` | the sheet object | `Data`, `` `Q1 Data` `` |
| A named table | `Data.Sales`, `self.Sales` | a table (data frame) | `Data.Sales.amount` |

- **Sheet names are variables.** The host binds the name of each sheet to the sheet in the
  environment of the formulas, so `Data.A1` is the member access `.A1` on the value of the
  variable `Data`. Sheet names therefore need no syntax of their own; a name that is not a
  plain identifier is written in backquotes, `` `Q1 Data`.A1 ``. The flip side is that a
  definition `Data := 5` in that environment hides the sheet.
- **`self`** is the *current sheet*: the sheet of the formula being evaluated (section 4).
  `self.A1` is the same as `A1`, and `self.Sales` is a table of the current sheet. `self`
  is a keyword and cannot be redefined. Wherever references are enabled, including
  programs evaluated with references, `self` cannot name a variable or a parameter;
  without references, it is an ordinary identifier.
- **`$` markers** (`$A$1`, `A$1`) mark absolute coordinates for copying formulas. They do
  not change what a reference reads.
- **Cell identifiers** (`cell-id` records) have the immutable fields `sheet`, `column` and
  `row`, so `id.row` works. The sheet field is always a sheet object, never `false`: an
  identifier stays valid when it is stored or passed to another sheet's formula.
- **Ranges** (`cell-range` records) have the immutable fields `sheet`, `column1`, `row1`,
  `column2` and `row2`. Their corners are normalized (`C3:A1` is `A1:C3`), and whole
  columns and rows have `false` for the missing coordinates.
- **Equality.** Two identifiers or two ranges are equal (`==`, and as map keys) when their
  sheets and coordinates are, so identifiers work as keys of maps.
- **Printing.** Identifiers and ranges print as references, `A1` and `A1:C3`, prefixed with
  the sheet name when the sheet is not the current sheet: `Data.A1`. A sheet prints as its
  name. A range evaluates to itself, so its printed form can be read back; a printed cell
  identifier, when read back, is a reference that yields the cell's value.

---

## 2. The evaluation model

### The pieces

A spreadsheet document that uses CS has three kinds of code and data:

- **Sheets**, with values, formulas and named tables. The host application keeps them in
  its own model.
- **A program**: CS code that belongs to the document (or to the application) and defines
  what the formulas need: spreadsheet functions such as `sum`, functions of the domain
  such as `revenue()`, constants, and helper values.
- **Formulas**: CS expressions in cells, which call the program's functions and read
  cells, ranges and tables.

The host connects them through a few LispKit and CS objects:

```
LispKit context                  Context, bootstrapped; one per document or shared
└── CS context                   CSContext.shared(in:), one per LispKit context
    └── document environment     cs.makeEnvironment(importing:)
        ├── libraries            (lispkit cs), (lispkit base), (lispkit date-time), …
        ├── sheets               Store, Data, …        bound by the host
        ├── the program          sum, revenue, …       defined by evaluating the program
        └── compiled formulas    refer to all of the above by name
```

The document environment is the hub. The program is evaluated in it, the sheets are bound
in it, and the formulas are compiled for it. Whatever the program defines, the formulas
can call, and the sheets the host binds can be read by both.

### The life cycle

A host goes through five phases. Phases 1 to 3 happen when a document is opened; phases 4
and 5 repeat while the user works with it.

**Phase 1: set up.**

1. Create a LispKit context and bootstrap it with `context.bootstrap()`. Without
   bootstrapping, `try`/`catch` does not catch errors raised by primitives such as `1 / 0`.
   Keep the context alive as long as the document: the CS context refers to it with
   `unowned`.
2. Get the CS context with `CSContext.shared(in: context)`.
3. Create the document environment with `cs.makeEnvironment(importing:)`. It imports
   `(lispkit cs)` and the given libraries, by default `(lispkit base)` and
   `(lispkit date-time)`; the libraries decide which procedures the program and the
   formulas can call by name. A host with a single document may use `cs.environment`,
   LispKit's interaction environment, instead.
4. Create a `CSSheet` object for each sheet and bind it in the environment with
   `cs.bind(sheet: sheet, in: env)`.

**Phase 2: evaluate the program.**

```swift
try cs.eval(program: source, options: .formula, in: env)
```

- **References.** The options `.formula` enable references in the program, so its
  functions can use `A1`, `B2:B9` and `self`. With `.program`, these are ordinary
  identifiers; the program can still reach sheets through their names and procedures
  (`cell-ref(Data, 0, 0)`, `current-sheet()`), but `Data.A1` then means the table `A1` of
  `Data`.
- **What a program does.** Typically, the program only defines functions and values. It
  may also compute things from the sheets, e.g. check the data. Such top-level code runs
  outside of any formula: `self` and references without a sheet refer to
  `cs.defaultSheet`, and are errors if the host has not set one. Pending formula cells
  that it reads are computed right away (phase 4), which only works for formulas whose
  functions are already defined.
- **No dependencies.** Reads of top-level code are not recorded, so values that the
  program computes from the sheets are not updated when cells change. Values that depend
  on cells belong into formulas.
- **Errors.** A syntax error stops the program before any of it runs. A runtime error
  stops it at the failing top-level item, after the items before it have been evaluated.
  In both cases, `eval` throws; `cs.printableDescription(of:)` formats the error with its
  position or call trace. Output of `display` and similar procedures goes to the
  delegate of the LispKit context.

**Phase 3: compile the formulas.**

```swift
let formula = try cs.makeFormula("sum(B2:B9) / Data.A1", in: env)
```

The source is the formula without its `=`. A formula in LispKit syntax, entered with `#=`
([section 4](#formulas-in-lispkit-syntax)), is compiled with `.lispkitFormula` options:

```swift
let formula = try cs.makeFormula("(/ (sum (range-values B2:B9)) Data.A1)",
                                 options: .lispkitFormula, in: env)
```

A syntax error is thrown; the host stores it as the error of the cell. A compiled formula belongs to its environment: it refers to the
environment's bindings, not to their values when it was compiled. So formulas compiled
before the program was evaluated see its definitions, and formulas see a program that is
evaluated again in the same environment, but a formula must be compiled again for a new
environment. Formulas are translated once and compiled into LispKit code on their first
evaluation; a host may also compile them lazily, when a cell is first evaluated.

**Phase 4: evaluate the formulas.**

```swift
let result = cs.evaluate(formula, sheet: sales, column: 2, row: 9)   // the formula of C10
result.value          // the value, or nil if the evaluation failed
result.error          // the error, or nil; evaluate never throws
result.dependencies   // what the evaluation read: [Sales.B2:B9, Data.A1]
```

`evaluate` evaluates the formula with its sheet as the current sheet and passes the result
to the sheet's `computed(_:column:row:)`, where the host stores the value or the error
together with the dependencies. The host shows the value, or the error, in the cell.

The host does not need to evaluate its formulas in any particular order. A formula cell
that has no stored result is *pending*: when another formula reads it, CS evaluates it
first, within the same evaluation, and reports its result with `computed` as well (see
[pending cells](#pending-cells)). So a host can evaluate lazily, only the cells that are
visible or exported, or eagerly, all pending cells after each change; both give the same
results. A host that evaluates formulas outside of cells, e.g. a formula typed into a
search field, calls `evaluate` without `column` and `row`.

**Phase 5: react to changes.** The host keeps the stored results consistent with the
sheets and the program:

- **A cell is edited.** The host stores the new content, compiles a new formula, and
  clears the stored results of all formulas whose dependencies include the cell. Clearing
  is transitive: the formulas that depend on a cleared formula's cell are cleared too.
  Cleared formulas are pending again and are recomputed when they are next read. A
  dependency on a range includes all cells of the range; ranges of whole columns and rows
  include every cell of the column or row, also beyond the used area
  (`CSDependency.includes(sheet:column:row:)` tests this).
- **A named table changes.** The host clears the formulas that depend on the table
  (`.table(sheet, name:)`), and transitively those that depend on them.
- **The program changes.** Definitions are not dependencies, so no formula knows which
  functions it called. The host evaluates the program again and clears the results of all
  formulas. Evaluating a changed program in the same environment keeps the definitions
  that the new version no longer has, since LispKit cannot remove bindings: formulas that
  call a removed function keep working. For a clean state, the host creates a new
  environment (phase 1, steps 3 and 4), evaluates the program in it, and compiles all
  formulas again.
- **Sheets are added, renamed or removed.** A new sheet is bound with `bind(sheet:in:)`.
  A renamed sheet is bound under its new name, but its old name keeps referring to it, and
  formulas that mention the old name must be rewritten (`CSFormula.references` gives the
  sheet names of references such as `Old.A1`, but not of tables such as `Old.Sales`). A
  removed sheet stays bound. As for program changes, a new environment gives a clean
  state.
- **Volatile formulas.** Formulas that read the clock, random numbers, files or the
  network have no dependencies for that; the host recomputes them when it sees fit, e.g.
  on every recalculation.

### What is tracked

| Tracked as dependencies | Not tracked |
|---|---|
| Cells read with `cell-ref`, by the formula or by the functions it calls | The program's definitions and global variables |
| Ranges created with `range-ref`, iterated, or converted with `range-values` and `range->table` | Values computed by the program's top-level code |
| Named tables read with `table-ref` | Reads outside of formula evaluations, e.g. by the program or the REPL |
| Dependencies of failed evaluations | External state: time, random numbers, files |

### Control and threads

- **Synchronous evaluation.** `eval` and `evaluate` return when the evaluation has ended.
  A LispKit context evaluates one piece of code at a time, so a host calls them from one
  thread at a time, e.g. from the document's serial queue, never concurrently.
- **No re-entry.** While CS code is evaluated, CS calls the hooks of the sheets
  (`cell(column:row:)`, `usedArea`, `table(named:)`, `computed`). The hooks must not
  evaluate code: `evaluate` returns an error and `eval` throws if LispKit is already
  evaluating code. Returning `.pending(formula)` is how a sheet asks CS to compute a cell.
- **A stable snapshot.** The hooks must not change cells, and the host must not change
  cells from another thread while code is evaluated: all reads of an evaluation must see
  the same state.
- **Aborting.** A formula that takes too long can be stopped with
  `context.evaluator.abort()`, from another thread, e.g. by a cancel button or a timer.
  `evaluate` then returns the error `abortion`. Pending cells that were computed before the
  abort keep their results; the aborted cells stay pending.
- **`exit`.** A formula that calls `exit` fails with the error `formula … called exit`.
- **Shared values.** The value of a cell is a LispKit value that every reader of the cell
  shares. Formulas and functions should not modify values that they read from cells, such
  as vectors and maps, since that would change stored results behind the host's back.

### Requirements for hosts

The LispKit context:

1. Bootstrap the context and keep it alive as long as its CS context is used.
2. Evaluate code from one thread at a time.

Each `CSSheet` subclass:

3. `name` is the name the sheet is bound to; names are unique within an environment.
4. `cell(column:row:)` returns `.value(v)` for values and for formula results that are up
   to date, `.value(.void)` for empty cells, and `.pending(formula)` for formulas without
   an up-to-date result. It throws stored errors of formulas, including syntax errors, and
   errors for coordinates beyond the sheet. It never returns an outdated result: CS
   detects circular references only if the cells on a cycle are pending.
5. `usedArea` agrees with `cell(column:row:)`: it is the smallest area that contains all
   non-empty cells, and nil for an empty sheet.
6. `tableArea(named:)` returns the area of each named table that is a region of the sheet,
   with the header in its first row. `table(named:)` returns a data frame for each other
   named table, the same snapshot as long as the table does not change, and nil for
   unknown names. Each name is answered by at most one of the two.
7. `computed(_:column:row:)` stores the value or the error and the dependencies of a
   computed formula. It is called for every formula that CS computes: in phase 4, but also
   for pending cells read by other formulas and by the program, and for failed
   evaluations. It is not called when an evaluation is aborted.
8. No hook evaluates code, changes cells, or blocks for a long time.

Evaluation:

9. Bind every sheet in the environment of the program and the formulas.
10. Evaluate the program with `.formula` options if it uses references, and before the
    formulas are evaluated; if formulas were evaluated before, clear their results.
11. Show the stored error of a failed formula in its cell; never assume that `evaluate`
    succeeds.
12. Compile formulas entered with `#=` in LispKit syntax (`.lispkitFormula`), and show
    the values of formulas in the syntax of the formula (`formula.syntax`), e.g. with
    `cs.display(_:syntax:)`: `#t` and `(1 2)` for `#=` formulas, `true` and `[1, 2]` for
    `=` formulas.

Changes:

13. After an edit, clear the results of the formulas that depend on the changed cells or
    tables, transitively, before the next evaluation.
14. After a change of the program, evaluate it again and clear all formula results, or
    start over with a new environment.
15. Recompute volatile formulas when appropriate.

### Implementing a sheet

A host implements each sheet as a subclass of `CSSheet`:

```swift
final class AppSheet: CSSheet {
  let model: AppSheetModel          // the application's own sheet model

  override var name: String { self.model.name }

  // .value(v) for a value (.void if empty), .pending(formula) for a formula without an
  // up-to-date result; throws stored errors and errors for invalid coordinates
  override func cell(column: Int, row: Int) throws -> CSCell { … }

  // the smallest area containing all non-empty cells, or nil
  override var usedArea: CSArea? { … }

  // the area of a named table that is a region of the sheet, header row first, or nil
  override func tableArea(named name: String) -> CSArea? { … }

  // a named table that is not a region, as a TabularData data frame, or nil
  override func table(named name: String) throws -> DataFrame? { … }

  // stores the value or error, and the dependencies, of a computed formula
  override func computed(_ result: CSFormulaResult, column: Int, row: Int) { … }
}
```

### The reference implementation

`CSWorkbook` and `CSGridSheet` in LispKitCS implement this model in memory. They are used
by the tests, the examples and the REPL, and serve as a starting point for hosts:

| Phase | `CSWorkbook` and `CSGridSheet` |
|---|---|
| 1 | `CSWorkbook(cs:env:)` uses a given environment; `addSheet(named:)` creates and binds a sheet; `addSheet(contentsOf:)` reads it from a CSV file, with fields starting with `=` as formulas and fields starting with `#=` as formulas in LispKit syntax, and attaches files `Name.Table.csv` next to `Name.csv` as named tables; `csv` writes a sheet back as CSV text |
| 2 | left to the host: `cs.eval(program:options:in:)` with the workbook's `env` |
| 3 | `set(formula:syntax:column:row:)` and `set(_:to:)` compile a formula when it is entered; `set(input:column:row:)` takes what a user types: `=…` and `#=…` are formulas, `'…` is text (`'123` is the string "123"), numbers and booleans are values, and anything else is a string; `input(column:row:)` returns that text for a formula bar |
| 4 | `result(column:row:)` returns the stored result, or evaluates a pending formula; `text(column:row:)` returns what the cell shows, in the syntax of its formula; `recalculate()` evaluates all pending formulas; `computed` stores results with their dependencies |
| 5 | `set(…)` and `set(table:named:)` clear the dependent results transitively, across the sheets of the workbook; `invalidateFormulas()` clears all results after a program change |
| Tables | `defineTable(named:area:)` declares a region of the sheet as a named table; `set(table:named:)` attaches a data frame |
| Changes | `insertRows`, `deleteRows`, `insertColumns` and `deleteColumns` move cells and adjust references and tables; `copy(_:)`, `paste(_:column:row:)` and `fill(_:direction:)` copy cells with their formulas (see [Changing the sheet](#changing-the-sheet)) |

---

## 3. Accessing sheets

### References

References are part of the syntax only when they are enabled: formulas always have them,
programs only when the host asks for them (`CSOptions.formula`), and the REPL with
`--references` or `--sheet`. Otherwise `A1` and `B*` are ordinary identifiers. References
are always uppercase; `a1` is an identifier.

Every reference translates into a call of a prelude procedure; `false` stands for the
current sheet, and the last arguments are the `$` markers:

| Syntax | Translation |
|---|---|
| `A1`, `$B$3` | `(cell-ref #f 0 0 #f #f)`, `(cell-ref #f 1 2 #t #t)` |
| `A1:C9` | `(range-ref #f 0 0 2 8 #f #f #f #f)` |
| `B*`, `*3` | `(range-ref #f 1 #f 1 #f #f #f #f #f)`, `(range-ref #f #f 2 #f 2 #f #f #f #f)` |
| `Data.B2` | `(cell-ref Data 1 1 #f #f)` |
| `self` | `(current-sheet)` |
| `Data.Sales` | `(member-ref Data 'Sales)`, which calls `(table-ref Data 'Sales)` |

Because references are ordinary procedure calls, every feature is also available from
Scheme code (see below), and functions in a program can read cells like formulas do.

### Reading cells

A cell reference evaluates to the value of the cell: void if it is empty, and the computed
value if it holds a formula. Reading a cell can fail: when the host rejects the
coordinates, or when the cell's formula failed. The error is raised where the cell is
read, so `try` handles it:

```
B2 * C2                          the product of two cells
if void?(C4) then 0 else C4      an empty cell as 0
try D1 + 1 catch e => 0          an error of D1 (or an empty D1) as 0
"Total: " & E9                   void displays as ""
```

### Ranges

A range reference does not read any cells; it evaluates to a `cell-range` record that
describes the cells. Reading happens when the range is used:

- **Iteration** yields cell objects, pairs `(id . value)`, in row-major order (`A1, B1, C1,
  A2, …` for `A1:C3`). Empty cells are included with a void value, so
  `for (id, v) in A1:C3 do …` visits all nine cells.
- **`range-values(r)`** returns the values of the non-empty cells, in row-major order. This
  is what spreadsheet functions need: `sum` is one line on top of it (section 4).
- **`range->table(r)`** returns a table whose column names are the first row of the range.
- **Whole columns and rows** extend over the sheet's used area; on an empty sheet, they
  contain no cells.

### Procedures

All of these are exported by `(lispkit cs)`. A `sheet` argument of `false` means the
current sheet; coordinates are zero-based exact integers.

| Procedure | Description |
|---|---|
| `cell-ref(sheet, column, row [, column-abs, row-abs])` | The value of a cell |
| `cell-ref(id)` | The value of the cell with identifier `id` |
| `range-ref(sheet, column1, row1, column2, row2, …)` | A range; what range references translate to |
| `cell-id(sheet, column, row)`, `cell-id?(x)` | Creates and tests cell identifiers |
| `cell-id-sheet(id)`, `cell-id-column(id)`, `cell-id-row(id)` | The fields of an identifier (also `id.sheet` etc.) |
| `cell-range(sheet, column1, row1, column2, row2)`, `cell-range?(x)` | Creates and tests ranges; `false` coordinates for whole columns or rows |
| `cell-range-sheet(r)`, `cell-range-column1(r)`, … `cell-range-row2(r)` | The fields of a range (also `r.column1` etc.) |
| `range-values(r)` | The values of the non-empty cells of `r` |
| `range->table(r)` | The range as a table; its first row holds the column names |
| `table-ref(sheet, name)` | The named table `name` (a symbol or string) of `sheet` |
| `current-sheet()` | The current sheet (`self`); an error if there is none |
| `sheet?(x)`, `sheet-name(sheet)` | Tests for sheets; the name of a sheet |
| `formula?(x)` | Tests for compiled formulas of the host |
| `cell-name(id)`, `range-name(r)` | Names without sheet: `"B3"`, `"A1:C3"`, `"B*"`, `"*1:*3"` |
| `name->cell-id(sheet, name)`, `name->cell-range(sheet, name)` | Parse names; `$` markers are accepted, lowercase and malformed names are errors |

The name procedures let programs work with labels instead of raw coordinates:

```
name->cell-id(self, "B3")              B3
cell-name(cell-id(self, 27, 99))       "AB100"
range-name(name->cell-range(self, "C3:A1"))   "A1:C3"
```

### From Scheme

Sheets, identifiers and ranges are ordinary LispKit values, so Scheme code can use them
with the same procedures:

```scheme
(cell-ref Data 1 1)                                         ; the value of Data.B2
(range-values (range-ref Data 1 1 1 9 #f #f #f #f))         ; Data.B2:B10
(cell-name (cell-id Data 1 2))                              ; "B3"
(table-ref Data 'Sales)                                     ; Data.Sales
(data-frame-column-names (range->table (cell-range Data 0 0 3 19)))
```

---

## 4. Formulas

### What a formula is

A formula is a CS expression stored in a cell, written without the `=` that users type
before it. References are always enabled in formulas. A formula is evaluated in an
environment that the host chooses, usually one per document, and that environment is the
link between formulas and programs: a program evaluated in the same environment defines
functions, and formulas call them by name.

```
=sum(B2:B9) / Data.A1            calls `sum`, defined by a program or the host
=if A1 > 0 then B1 else C1       reads A1, then B1 or C1
=revenue()                       a function that reads the tables of the current sheet
```

### The current sheet

`self`, and every reference without a sheet, refers to the *current sheet*. During the
evaluation of a formula, the current sheet is the sheet of that formula, and it stays so
in every function that the formula calls. This is what makes functions in programs
reusable: a function `revenue() := … self.Orders …` defined once reads the `Orders` table
of whichever sheet's formula calls it.

Outside of formulas, there is a current sheet only if the host sets one
(`CSContext.defaultSheet`); the REPL makes the first sheet loaded with `--sheet` the
current sheet. Without one, `self` and references without a sheet are errors.

### Pending cells

The host compiles and evaluates formulas as described in [section 2](#2-the-evaluation-model).
When a formula reads a formula cell whose value is not known yet, the sheet returns that
cell as *pending*, and CS evaluates its formula right away, within the evaluation that
reads it:

1. The pending formula is evaluated with its own sheet as the current sheet and its own
   list of dependencies.
2. Its result is reported to its sheet with `computed`, so the host can store it.
3. Its value is returned to the formula that read the cell, or its error is raised there,
   where `try` can catch it. If a cell holds `=1 / 0`, then `=try D1 catch e => -1` is
   `-1`.

A formula that reaches its own cell again, directly or through other pending cells, fails
with an error such as `circular reference: A1 → B1 → C1 → A1`, and so does every formula
on the cycle.

### Dependencies

To recompute formulas when their inputs change, a host needs to know what each formula
read. CS records this while the formula is evaluated, in the order in which things are
first read:

- `cell-ref` records the cell (also for `cell-ref(id)`),
- `range-ref` records the whole range, even if the range is never iterated, and so do
  iteration, `range-values` and `range->table`,
- `table-ref` records the table, and for a table that is a region of the sheet also its
  range, since the table is read from its cells.

Dependencies follow the path that the evaluation takes. `=if A1 > 0 then B1 else C1`
depends on `A1` and `B1`, or on `A1` and `C1`. They include reads in the functions that
a formula calls: if a function reads `B5`, every formula that calls it depends on `B5`.
They are also recorded when the evaluation fails, so that a formula that failed on an
empty cell is recomputed once the cell is filled. Whole columns and rows depend on the
whole column or row, not only on its current used area.

What dependencies cannot capture is the program: **definitions are not dependencies.** If
a formula calls `revenue()` before a program defines it, the formula fails, and a host
that stores results keeps the failure until it recomputes the formula. This is why the
program is evaluated before the formulas, and why all formula results are cleared when
the program changes (phase 5 in [section 2](#2-the-evaluation-model)).

### Copying formulas

`CSFormula.references` lists the references of a formula with their `$` markers, their
positions in the source and the sheet name they are qualified with. `relocated(columns:
rows:)` returns the source of the formula moved by an offset, as when a formula is copied
to another cell; coordinates marked with `$` stay:

```swift
let formula = try cs.makeFormula("A1 + $B$2 + Data.C$3")
try formula.relocated(columns: 1, rows: 2)    // "B3 + $B$2 + Data.D$3"
try formula.relocated(columns: 0, rows: -1)   // "#REF + $B$2 + Data.C$3"
```

A reference that would move off the sheet, above row 1, left of column A or beyond `ZZZ`,
becomes the *invalid reference* `#REF`. `relocated` throws only for formulas that are not
`relocatable`.

### Invalid references

`#REF` is a reference to cells that do not exist (any more). It appears when a formula is
copied so that a reference leaves the sheet, and when the cells that a reference points
to are deleted. It can be qualified like any reference, `Data.#REF`, and is written
`|#REF|` and `|Data.#REF|` in LispKit syntax, where `#` cannot start a symbol.

A formula containing `#REF` compiles, and evaluating the reference raises the error
"invalid reference #REF: the referenced cells were deleted or lie off the sheet". The
formula is otherwise intact, so the user can see what it computed and fix the reference.
Editors mark `#REF` with a warning.

### Changing the sheet

When a host inserts or deletes rows or columns, the cells below or to the right move, and
the references to them must follow, in every formula of every sheet that refers to the
changed sheet. `CSSheetChange` describes such a change:

```swift
let change = CSSheetChange.insertRows(at: 4, count: 2)   // two rows above row 5
```

Its cases are `insertRows`, `deleteRows`, `insertColumns` and `deleteColumns`, each with
the zero-based index of the first row or column and a count. CS adjusts references,
areas and formulas for it:

- **`CSReference.adjusted(for:)`** returns the reference after the change. References to
  cells after the insertion point move; `$` markers make no difference, since the cells
  themselves move. A range grows when rows are inserted inside it and shrinks when some
  of its rows are deleted. A reference whose cells are all deleted becomes `#REF`. Whole
  columns are unaffected by row changes, and whole rows by column changes.
- **`CSArea.adjusted(for:)`** does the same for an area, and returns nil if the whole area
  is deleted.
- **`CSFormula.adjusted(for:sheet:formulaSheet:)`** returns the new source of a formula,
  or nil if the formula has no reference to the changed sheet. `sheet` is the name of the
  changed sheet and `formulaSheet` the name of the sheet the formula belongs to, so that
  unqualified references are adjusted only in formulas of the changed sheet, and
  `Data.B3` only where `Data` is the changed sheet.

```swift
let formula = try cs.makeFormula("sum(B2:B9) + Data.B4 + B12")
try formula.adjusted(for: .deleteRows(at: 3, count: 2), sheet: "Data", formulaSheet: "Data")
// "sum(B2:B7) + Data.#REF + B10"
```

**Formulas are adjusted, programs are not.** References in functions of the program, such
as a function that reads `B5`, keep pointing at the same coordinates, as macro code does
in other spreadsheet applications. Programs that read cells that may move are better
written with named tables, or with values passed in from formulas.

The host applies a change to its own model:

1. Move the cells.
2. Adjust the areas of named tables that are regions; a table whose header row is
   deleted is removed.
3. Replace each formula for which `adjusted(for:sheet:formulaSheet:)` returns a new source,
   in all sheets, and compile it again.
4. Clear all formula results, since the positions of everything have changed.

**Copying cells.** Copying formulas to other cells uses `relocated(columns:rows:)` with
the offset between the original cell and the target. *Fill down* copies the first row of
a selection into the other rows, *fill right* the first column into the other columns,
both relocating formulas.

`CSGridSheet` implements all of this:

```swift
try sheet.insertRows(at: 4, count: 2)     // also deleteRows, insertColumns, deleteColumns
let clip = sheet.copy(CSArea(columns: 0...1, rows: 2...5))
sheet.paste(clip, column: 3, row: 2)      // relocates formulas by 3 columns
sheet.fill(CSArea(columns: 2...2, rows: 1...9), direction: .down)
```

`CSCellClip` is what `copy` returns: the inputs of the cells as a user would type them,
with the position they were copied from. It is `Codable` for a private pasteboard type,
and `tsv` and `init(tsv:)` convert it to and from tab-separated text for other
applications; pasting text without an origin does not relocate its formulas.

### Formulas in LispKit syntax

A formula entered with `#=` instead of `=` is written in plain LispKit syntax: it is one
s-expression, read by LispKit's own reader and evaluated in the same environment as the
formulas in CS syntax.

```
#=(* B10 (+ 1 B4))
#=(apply + (range-values B2:B9))
#=(if (void? Data.C4) 0 Data.C4)
#=(table-size (table-ref (current-sheet) 'Orders))
#=(/ (revenue) B8)
```

LispKit's reader reads every reference as a single symbol, e.g. `A1`, `$B$3`, `A1:C9`,
`B*`, `*1:*3` and `Data.A1:C9`. In a formula in LispKit syntax, these *reference symbols*
mean the same as the references of CS: each is replaced with the call that a CS reference
translates to, so `B4` reads a cell and `B2:B9` is a range.

- **Sheets.** The part of a reference symbol before its last `.` is a variable holding a
  sheet: `Data.A1` reads cell A1 of `Data`. `self.A1` refers to the current sheet. For a
  sheet whose name is not a plain identifier, the whole symbol is written within bars:
  `|Q1 Data.A1|`.
- **The current sheet** is `(current-sheet)`; `self` alone is an ordinary symbol in
  LispKit syntax, since Scheme code commonly uses it as a variable.
- **Invalid references** are written `|#REF|`, or `|Data.#REF|` when qualified.
- **Tables** are read with `table-ref`: `(table-ref Data 'Sales)`, or
  `(table-ref (current-sheet) 'Sales)` for a table of the current sheet. There is no
  member syntax in LispKit, so `Data.Sales` is just a variable.
- **Quotation.** Within quoted data, reference symbols stay symbols: `'A1` is the symbol
  `A1`, and so is `A1` in `` `(A1 ,A2) ``, while `,A2` reads cell A2. Vector literals are
  quoted, too.
- **Variables.** As in CS, a reference symbol always reads a cell, even where it is bound:
  `(let ((A1 5)) A1)` reads cell A1. Variables are named so that they do not look like
  references.
- **One expression.** A formula consists of exactly one expression; `(begin …)` combines
  several.

Everything else is shared with formulas in CS syntax:

- the environment, so a `#=` formula calls the functions of the program, whichever
  syntax they are written in, and CS formulas call functions defined in LispKit syntax;
- cells, so formulas of either syntax read each other's cells;
- dependencies, pending cells, circular references and errors;
- copying: `references` and `relocated(columns:rows:)` work on formulas in LispKit syntax,
  except for references written with escapes such as `|A\x31;|`, which `relocatable`
  reports.

The only visible difference is how values are written: a host shows the value of a `#=`
formula in LispKit's syntax, so `#=(list #t "x")` shows `(#t x)`, while `=[true, "x"]`
shows `[true, "x"]`. A host knows the syntax of a formula from `CSFormula.syntax`, and
`CSFormula.input` returns the formula as the user entered it, with `=` or `#=`.

Programs can be written in LispKit syntax, too: `cs.eval(program:options:in:)` with
options `CSOptions(syntax: .lispkit, referencesEnabled: true)` evaluates a sequence of
s-expressions with the same reference symbols.

---

## 5. A guided tour: the store dashboard

The example [Store.lcs](../Examples/Store.lcs) works on a small store dashboard. The sheet
`Store` holds settings and formulas, and its two named tables hold the products and the
orders. The data are three CSV files:

[Store.csv](../Examples/Store.csv), the sheet:

| | A | B |
|---|---|---|
| 1 | Store dashboard | |
| 2 | | |
| 3 | Setting | Value |
| 4 | Tax rate | 0.08 |
| 5 | Bulk order | 10 |
| 6 | | |
| 7 | Metric | Value |
| 8 | Orders | `=table-size(self.Orders)` |
| 9 | Units sold | `=sum(self.Orders.quantity)` |
| 10 | Revenue | `=revenue()` |
| 11 | Revenue with tax | `=B10 * (1 + B4)` |
| 12 | Bulk orders | `=bulk-orders()` |
| 13 | Best seller | `=best-seller()` |
| 14 | Average order | `#=(/ (revenue) B8)` |

[Store.Products.csv](../Examples/Store.Products.csv), the table `Products`:

| sku | name | category | price |
|---|---|---|---|
| P1 | Desk lamp | Lighting | 39.5 |
| P2 | Floor lamp | Lighting | 89 |
| P3 | Desk | Furniture | 249 |
| P4 | Chair | Furniture | 119 |
| P5 | Notebook | Paper | 4.5 |

[Store.Orders.csv](../Examples/Store.Orders.csv), the table `Orders`; the quantity of order
1005 is missing:

| order | sku | quantity | region |
|---|---|---|---|
| 1001 | P1 | 2 | North |
| 1002 | P3 | 1 | South |
| 1003 | P5 | 20 | North |
| 1004 | P4 | 4 | East |
| 1005 | P2 | | South |
| 1006 | P5 | 15 | East |
| 1007 | P1 | 3 | South |
| 1008 | P3 | 2 | North |

The formulas in column B call `sum`, `revenue`, `bulk-orders` and `best-seller`, which the
sheet does not define: the program does. The formula of B14 is written in LispKit syntax. Run it with the sheet loaded, which also loads
the two tables and makes `Store` the current sheet:

```bash
lispkit-cs --sheet Examples/Store.csv Examples/Store.lcs
```

Here the REPL is the host, and it goes through the phases of
[section 2](#2-the-evaluation-model): it sets up a workbook, reads `Store.csv` with its
tables, compiles the formulas and binds `Store` (phases 1 and 3), and evaluates the
program with references enabled (phase 2). It never evaluates the formulas itself: the
program reads them in step 6, which computes them as pending cells (phase 4). An
application would do the same in Swift:

```swift
let book = try CSWorkbook(cs: cs, env: env)
let store = try book.addSheet(contentsOf: URL(fileURLWithPath: "Examples/Store.csv"))
cs.defaultSheet = store
try cs.eval(program: source, options: .formula, in: env)
let revenue = store.result(column: 1, row: 9)     // B10, if the program has not read it
```

### Step 1: spreadsheet functions

```
numbers(xs) := [x for x in (if cell-range?(xs) then range-values(xs) else xs) if !void?(x)]
sum(xs) := { s := 0; for x in numbers(xs) do s = s + x; s }
```

Spreadsheet functions are ordinary CS functions. `sum` accepts a range, whose non-empty
values it adds, or any collection, such as the column `self.Orders.quantity`, a vector in
which the missing quantity is void. Both are handled by `numbers`, which skips void.

### Step 2: functions for the formulas

```
prices() := [p[0]: p[3] for p in self.Products]
names() := [p[0]: p[1] for p in self.Products]

line-total(order, prices) := match order {
  case [_, sku, quantity, _]: if void?(quantity) then 0 else quantity * prices[sku]
}

revenue() := { ps := prices(); sum([line-total(o, ps) for o in self.Orders]) }

bulk-orders() := length([o for o in self.Orders if !void?(o[2]) && o[2] >= B5])
```

These functions read the tables through `self`, so they work for the sheet of whichever
formula calls them. Iterating over a table yields its rows as lists in column order, which
`match` takes apart. `prices()` *joins* the tables: it maps each product's `sku` to its
price, so that `line-total` can look up the price of an order's product. `bulk-orders`
reads the setting `B5`, the minimum quantity of a bulk order, from the current sheet.

`best-seller()` (not shown) adds up the units per product in a map and returns the name of
the product with the most units.

### Step 3: the sheet and its settings

```
show("Current sheet", self)
show("Title", A1)
show("Tax rate", B4)
show("Same cell", Store.B4 == B4)
show("Settings", range->table(A3:B5))
```

```
Current sheet: Store
Title: "Store dashboard"
Tax rate: 0.08
Same cell: true
Settings: #table[Setting, Value; "Tax rate", 0.08; "Bulk order", 10.0]
```

The program runs with `Store` as its current sheet, so `B4` and `Store.B4` are the same
cell. `range->table` turns the settings into a table: the first row of the range gives the
column names, and the values of the column `Value` become doubles, since a table column
has a single type.

### Step 4: the tables

```
show("Product columns", table-columns(self.Products))
show("Number of orders", table-size(self.Orders))
show("First order", self.Orders[0])
show("Quantities", self.Orders.quantity)
show("Regions", self.Orders.region)
```

```
Product columns: ["sku", "name", "category", "price"]
Number of orders: 8
First order: [1001, "P1", 2, "North"]
Quantities: #[2, 1, 20, 4, {}, 15, 3, 2]
Regions: #["North", "South", "North", "East", "South", "East", "South", "North"]
```

`self.Orders` is the table `Orders` of the current sheet. Rows are lists, columns are
vectors, and the missing quantity of order 1005 is void.

### Step 5: joining the tables

```
ps := prices()
totals := table-with-column(self.Orders, "total", [line-total(o, ps) for o in self.Orders])
show("Largest orders", table-select(table-sort(totals, "total" :: 'descending),
                                    ["order", "sku", "total"]))
```

```
Largest orders: #table[order, sku, total; 1008, "P3", 498.0; 1004, "P4", 476.0; 1002, "P3", 249.0; 1007, "P1", 118.5; 1003, "P5", 90.0; 1001, "P1", 79.0; 1006, "P5", 67.5; 1005, "P2", 0.0]
```

Tables are immutable values: `table-with-column` returns a new table with the column
`total`, computed from both tables. Sorting and selecting columns again return new tables;
the table of the sheet is unchanged.

### Step 6: reading the formulas

```
for (id, label) in A8:A14 do {
  display(cell-name(id) & " " & label & ": ")
  cs-write(cell-ref(cell-id(self, 1, id.row)))
  newline()
}
```

```
A8 Orders: 8
A9 Units sold: 47
A10 Revenue: 1578.0
A11 Revenue with tax: 1704.24
A12 Bulk orders: 2
A13 Best seller: "Notebook"
A14 Average order: 197.25
```

Iterating over the range `A8:A14` yields an identifier and a value for each label;
`cell-id(self, 1, id.row)` is the identifier of the cell next to it in column B, and
`cell-ref` reads it. The cells in column B hold formulas, which nothing has computed yet,
so each one is pending when it is read and is evaluated right then. That is where the
formulas and the program meet: `=revenue()` calls the function defined in step 2, which
reads both tables of `Store`, the sheet of the formula. `=B10 * (1 + B4)` reads `B10`, which
has already been computed and stored by the host. `#=(/ (revenue) B8)` is written in
LispKit syntax and calls the same function. Because the program defined its functions
before it read the formulas, all of them succeed.

Behind the scenes, CS reports to the host what each formula read:

| Cell | Formula | Dependencies |
|---|---|---|
| B8 | `=table-size(self.Orders)` | `Store.Orders` |
| B10 | `=revenue()` | `Store.Products`, `Store.Orders` |
| B11 | `=B10 * (1 + B4)` | `Store.B10`, `Store.B4` |
| B12 | `=bulk-orders()` | `Store.Orders`, `Store.B5` |
| B14 | `#=(/ (revenue) B8)` | `Store.Products`, `Store.Orders`, `Store.B8` |

The dependencies of `B10` and `B12` come from the functions that the formulas call: `B12`
depends on the setting `B5` although its formula does not mention it. When the user sets
`B5` to 3, the host clears the result of `B12`, and the next read computes 4 bulk orders.
When the user changes the tax rate in `B4`, only `B11` is recomputed. The test
`CSSheetTests.storeTour` checks these dependencies.

### Step 7: a derived table

```
categories := [p[0]: p[2] for p in self.Products]
per-category := [:]
for o in self.Orders do {
  category := categories[o[1]]
  per-category[category] = multi-ref(per-category, category, 0) + line-total(o, ps)
}
by-category := #table[category, revenue: double; [c, r] for (c, r) in per-category]
show("Revenue per category", table-sort(by-category, "revenue" :: 'descending))
```

```
Revenue per category: #table[category, revenue; "Furniture", 1223.0; "Lighting", 197.5; "Paper", 157.5]
```

Grouping uses a map from categories to revenues, found through the `Products` table. A
table literal with a comprehension turns the map into a new table, which can be sorted
like the tables of the sheet.

### Step 8: errors

```
show("Returns", try self.Returns catch e => error-object-message(e))
show("Empty cell", try A2 + 1 catch e => "error")
```

```
Returns: "sheet \"Store\" has no table \"Returns\""
Empty cell: "error"
```

A table that the sheet does not have is an error, and so is arithmetic on an empty cell.
Both are ordinary runtime errors that `try` catches. In a formula, an uncaught error
becomes the result of the formula, which the host shows in the cell; formulas that read
that cell fail with the same error unless they catch it.

### Trying it interactively

The REPL loads the same sheet. With `-p`, it runs the program first, which prints the
output above, and then accepts input that uses the sheet and the program's definitions:

```
$ lispkit-cs --sheet Examples/Store.csv -p Examples/Store.lcs
…
cs> B12
2
cs> [cell-name(id) for (id, v) in A1:B13 if void?(v)]
["B1", "A2", "B2", "A6", "B6"]
cs> self.Products[2]
["P3", "Desk", "Furniture", 249.0]
```
