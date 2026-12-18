# swift-lispkit-cs

Conventional syntax for LispKit.

LispKit CS is an infix syntax for the Scheme implementation
[LispKit](https://github.com/objecthub/swift-lispkit). CS programs are parsed, translated
into ordinary LispKit expressions and evaluated by LispKit. The syntax is specified in
[Grammar.bnf](Sources/LispKitCS/Grammar.bnf); the design decisions are explained in
[GrammarReview.md](Documentation/GrammarReview.md).

## Building

The framework `LispKitCS` is built with Xcode (`LispKitCS.xcodeproj`) and currently
supports macOS. LispKit is integrated with [Carthage](https://github.com/Carthage/Carthage).

1. Build LispKit from source with the Xcode version you use for LispKitCS:

   ```bash
   carthage update --platform macOS --no-use-binaries
   ```

   `--no-use-binaries` matters: a prebuilt LispKit binary from a release only works with
   the Swift compiler that built it, and it leaves no build products in Carthage's cache
   for the next step.

2. Copy the modules of LispKit's package dependencies:

   ```bash
   Scripts/copy-carthage-modules.sh
   ```

   LispKit's compiled module refers to the modules of its Swift package dependencies
   (NumberKit, Atomics, MarkdownKit, …), and the compiler needs them to compile code that
   imports LispKit. Carthage leaves these modules in its build cache. The script copies
   them into `Carthage/Build/Mac/Modules`, which the Xcode project adds to the Swift
   include paths. Repeat this step after every `carthage update` or `carthage build`,
   and after switching to a different Xcode version.

3. Build and test:

   ```bash
   xcodebuild test -project LispKitCS.xcodeproj -scheme LispKitCS -destination 'platform=macOS'
   ```

`Carthage/Build` is not under version control, so steps 1 and 2 are needed after cloning
the repository.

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
REPL. `lispkit-cs program.cs arg ...` runs a program, `-p prelude.cs` runs a CS file
before the REPL starts, `cs-load("file.cs")` loads a CS file from within the REPL or a
program, `-i "lispkit json"` imports a library, and `--references` enables
spreadsheet references; `-h` lists all flags. Line editing needs a terminal whose `TERM`
is set, and is not available in Xcode's console.

## Examples

The directory [Examples](Examples) contains example programs written in LispKit CS:
ports of LispKit's own examples and new programs that together cover the CS syntax,
starting with a guided [tour](Examples/Tour.cs).

```bash
build/Build/Products/Debug/lispkit-cs Examples/Tour.cs
```

## Using LispKitCS in an app

`LispKitCS.framework` links `LispKit.framework` but does not embed it. An app that uses
LispKitCS embeds both frameworks.
