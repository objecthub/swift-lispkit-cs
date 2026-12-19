# ``LispKitCS``

A conventional, infix syntax for the Scheme implementation LispKit.

## Overview

LispKit CS lets applications offer LispKit as a scripting or formula language with a
familiar syntax. A CS program is parsed into a syntax tree, translated into ordinary
LispKit expressions and evaluated by LispKit's compiler and virtual machine:

```
fib(n) := if n < 2 then n else fib(n - 1) + fib(n - 2)
squares := [x * x for x in [1, 2, 3, 4] if odd?(x)]
datatype Tree {
  case Leaf()
  case Node(left, value, right)
}
size(t) := match t {
  case Leaf(): 0
  case Node(l, _, r): size(l) + 1 + size(r)
}
```

The language is described in `Documentation/Language.md` and the procedures of the
library `(lispkit cs)` in `Documentation/Library.md`. The syntax is specified in
`Grammar.bnf`; `Documentation/GrammarReview.md` explains the design decisions.

Use ``CSContext`` to parse and evaluate CS code on top of a LispKit `Context`. There is one
CS context per LispKit context: the LispKit context owns it, and ``CSContext/shared(in:)``
returns it, creating it on first request.

```swift
let context = LispKitContext(delegate: delegate)
try context.bootstrap()
let cs = try CSContext.shared(in: context)
try cs.importLibraries(CSContext.defaultLibraries, into: cs.environment)
let result = try cs.eval(program: "fib(n) := ...\nfib(20)")
```

CS code is evaluated in ``CSContext/environment`` unless another environment is given. It
is the interaction environment of the LispKit context, so CS and Scheme code share their
definitions, and Scheme procedures such as `load` and `interaction-environment` refer to
it. When it is first used, only `(lispkit cs)` is imported into it: CS syntax needs no other
library, so the host chooses which procedures CS code can call by name, e.g. those of
`(lispkit base)` and `(lispkit date-time)` (``CSContext/defaultLibraries``) or only those of
`(scheme base)`, as it does for Scheme code. A host that needs separate environments, e.g.
one per document, creates them with ``CSContext/makeEnvironment(importing:)``, which
imports `(lispkit cs)` and the given libraries, and passes them to `eval`; Scheme files are
then loaded into them with `load(path, env)`, and CS files with `cs-load`.

Whether spreadsheet references (`A1`, `B2:C5`, `self`) are recognized is decided for each
piece of code with ``CSOptions``: programs are parsed without references by default
(``CSOptions/program``) and cell formulas with references (``CSOptions/formula``), so
the same CS context serves both. ``CSOptions`` also give the syntax of the code
(``CSSyntax``): formulas and programs can be written in plain LispKit syntax, where symbols
shaped like references, such as `A1` and `Data.B2:B9`, read cells
(``CSOptions/lispkitFormula``, ``CSLispKitTranslator``). Users enter such formulas with
`#=` instead of `=`.

Spreadsheets implement their sheets as subclasses of ``CSSheet``, which answer CS's reads of
cells, used areas and named tables from the application's own model, and bind them by name
with ``CSContext/bind(sheet:in:)``. A cell formula is compiled once with
``CSContext/makeFormula(_:options:in:sourceId:)`` and evaluated with
``CSContext/evaluate(_:sheet:column:row:)``, which returns a ``CSFormulaResult``: the value
or the error, and the cells, ranges and tables the evaluation read (``CSDependency``). A
sheet returns a formula cell whose value is not yet known as ``CSCell/pending(_:)``; CS
then evaluates that formula within the evaluation that reads it, reports its result with
``CSSheet/computed(_:column:row:)`` and detects circular references. ``CSWorkbook`` and
``CSGridSheet`` are an in-memory reference implementation:

```swift
let book = try CSWorkbook(cs: cs)
let sheet = try book.addSheet(named: "Data", csv: "Price,Qty\n1.5,10\n12,2")
try sheet.set("C2", to: "=A2 * B2")
let result = try sheet.result("C2")   // 15.0, depends on Data.A2 and Data.B2
try sheet.set("C3", to: "#=(* A3 B3)")  // a formula in LispKit syntax: 24
```

Formulas keep their references (``CSFormula/references``), so that a host can copy them
with ``CSFormula/relocated(columns:rows:)`` and adjust them when rows or columns are
inserted or deleted with ``CSFormula/adjusted(for:sheet:formulaSheet:)``, which takes a
``CSSheetChange``. References to cells that no longer exist become the invalid reference
`#REF`. ``CSGridSheet`` implements inserting and deleting, copying, pasting and filling
cells (``CSCellClip``), and named tables that are regions of the sheet
(``CSSheet/tableArea(named:)``).

Parsing never throws: ``CSContext/parse(program:)`` returns the syntax tree together with
all diagnostics, and ``CSParseResult/isIncomplete`` tells a REPL that the input ended in the
middle of a construct. The `compile` and `eval` methods throw the first error as a LispKit
`RuntimeError`; ``CSContext/printableDescription(of:)`` formats it with a call trace that
leaves out the frames that only exist because of how CS code is evaluated. As for Scheme
code, bootstrapping the LispKit context is the host's job: `try`/`catch` only catches
errors raised by primitives such as `1 / 0` in a bootstrapped context. The order in which
the context is bootstrapped and its CS context is created does not matter.

