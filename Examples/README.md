# LispKit CS examples

Example programs written in LispKit CS. Some are ports of the example programs that come
with [LispKit](https://github.com/objecthub/swift-lispkit) (in
`Sources/LispKit/Resources/Examples`); the others are new and together cover the CS
syntax. Each file starts with a comment that lists the features it shows.

| Program | Description | Origin |
|---|---|---|
| [Tour.lcs](Tour.lcs) | A walk through the CS syntax, section by section | new |
| [Queens.lcs](Queens.lcs) | Solutions of the n-queens problem | `Queens.scm` |
| [EditDistance.lcs](EditDistance.lcs) | Levenshtein distance and spelling suggestions | `EditDistance.scm` |
| [SpellNumbers.lcs](SpellNumbers.lcs) | Integers spelled out in English words | `SpellNumbers.scm` |
| [Pi.lcs](Pi.lcs) | Digits of pi with a spigot algorithm | `Pi.scm` |
| [TopologicalSort.lcs](TopologicalSort.lcs) | Topological sorting with cycle detection | `Topological.scm` |
| [AvlTrees.lcs](AvlTrees.lcs) | Balanced binary search trees as an algebraic datatype | `AvlTrees.scm` |
| [Coroutines.lcs](Coroutines.lcs) | Cooperative threads with continuations | `Coroutines.scm` |
| [Calculator.lcs](Calculator.lcs) | A parser, evaluator, differentiator and simplifier for formulas | new |
| [Numbers.lcs](Numbers.lcs) | Primes, perfect numbers, Collatz sequences, the numeric tower | new |
| [BankAccounts.lcs](BankAccounts.lcs) | Records, inheritance, exceptions and dates in a small bank | new |
| [WordFrequency.lcs](WordFrequency.lcs) | Word counts, a bar chart and an index of a text | new |
| [Tables.lcs](Tables.lcs) | A sales report with tables: filtering, sorting, totals and grouping | new |
| [Budget.lcs](Budget.lcs) | A budget sheet ([Budget.csv](Budget.csv)) with formulas, ranges and spreadsheet functions | new |
| [Store.lcs](Store.lcs) | A store dashboard ([Store.csv](Store.csv)) with the tables `Products` and `Orders`, explained step by step in [Sheets.md](../Documentation/Sheets.md) | new |

## Running the examples

Build the REPL as described in the main [README](../README.md) and pass a program to it:

```bash
build/Build/Products/Debug/lispkit-cs Examples/Queens.lcs
```

`Budget.lcs` and `Store.lcs` read the sheets `Budget.csv` and `Store.csv`, which need to be
loaded with `--sheet`; this also enables spreadsheet references. The files
`Store.Products.csv` and `Store.Orders.csv` are loaded with `Store.csv` as its named tables
`Products` and `Orders`:

```bash
build/Build/Products/Debug/lispkit-cs --sheet Examples/Budget.csv Examples/Budget.lcs
```

To use the definitions of a program interactively, load it in the REPL with
`cs-load("Examples/AvlTrees.lcs")` (the `.lcs` may be omitted), or start the REPL with
`-p Examples/AvlTrees.lcs`.

The expected output of every program is in [Output](Output). The test suite
`CSExamplesTests` runs all programs and compares their output with these files. After
changing an example, update its output with:

```bash
build/Build/Products/Debug/lispkit-cs Examples/Queens.lcs > Examples/Output/Queens.txt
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
