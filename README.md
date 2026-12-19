# swift-lispkit-cs

Conventional syntax for LispKit.

LispKit CS is an infix syntax for the Scheme implementation
[LispKit](https://github.com/objecthub/swift-lispkit). CS programs are parsed, translated
into ordinary LispKit expressions and evaluated by LispKit.

## Documentation

- [Language.md](Documentation/Language.md): the LispKit CS language
- [Library.md](Documentation/Library.md): the procedures of the library `(lispkit cs)`
- [Sheets.md](Documentation/Sheets.md): sheets, tables and formulas for spreadsheet
  applications
- [Grammar.bnf](Sources/LispKitCS/Grammar.bnf): the grammar of LispKit CS
- [GrammarReview.md](Documentation/GrammarReview.md): the design decisions behind the
  syntax

The code examples of `Language.md` and `Library.md` are run by the test suite.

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
directly to TextKit text storage.

On macOS, a Swift package or an Xcode project can instead add this repository as a
package dependency and use the product `LispKitCS`. Since LispKit's package does not
bundle LispKit's resources, the app has to provide them, e.g. by copying
`Sources/LispKit/Resources` of LispKit into its bundle and adding the directories to the
search paths of the LispKit context.