``CSRepl`` implements the logic of a CS read-eval-print loop on top of these: it collects
lines until the input is complete, evaluates it and returns the result written by
``CSPrinter``, which writes values in CS syntax (`[1, 2]`, `[a: 1]`, `Point(3, 4)`).

Editors analyze CS code with ``CSSourceAnalysis``, which needs no UI framework: it
returns the highlighted ranges of a program or formula, each with a
``CSSourceAnalysis/SyntaxClass`` that the editor maps to a color, comments and the code
inside `'(…)`, `@(…)` and formulas in LispKit syntax included; the errors and warnings
with the ranges to underline; the pairs of matching brackets; the indentation level of a
line; and whether the text is complete. For CS syntax, it also resolves the names of the
text by the scope rules of CS: definitions, parameters and constructors get their own
syntax classes, ``CSSourceAnalysis/definition(atUTF16Offset:)`` finds the definition of
the name at the cursor, ``CSSourceAnalysis/occurrences(atUTF16Offset:)`` its uses, and
``CSSourceAnalysis/topLevelBindings`` lists the top-level definitions with their
signatures, e.g. for an outline. ``CSSourceAnalysis/completions(atUTF16Offset:in:)``
returns the names that can be typed at the cursor: the names of the text that are visible
there, the names of the environment with their documentation, and the keywords; after
`import` the available libraries, and after the name of a sheet and `.` its tables
(``CSSheet/tableNames``). Unfinished code at the end of the text keeps its scopes, so
completion works while typing. All ranges are ``CSRange`` values, which give
lines and columns as well as UTF-16 offsets for `NSRange`, TextKit and web editors
(``CSSourceMap`` converts between them). An analysis covers the whole text; analyzing a
program of a thousand lines takes about ten milliseconds, so an editor analyzes the text again
after a short pause in typing:

```swift
let analysis = CSSourceAnalysis(formula: "sum(B2:B9) * Data.A1", in: cs)
for highlight in analysis.highlights {
  storage.addAttribute(.foregroundColor, value: color(highlight.syntaxClass),
                       range: highlight.range.nsRange)
}
let partner = analysis.matchingBracket(atUTF16Offset: cursor)
let completions = analysis.completions(atUTF16Offset: cursor)  // replace completions.range
```

``CSContext/format(program:options:format:)`` and ``CSContext/format(formula:options:format:)``
print CS code in a standard layout (``CSFormatOptions``), keeping its comments; code with
syntax errors is not formatted. ``CSContext/convert(program:from:to:options:format:)`` and
``CSContext/convert(formula:from:to:options:format:)`` convert code between CS and LispKit
syntax, e.g. a formula `B10 * (1 + B4)` into `(* B10 (+ 1 B4))` and back. Both return a
``CSFormatResult`` with the text and the diagnostics: errors, or warnings for code that
the target syntax can only express in a longer form or embed with `@(…)`.

```swift
let formatted = cs.format(program: script).text
let scheme = cs.convert(formula: "B10 * (1 + B4)", from: .cs, to: .lispkit).text
```

The sample app CS Sheets in the repository (`Samples/CSSheets`) uses these APIs in a
SwiftUI formula bar and script editor, together with a ``CSWorkbook``.

Names introduced by the translation are qualified with the CS core environment
(``CSCoreEnvironment``), so user definitions such as `list := 5` never change the meaning
of CS syntax. The runtime support lives in the Scheme library `(lispkit cs runtime)`, which
is shipped with this framework; CS programs import its public part, `(lispkit cs)`, by
default. Its procedure `cs-load(path)` loads a CS file into the environment of the CS
code that calls it (``CSContext/currentEnvironment``), and parses it in CS syntax, with
references enabled as in that code (``CSContext/currentOptions``).

## Topics

### Evaluation

- ``CSContext``
- ``CSOptions``
- ``CSSyntax``
- ``CSCoreEnvironment``
- ``CSLispKitTranslator``

### Sheets and formulas

- ``CSSheet``
- ``CSCell``
- ``CSArea``
- ``CSFormula``
- ``CSFormulaReference``
- ``CSFormulaResult``
- ``CSDependency``
- ``CSReferenceName``
- ``CSSheetChange``
- ``CSCellClip``
- ``CSWorkbook``
- ``CSGridSheet``

### Printing and REPL

- ``CSPrinter``
- ``CSRepl``
- ``CSReplResult``
- ``CSNativeLibrary``

### Formatting and conversion

- ``CSFormatResult``
- ``CSFormatOptions``

### Editor support

- ``CSSourceAnalysis``
- ``CSSourceMap``
- ``CSRange``
- ``CSComment``

### Parsing

- ``CSScanner``
- ``CSParser``
- ``CSParseResult``
- ``CSToken``
- ``CSDiagnostic``
- ``CSDiagnostics``

### Syntax tree

- ``CSStatement``
- ``CSDefinition``
- ``CSExpr``
- ``CSPattern``

### Translation

- ``CSTranslator``
