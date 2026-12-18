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

## Using LispKitCS in an app

`LispKitCS.framework` links `LispKit.framework` but does not embed it. An app that uses
LispKitCS embeds both frameworks.
