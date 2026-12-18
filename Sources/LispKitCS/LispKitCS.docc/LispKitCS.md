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

The syntax is specified in `Grammar.bnf`; `Documentation/GrammarReview.md` explains the
design decisions.

Use ``CSContext`` to parse and evaluate CS code on top of a LispKit `Context`:

```swift
let context = LispKitContext(delegate: delegate)
let cs = try CSContext(context: context)
let env = try cs.makeEnvironment()
let result = try cs.eval(program: "fib(n) := ...\nfib(20)", in: env)
```

Parsing never throws: ``CSContext/parse(program:)`` returns the syntax tree together with
all diagnostics, and ``CSParseResult/isIncomplete`` tells a REPL that the input ended in the
middle of a construct. The `compile` and `eval` methods throw the first error as a LispKit
`RuntimeError`; ``CSContext/printableDescription(of:)`` formats it with a call trace that
leaves out the frames that only exist because of how CS code is evaluated. `CSContext`
bootstraps the LispKit context unless the host has done so, since `try`/`catch` only
catches errors raised by primitives in a bootstrapped context.

``CSRepl`` implements the logic of a CS read-eval-print loop on top of these: it collects
lines until the input is complete, evaluates it and returns the result written by
``CSPrinter``, which writes values in CS syntax (`[1, 2]`, `[a: 1]`, `Point(3, 4)`).

Names introduced by the translation are qualified with the CS core environment
(``CSCoreEnvironment``), so user definitions such as `list := 5` never change the meaning
of CS syntax. The runtime support lives in the Scheme library `(lispkit cs runtime)`, which
is shipped with this framework; CS programs import its public part, `(lispkit cs)`, by
default.

## Topics

### Evaluation

- ``CSContext``
- ``CSOptions``
- ``CSCoreEnvironment``

### Printing and REPL

- ``CSPrinter``
- ``CSRepl``
- ``CSReplResult``
- ``CSNativeLibrary``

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
