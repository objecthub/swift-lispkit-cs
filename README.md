# LispKit CS

**Conventional Syntax for LispKit.**

LispKit CS is a conventional, infix syntax for the Scheme implementation [LispKit](https://github.com/objecthub/swift-lispkit). It looks like a modern scripting language, with operators, `f(x)` calls, blocks in braces, collection literals, pattern matching and spreadsheet formulas, but it has the semantics of Scheme. A CS program is translated into ordinary LispKit expressions and runs on LispKit's compiler and virtual machine, so CS code can use every LispKit library, and CS and Scheme code can call each other.

This repository contains the Swift framework `LispKitCS`, which implements the language for macOS and iOS apps, the command-line tool `lispkit-cs`, and the sample spreadsheet app CS Sheets. The first part of this README introduces the language and what the framework offers; the second part explains how to build and use them.

## A first look

```lcs
// Functions, with default parameters; `&` concatenates strings, lists and vectors
greet(name, greeting = "Hello") := greeting & ", " & name & "!"
greet("Ada")                                   // ⇒ "Hello, Ada!"

// Lists, ranges and comprehensions
primes := [n for n from 2 to 30 if every?(d => n % d != 0, [d for d from 2 below n])]
primes                                         // ⇒ [2, 3, 5, 7, 11, 13, 17, 19, 23, 29]

// Algebraic datatypes and pattern matching
datatype Shape {
  case Circle(radius)
  case Rect(width, height)
}
area(s) := match s {
  case Circle(r): 3 * r ^ 2
  case Rect(w, h): w * h
}
map(area, [Circle(1), Rect(2, 3)])             // ⇒ [3, 6]

// Maps and loops; a missing key yields void, and `??` supplies a default
counts := [:]
for w in ["to", "be", "or", "not", "to", "be"] do counts[w] = (counts[w] ?? 0) + 1
counts["to"]                                   // ⇒ 2

// Records with mutable fields, exceptions
record Account(owner, mutable balance)
withdraw(acct, amount) :=
  if amount > acct.balance then throw "insufficient funds"
  else acct.balance = acct.balance - amount
acct := Account("Ada", 100)
withdraw(acct, 30)
acct                                           // ⇒ Account("Ada", 70)
try { withdraw(acct, 500) } catch e => "failed: " & e  // ⇒ "failed: insufficient funds"

// Tables with named columns, and generator arguments
sales := #table[product, units, price; "pen", 120, 1.5; "ink", 40, 8.0]
sum(xs) := apply(`+`, xs)
sum(r[1] * r[2] for r in sales)                // ⇒ 500.0
```

Further features include vectors, bytevectors, date literals (`#date[2024-01-15]`), `switch`, `while` and `for` loops with ranges and steps, multiple values, closures and imports of LispKit libraries (`import lispkit.base, (srfi.1 only fold)`). Values are printed in CS syntax, and line breaks end statements without semicolons. The [tour](Examples/Tour.lcs) shows the whole language in one program.

### Spreadsheets

CS was designed as the formula and scripting language of spreadsheet apps. With references enabled, cells, ranges and named tables are part of the syntax:

| Cell input | Meaning |
|---|---|
| `=B2 * (1 + Settings.$B$1)` | a cell of this sheet and an absolute reference to a cell of the sheet `Settings` |
| `=sum(C2:C9) / table-size(self.Orders)` | a range, and the named table `Orders` of this sheet |
| `#=(* B10 (+ 1 B4))` | a formula in LispKit syntax |

A workbook's script defines the functions its formulas call. Formulas record the cells, ranges and tables they read, so a host recomputes exactly the formulas that depend on a change and detects circular references. When rows or columns are inserted or deleted, the references of formulas follow the cells, and references to deleted cells become `#REF`.

### One language underneath

Every CS construct has a Scheme meaning. `square(x) := x * x` defines the same procedure as `(define (square x) (* x x))`, `[1, 2]` is a Scheme list, and a CS record is a LispKit record. CS code calls any LispKit procedure, Scheme code can be embedded with `@(…)`, and programs can be converted between the two syntaxes, comments included.

## What the framework provides

- **Evaluation.** `CSContext` parses, translates and evaluates CS programs and formulas on
  top of a LispKit context, in the same environments as Scheme code. The translation is
  hygienic: redefining `list` or `+` does not change what `[1, 2]` or `a + b` mean.
- **Diagnostics.** The parser reports all syntax errors of a program with their
  positions instead of stopping at the first one, and tells a REPL when input is incomplete.
  Runtime errors come with call traces.
- **Spreadsheet support.** Hosts implement their sheets as subclasses of `CSSheet` and
  compile and evaluate formulas with dependency tracking. `CSFormula` relocates formulas
  when they are copied and adjusts them when rows and columns change. `CSWorkbook` and
  `CSGridSheet` are a ready-made in-memory implementation, which also loads CSV files.
- **Editor support.** `CSSourceAnalysis` provides syntax highlighting, error markers,
  bracket matching, indentation, go to definition, an outline of definitions and code
  completion, with ranges that apply directly to TextKit and `NSRange`.
- **Formatting and conversion.** `CSContext.format` lays out CS code in a standard style,
  keeping its comments; `CSContext.convert` converts programs and formulas between CS and
  LispKit syntax.
- **Printing.** `CSPrinter` writes values in CS syntax: `[1, 2]`, `[a: 1]`,
  `Point(3, 4)`, `#table[…]`.

The repository also contains:

- `lispkit-cs`, a REPL and command-line tool that runs, formats and converts CS programs;
- [CS Sheets](#sample-app-cs-sheets), a SwiftUI spreadsheet app for macOS and iOS that
  uses all of the above;
- [Examples](Examples): CS programs, from a guided tour to AVL trees, a calculator with a
  parser, and spreadsheets with tables.

## Documentation

- [Language.md](Documentation/Language.md): the LispKit CS language
- [Library.md](Documentation/Library.md): the procedures of the library `(lispkit cs)`
- [Sheets.md](Documentation/Sheets.md): sheets, tables and formulas for spreadsheet
  applications
- [Grammar.bnf](Sources/LispKitCS/Grammar.bnf): the grammar of LispKit CS
- [GrammarReview.md](Documentation/GrammarReview.md): the design decisions behind the
  syntax

The code examples of `Language.md` and `Library.md` are run by the test suite.

---

The rest of this README describes how to build the framework, the REPL and the sample
app, and how to use the framework in an app.

## Building

LispKitCS can be built with Xcode or with the Swift Package Manager.

### Xcode

`LispKitCS.xcodeproj` builds the framework `LispKitCS` for macOS and for iOS, with one
target per platform (`LispKitCS` and `LispKitCS iOS`, each with its tests), like LispKit's
own project. LispKit is integrated with [Carthage](https://github.com/Carthage/Carthage)
as XCFrameworks, which contain LispKit for macOS, iOS devices and the iOS Simulator.

1. Build LispKit from source with the Xcode version you use for LispKitCS:

   ```bash
   carthage bootstrap --platform macOS,iOS --use-xcframeworks --no-use-binaries
   ```

   This builds the commit of LispKit in `Cartfile.resolved`; `carthage update` instead
   moves to the latest commit of LispKit's `master` branch. `--use-xcframeworks` matters
   for iOS: a plain framework cannot contain both iOS devices and the iOS Simulator.
   `--no-use-binaries` matters, too: a prebuilt LispKit binary from a release only works
   with the Swift compiler that built it, and it leaves no build products in Carthage's
   cache for the next step.

2. Copy the modules of LispKit's package dependencies:

   ```bash
   Scripts/copy-carthage-modules.sh
   ```

   LispKit's compiled module refers to the modules of its Swift package dependencies
   (NumberKit, Atomics, MarkdownKit, …), and the compiler needs them to compile code that
   imports LispKit. Carthage leaves these modules in its build cache. The script copies
   them into `Carthage/Build/Modules/macOS`, `iOS` and `iOS-Simulator`, which the Xcode
   project adds to the Swift include paths of the matching SDK. Repeat this step after
   every Carthage build and after switching to a different Xcode version.

3. Build and test on macOS and in the iOS Simulator:

   ```bash
   xcodebuild test -project LispKitCS.xcodeproj -scheme LispKitCS -destination 'platform=macOS'
   ```

   ```bash
   xcodebuild test -project LispKitCS.xcodeproj -scheme 'LispKitCS iOS' -destination 'platform=iOS Simulator,name=iPhone 17'
   ```

   `xcodebuild -project LispKitCS.xcodeproj -scheme 'LispKitCS iOS' -showdestinations`
   lists the simulators that are installed.

`Carthage/Build` is not under version control, so steps 1 and 2 are needed after cloning
the repository.

### Swift Package Manager

[Package.swift](Package.swift) builds the library `LispKitCS`, the REPL `lispkit-cs` and the
tests on macOS. It depends on the `master` branch of LispKit, like the Cartfile, and needs
no Carthage setup. LispKit's package does not support iOS, so iOS apps use the Xcode
frameworks.

```bash
swift build
```

```bash
swift test
```

```bash
swift run lispkit-cs
```

`swift build -c release` builds an optimized REPL; `swift build -c release --show-bin-path`
prints the folder it is placed in.

When LispKit is built with the Swift Package Manager, it does not bundle its resources
(its Scheme libraries, assets and prelude). The REPL and the tests therefore take them
from LispKit's source code: from its checkout in `.build/checkouts/swift-lispkit`, from
`Packages/swift-lispkit` after `swift package edit swift-lispkit`, or from a
`swift-lispkit` directory next to this one. `-r` gives the REPL another location, e.g.
`swift run lispkit-cs -r ../swift-lispkit/Sources/LispKit/Resources`. The CS prelude
`cs.sld` is a resource of the package: a copied `lispkit-cs` binary needs the resource
bundles (`*.bundle`) of its build folder next to it.

## REPL

The scheme `lispkit-cs` builds a command-line REPL on top of `LispKitTools`, the REPL
framework of LispKit, so it has the same line editing, history and command-line flags as
LispKit's own REPL. The tool is placed next to `LispKitCS.framework` and copies of
`LispKit.framework` and `LispKitTools.framework` in Xcode's build products folder, so
they can be moved together:

```bash
xcodebuild build -project LispKitCS.xcodeproj -scheme lispkit-cs -destination 'platform=macOS' -derivedDataPath build
```

```bash
build/Build/Products/Debug/lispkit-cs
```

Keep this build folder for the REPL. Building another scheme, such as `LispKitCS`, into
the same folder makes Xcode delete `LispKitTools.framework` as a stale file, since that
scheme does not use it, and `lispkit-cs` then fails to start with "Library not loaded:
@rpath/LispKitTools.framework". Building the `lispkit-cs` scheme again restores the
framework.

```
cs> xs := [3, 1, 2]
cs> [x * x for x in xs]
[9, 1, 4]
cs> f(n) := {
...   n + 1
... }
cs> f(41)
42
```

Results are printed in CS syntax; definitions print nothing. Input continues on the next
line while it is incomplete, and an empty line ends it. Ctrl-D or `exit()` leaves the
REPL. CS programs are stored in files with the extension `.lcs` ("LispKit with conventional
syntax"); `.cs` would make editors treat them as C# code. `lispkit-cs program.lcs arg ...`
runs a program, `-p prelude.lcs` runs a CS file before the REPL starts, `cs-load("file.lcs")`
loads a CS file from within the REPL or a program, `-i "lispkit json"` imports a library,
`--references` enables spreadsheet references, and `--sheet data.csv` loads a CSV file as
a sheet named `data` and makes it the current sheet, so that `A1`, `sum(B2:B9)` and `self`
refer to it (fields starting with `=` are formulas, fields starting with `#=` are formulas
in LispKit syntax, and files `data.<table>.csv` become its named tables); `-h` lists all
flags. [Sheets.md](Documentation/Sheets.md) explains how sheets, tables and formulas work
in CS. As in LispKit's REPL, code is evaluated in
LispKit's interaction environment, so Scheme files loaded with `load("file.scm")` define
names that CS code can use. The REPL imports `(lispkit base)` and `(lispkit date-time)`;
with `--r7rs`, it imports `(scheme base)` instead. Line editing needs a terminal whose `TERM`
is set, and is not available in Xcode's console.

The REPL also formats and converts programs instead of running them. It prints the result
and reports warnings and errors on stderr:

```bash
build/Build/Products/Debug/lispkit-cs --format program.lcs
```

```bash
build/Build/Products/Debug/lispkit-cs --to-lispkit program.lcs > program.scm
```

```bash
build/Build/Products/Debug/lispkit-cs --to-cs program.scm > program.lcs
```

`--format` prints a CS program in the standard layout, keeping its comments.
`--to-lispkit` prints it in LispKit syntax, and `--to-cs` converts a program in LispKit
syntax into CS. With `--references` or `--sheet`, the program may contain spreadsheet
references. [Language.md](Documentation/Language.md#formatting-and-converting-code)
describes what these conversions produce.

## Examples

The directory [Examples](Examples) contains example programs written in LispKit CS:
ports of LispKit's own examples and new programs that together cover the CS syntax,
starting with a guided [tour](Examples/Tour.lcs).

```bash
build/Build/Products/Debug/lispkit-cs Examples/Tour.lcs
```

## Using LispKitCS in an app

`LispKitCS.framework` links LispKit but does not embed it. An app embeds both: the
`LispKitCS.framework` built for its platform (target `LispKitCS` for macOS, `LispKitCS
iOS` for iOS) and `Carthage/Build/LispKit.xcframework`. LispKit's framework contains its
Scheme libraries and assets, so a LispKit context finds them without further setup. If
the app compiles against LispKit itself, its Swift include paths also need the modules
of step 2 above.

Editors for CS code, such as a formula bar or a script editor, use `CSSourceAnalysis` for
syntax highlighting, error markers, bracket matching, indentation, incomplete input, go to
definition and completion. Its ranges are available as UTF-16 offsets (`NSRange`), so they apply
directly to TextKit text storage. `CSContext.format(program:)` formats CS code, and
`CSContext.convert(program:from:to:)` converts code between CS and LispKit syntax.

On macOS, a Swift package or an Xcode project can instead add this repository as a
package dependency and use the product `LispKitCS`. Since LispKit's package does not
bundle LispKit's resources, the app has to provide them, e.g. by copying
`Sources/LispKit/Resources` of LispKit into its bundle and adding the directories to the
search paths of the LispKit context.

## Sample app: CS Sheets

[Samples/CSSheets](Samples/CSSheets) is a small spreadsheet app for macOS 26 and iOS 26,
built with SwiftUI by the schemes `CSSheets` and `CSSheets iOS`. It shows how an app embeds
LispKit CS:

- `WorkbookModel` owns a LispKit context, its `CSContext` and a `CSWorkbook`. A workbook
  is a sample bundled from [Examples](Examples) (`Store` with its tables, `Budget`) or a
  folder of CSV files: each `Name.csv` becomes a sheet and `Name.Table.csv` a named table
  of it; `Script.lcs` in the folder is the workbook's script.
- The grid shows the values of cells, computing formulas when they are shown; failed
  formulas show `#ERROR`. The status line shows the selected cell's error or the cells
  and tables its formula depends on.
- The formula bar shows the input of the selected cell (`=…` for a CS formula, `#=…` for
  a formula in LispKit syntax, `'…` for text) with highlighting, error underlines, bracket
  matching and completion. While a formula is edited, the cells it refers to are outlined
  in the grid. Return stores the input (`CSGridSheet.set(input:column:row:)`); an input
  with a syntax error stays in the formula bar with its error.
- The script editor (an inspector) adds an outline of the definitions and go to
  definition (⌃⌘J), which select the definition and scroll to it. Format Script (⇧⌥F)
  formats the script (`CSContext.format(program:)`); it can be undone. Run (⌘R) evaluates the script in the workbook's environment, so that formulas
  can call its functions, and recomputes all formulas; `display` output goes to the
  console below the script.
- Cells can be selected as an area (Shift-click or Shift-arrow keys on macOS, "Extend
  Selection to Here" in a cell's context menu on iOS). Copy and paste relocate formulas
  (`CSGridSheet.copy`, `paste`); the clipboard also holds the cells as tab-separated text
  for other apps. Fill Down (⌘D) and Fill Right (⌘L) copy the first row or column of the
  selection into the rest.
- The context menus of the row and column headers, and of cells, insert and delete rows
  and columns. Formulas in all sheets follow the moved cells, and references to deleted
  cells become `#REF` (`CSGridSheet.insertRows`, `deleteRows`, …).
- The context menu of a formula cell converts the formula into LispKit syntax (`=B10 * (1 +
  B4)` becomes `#=(* B10 (+ 1 B4))`) or back into CS syntax
  (`CSContext.convert(formula:from:to:)`); warnings go to the console.
- Define Table… in the Cells menu makes the selected area a named table, whose first row
  holds the column names (`CSGridSheet.defineTable(named:area:)`); formulas read it as
  `self.Name`. Tables are tinted in the grid, and grow and shrink with inserted and
  deleted rows and columns.
- Save (⌘S) writes the sheets (`CSGridSheet.csv`) and the script back to a workbook's
  folder. Tables defined in the app are not saved.

```bash
xcodebuild build -project LispKitCS.xcodeproj -scheme CSSheets -destination 'platform=macOS' -derivedDataPath build-app
```

```bash
open build-app/Build/Products/Debug/CSSheets.app
```

The app uses its own build folder, so that it does not replace the `LispKitCS.framework`
next to the REPL.

Clicking the selected cell again, or the formula bar, edits it; Escape cancels the edit.
Completions appear while a name is typed; in the script, Escape also shows them on
request. On macOS, they appear at the cursor; Tab or Return accepts one and the arrow keys
select one. On iOS, they appear in a bar above the keyboard; with a hardware keyboard, Tab
and the arrow keys work as on macOS. In the script, Return keeps the indentation of the
line, one level more after an opening bracket.

Both editors are native text views (`NSTextView`, `UITextView`) wrapped for SwiftUI in
[CodeEditor.swift](Samples/CSSheets/CodeEditor.swift). The view model analyzes the text
with `CSSourceAnalysis` after a pause in typing and sets the highlights, error underlines
and the matching bracket as attributes of the text storage, using the analysis' UTF-16
ranges directly. A native text view, unlike SwiftUI's `TextEditor`, can scroll to a
range and take the focus when the code asks for it, e.g. for go to definition.

The app is a sample, not a spreadsheet product. It evaluates everything on the main
thread, so a long-running script or formula blocks the UI. Changes to cells cannot be
undone, and there is no formatting. References in the script do not follow inserted and
deleted rows, only references in formulas do.
