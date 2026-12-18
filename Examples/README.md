# LispKit CS examples

Example programs written in LispKit CS. Some are ports of the example programs that come
with [LispKit](https://github.com/objecthub/swift-lispkit) (in
`Sources/LispKit/Resources/Examples`); the others are new and together cover the CS
syntax. Each file starts with a comment that lists the features it shows.

| Program | Description | Origin |
|---|---|---|
| [Tour.cs](Tour.cs) | A walk through the CS syntax, section by section | new |
| [Queens.cs](Queens.cs) | Solutions of the n-queens problem | `Queens.scm` |
| [EditDistance.cs](EditDistance.cs) | Levenshtein distance and spelling suggestions | `EditDistance.scm` |
| [SpellNumbers.cs](SpellNumbers.cs) | Integers spelled out in English words | `SpellNumbers.scm` |
| [Pi.cs](Pi.cs) | Digits of pi with a spigot algorithm | `Pi.scm` |
| [TopologicalSort.cs](TopologicalSort.cs) | Topological sorting with cycle detection | `Topological.scm` |
| [AvlTrees.cs](AvlTrees.cs) | Balanced binary search trees as an algebraic datatype | `AvlTrees.scm` |
| [Coroutines.cs](Coroutines.cs) | Cooperative threads with continuations | `Coroutines.scm` |
| [Calculator.cs](Calculator.cs) | A parser, evaluator, differentiator and simplifier for formulas | new |
| [Numbers.cs](Numbers.cs) | Primes, perfect numbers, Collatz sequences, the numeric tower | new |
| [BankAccounts.cs](BankAccounts.cs) | Records, inheritance, exceptions and dates in a small bank | new |
| [WordFrequency.cs](WordFrequency.cs) | Word counts, a bar chart and an index of a text | new |

## Running the examples

Build the REPL as described in the main [README](../README.md) and pass a program to it:

```bash
build/Build/Products/Debug/lispkit-cs Examples/Queens.cs
```

To use the definitions of a program interactively, load it in the REPL with
`cs-load("Examples/AvlTrees.cs")` (the `.cs` may be omitted), or start the REPL with
`-p Examples/AvlTrees.cs`.

The expected output of every program is in [Output](Output). The test suite
`CSExamplesTests` runs all programs and compares their output with these files. After
changing an example, update its output with:

```bash
build/Build/Products/Debug/lispkit-cs Examples/Queens.cs > Examples/Output/Queens.txt
```

## Notes

- Operators are not procedures: to pass addition to a function, write the procedure `+`
  as a verbatim identifier, `` `+` ``, as in `fold(`+`, 0, xs)`.
- A comprehension that is the only argument of a call is passed as a list:
  `sum(x * x for x in xs)` is `sum([x * x for x in xs])`.
- `display` writes values in Scheme syntax; `cs-display` and `cs-write` use the CS
  printer. `&` converts its operands with the CS printer, so `display("total: " & xs)`
  prints a list in CS syntax.
- A line break after a binary operator continues the statement, so long string
  concatenations can be split after `&`. A line that starts with `=>` continues the
  previous line, so a lambda without parameters at the start of a line is written
  `() => ...`.
- A string literal cannot contain a line break. Write `\n`, or end the line with `\` to
  continue the string on the next line; the whitespace around the line break is dropped.
