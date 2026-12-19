# The LispKit CS Language

LispKit CS is a conventional syntax for [LispKit](https://github.com/objecthub/swift-lispkit),
a Scheme implementation in Swift. It has infix operators, function calls written `f(x)`,
blocks in braces and literals for lists, vectors and maps, but it has the semantics of
Scheme: every CS program is translated into ordinary LispKit expressions and runs on
LispKit's compiler and virtual machine. CS code can therefore call every LispKit
procedure and library, and Scheme code can call CS functions and use CS values.

This document describes the language from a user's point of view. The procedures of the
CS library `(lispkit cs)` are described in [Library.md](Library.md), the use of CS in
spreadsheets in [Sheets.md](Sheets.md), and the precise grammar in
[Grammar.bnf](../Sources/LispKitCS/Grammar.bnf). [GrammarReview.md](GrammarReview.md)
explains why the language is designed the way it is.

## Contents

1. [Getting started](#1-getting-started)
2. [Lexical structure](#2-lexical-structure)
3. [Programs and statements](#3-programs-and-statements)
4. [Definitions and assignments](#4-definitions-and-assignments)
5. [Functions](#5-functions)
6. [Operators](#6-operators)
7. [Control flow](#7-control-flow)
8. [Collections](#8-collections)
9. [Comprehensions](#9-comprehensions)
10. [Records and datatypes](#10-records-and-datatypes)
11. [Pattern matching](#11-pattern-matching)
12. [Errors](#12-errors)
13. [Tables](#13-tables)
14. [Dates](#14-dates)
15. [Spreadsheet references](#15-spreadsheet-references)
16. [Printing values](#16-printing-values)
17. [Working with Scheme](#17-working-with-scheme)
18. [Quick reference](#18-quick-reference)

---

## 1. Getting started

A CS program is a sequence of statements, separated by line breaks or semicolons:

```lcs
greeting := "Hello"
square(x) := x * x
[square(n) for n in [1, 2, 3, 4]]         // ⇒ [1, 4, 9, 16]
greeting & ", world"                      // ⇒ "Hello, world"
```

`:=` defines a variable or a function, `//` starts a comment, and the last two lines are
expressions. Programs are stored in files with the extension `.lcs`. The command-line tool
`lispkit-cs` runs them (`lispkit-cs program.lcs`), or starts a REPL when no file is given:

```
cs> xs := [3, 1, 2]
cs> sort(`<`, xs)
[1, 2, 3]
```

The REPL prints results in CS syntax. See the [README](../README.md#repl) for how to build
and use it.

**Conventions of this document.** Code examples marked `⇒` show the value of an
expression as the CS printer writes it (see [section 16](#16-printing-values)), and `⇒
error:` shows (part of) the error message an expression raises. Unless noted otherwise, the
examples assume that the libraries `(lispkit base)` and `(lispkit date-time)` are
imported, as they are in the REPL. All examples of this document are run by the test
suite, so they are correct for the current implementation.

---

## 2. Lexical structure

### Comments

`//` starts a comment that extends to the end of the line. `/*` and `*/` delimit block
comments, which may be nested.

```lcs
/* A block comment
   /* nested */ still a comment */
1 + 2  // ⇒ 3
```

### Identifiers

Identifiers follow the conventions of Scheme rather than those of C: they may contain
hyphens and other operator characters. `string->symbol`, `null?`, `set-car!`, `call/cc`,
`*global*` and `<point>` are all single identifiers. An identifier starts with a letter or
`_`, optionally preceded by `$`, `%`, `*` or `<`, and continues with letters, digits and
the characters `- + * / < > = ! ? $ % & ^ ~ @`.

Because operator characters can be part of identifiers, **binary operators must be
surrounded by spaces**: `a - b` is a subtraction, `a-b` is an identifier, and `a -b` and
`a- b` are errors. This is the most important lexical rule of CS:

```lcs
first-name := "Ada"
first-name                                // ⇒ "Ada"
x := 5
x - 1                                     // ⇒ 4
```

```lcs
x -1                                      // ⇒ error: binary operator `-` must be surrounded by spaces
```

Prefix operators need no space: `-x`, `!done`. Any name that does not fit these rules, such
as a keyword or an operator, can be written between backquotes: `` `+` `` is the
procedure `+`, and `` `in` `` is an identifier named `in`.

```lcs
apply(`+`, [1, 2, 3])                     // ⇒ 6
`in` := "a keyword as a name"
`in`                                      // ⇒ "a keyword as a name"
```

Identifiers are case-sensitive.

### Keywords

These keywords are reserved and cannot be used as identifiers, except in backquotes:

```
and  case  catch  datatype  default  do  else  extends  false  finally  for  if
import  in  let  match  mod  not  or  record  rem  switch  then  throw  true  try
unless  while
```

The following words are keywords only in specific positions and remain usable as names
everywhere else: `only`, `except`, `prefix`, `rename` and `as` in imports; `mutable` in
records; `where` and `pattern` with datatypes; `as` in patterns; `from`, `to`, `above`,
`below`, `by` and `until` in for loops. With spreadsheet references enabled, `self` is
also a keyword ([section 15](#15-spreadsheet-references)).

### Numbers

Numbers are written as in most languages. Integers and fractions are exact; numbers with a
decimal point or an exponent are inexact (floating-point). A fraction must not contain
spaces, since `1 / 3` is a division.

```lcs
[42, 1/3, 2.5, .5, 2.5e3, 6.02e-23]       // ⇒ [42, 1/3, 2.5, 0.5, 2500.0, 6.02e-23]
```

A number followed by `i` is imaginary, so complex numbers are written as sums. Complex
numbers are always inexact.

```lcs
(1 + 2i) * (1 - 2i)                       // ⇒ 5.0
sqrt(-4)                                  // ⇒ 2i
```

Prefixed numbers use the full Scheme syntax: `#x` (hexadecimal), `#b` (binary), `#o`
(octal), `#e` (exact) and `#i` (inexact).

```lcs
[#xFF, #b1010, #o17, #e1.5, #i1/4]        // ⇒ [255, 10, 15, 3/2, 0.25]
```

Number literals are unsigned; `-` is a prefix operator. A sign directly before a number is
folded into the literal, but `^` binds tighter than a prefix operator: `-2 ^ 2` is `-(2 ^
2)`. The library `(lispkit cs)` defines `inf` and `nan` for the special floating-point
values.

```lcs
-2 ^ 2                                    // ⇒ -4
[inf, -inf, nan]                          // ⇒ [inf, -inf, nan]
```

A number must be followed by a delimiter, so `2x`, `1.5.2` and `1-x` are errors.

### Booleans, characters and strings

The booleans are `true` and `false` (Scheme's `#t` and `#f` are accepted, too).
Characters are written as in Scheme: `#\a`, `#\space`, `#\newline`, `#\x41`. The character
names are `alarm`, `backspace`, `delete`, `escape`, `newline`, `null`, `return`, `space`
and `tab`.

```lcs
[true, #\a, #\space, #\x3BB]              // ⇒ [true, #\a, #\space, #\λ]
```

Strings are enclosed in double quotes and support the escapes `\n`, `\t`, `\r`, `\a`,
`\b`, `\"`, `\\` and `\x<hex>;`. A string literal cannot contain a line break; a backslash
at the end of a line continues the string on the next line, skipping the leading spaces:

```lcs
"tab:\t, quote:\", lambda:\x3BB;"        // ⇒ "tab:\t, quote:\", lambda:λ"
"a long \
   string"                                // ⇒ "a long string"
```

### Unicode operators

Several operators have Unicode alternatives: `≠` for `!=`, `≤` for `<=`, `≥` for `>=`,
`¬` for `!`, `∧` for `&&`, `∨` for `||`, `×` for `*`, `÷` for `/`, and `−` (the minus
sign) for `-`.

```lcs
6 × 7 ÷ 2 − 1 ≥ 20                         // ⇒ true
```

---

## 3. Programs and statements

### Statements and line breaks

A program consists of statements: definitions, expressions and imports. Statements are
separated by `;` or by line breaks. A line break separates statements only where a
statement may end, so **a statement continues on the next line when it is incomplete**,
for example after an operator, a comma, `:=`, `=`, `=>`, `then`, `do` or `in`:

```lcs
total := 1 +
         2 +
         3
total                                     // ⇒ 6
```

A statement also continues when the next line starts with a binary operator followed by a
space, with `=>`, with the member access `.`, or with one of the keywords `else`, `catch`,
`finally` and `extends`:

```lcs
total2 := 1
          + 2
          + 3
sign(x) := if x < 0 then -1
           else if x == 0 then 0
           else 1
[total2, sign(-5)]                        // ⇒ [6, -1]
```

Every other token starts a new statement. In particular, a line starting with `(` or `[`
never continues the previous line as a call or index. A line starting with `-` or `+` and
no space after it is an error after a complete statement, since it is ambiguous: write
`- b` to continue the previous line, or `(-b)` or a `;` to start a new statement.

```lcs
b := 2
-b                                        // ⇒ error: a line starting with `-` after a complete statement is ambiguous
```

Inside parentheses and brackets, line breaks are ordinary spaces; inside braces (and at
the top level), they separate statements. Several statements on one line need `;`:

```lcs
point := [1,
          2]
a := 1; b := 2; a + b                     // ⇒ 3
```

### Blocks

A block `{ … }` groups statements; its value is the value of the last statement. A block
may contain definitions, which are local to the block:

```lcs
{
  half := 21
  half * 2
}                                         // ⇒ 42
```

The empty block `{}` is the *void* value, which CS uses for "no value", for example as the
result of an `if` without `else`. The CS printer writes void as `{}`.

```lcs
if false then 1                           // ⇒ {}
```

### Imports

`import` makes the definitions of a library available. Library names are written with
dots: `lispkit.json` is the library `(lispkit json)`. Modifiers that select or rename names
are written in parentheses after the library name and apply from left to right:

```
import lispkit.json, lispkit.gvector
import (srfi.1 only fold, reduce)
import (srfi.1 except first, last)
import (srfi.1 prefix s1-)
import (srfi.1 rename first as head, last as tail)
import (srfi.1 only first prefix s1-)        // s1-first
```

Imports are only allowed at the top level of a program, but anywhere there. Which
libraries are available without an import depends on the host application; the REPL
imports `(lispkit base)` and `(lispkit date-time)`, and `(lispkit cs)` is always
available.

```lcs
import (srfi.1 only reduce)
reduce(`+`, 0, [1, 2, 3, 4])              // ⇒ 10
```

---

## 4. Definitions and assignments

### Definitions

`:=` defines a variable; `name(parameters) := body` defines a function ([section
5](#5-functions)). A definition at the top level of a program is global; a definition in a
block is local to the block. `(a, b) := e` binds the multiple values returned by `e`:

```lcs
limit := 100
(q, r) := floor/(17, 5)
[limit, q, r]                             // ⇒ [100, 3, 2]
```

### Scopes

Definitions and expressions may be mixed freely in a block. Consecutive definitions form a
group whose names are visible in the whole group, so the functions of a group may call
each other, and in all later statements:

```lcs
{
  is-even(n) := n == 0 || is-odd(n - 1)
  is-odd(n) := n != 0 && is-even(n - 1)
  is-even(10)
}                                         // ⇒ true
```

A definition after an expression opens a new scope that extends to the end of the block,
so it sees the effects of the statements before it. Defining the same name twice in one
block is an error; a nested block may define a name of an outer block again (shadowing).
At the top level of a program, definitions can be repeated; the last one wins.

```lcs
{ x := 1; x := 2; x }                     // ⇒ error: `x` is defined twice in the same body
```

```lcs
{ x := 1; { x := 2; x } + x }             // ⇒ 3
```

`let` defines variables for a single expression; the definitions are evaluated in order
and may refer to the ones before them:

```lcs
let w := 3, h := w + 1 in w * h           // ⇒ 12
```

### Assignments

`=` assigns a new value to a variable that is already defined, to an element of a
collection, or to a member of a record or map. Assignments are expressions whose value is
void; they bind more loosely than all operators.

```lcs
counter := 0
counter = counter + 1
counter                                   // ⇒ 1
v := #[1, 2, 3]
v[0] = 10
v                                         // ⇒ #[10, 2, 3]
(lo, hi) := (1, 2)
(lo, hi) = (hi, lo)
[lo, hi]                                  // ⇒ [2, 1]
```

Assigning a variable that was never defined is an error:

```lcs
undefined-variable = 1                    // ⇒ error: unbound variable: undefined-variable
```

`=` is assignment and `==` is equality. Inside an argument list, an assignment needs
parentheses (`f((x = 1))`), since `f(x = 1)` looks like a keyword argument, which CS does
not have.

---

## 5. Functions

### Defining functions

A function definition lists its parameters in parentheses. The body is an expression,
usually a block:

```lcs
hypot(a, b) := sqrt(a * a + b * b)
describe(n) := {
  kind := if n < 0 then "negative" else "non-negative"
  n & " is " & kind
}
[hypot(3, 4), describe(-2)]               // ⇒ [5.0, "-2 is negative"]
```

Parameters may have default values, which makes them optional. Defaults are evaluated
when the function is called and may refer to the parameters before them. A last parameter
followed by `...` collects the remaining arguments in a list:

```lcs
greet(name, greeting = "Hello", mark = "!") := greeting & ", " & name & mark
[greet("Ann"), greet("Bob", "Hi")]        // ⇒ ["Hello, Ann!", "Hi, Bob!"]
box(w, h = w) := [w, h]
[box(2), box(2, 3)]                       // ⇒ [[2, 2], [2, 3]]
count(first, rest...) := 1 + length(rest)
count('a, 'b, 'c)                         // ⇒ 3
```

There are no keyword arguments. A function returns the value of its body; to return
several values, it returns them as a parenthesized list, which a definition or assignment
with parentheses receives:

```lcs
min-max(xs) := (apply(min, xs), apply(max, xs))
(smallest, largest) := min-max([3, 9, 1])
[smallest, largest]                       // ⇒ [1, 9]
```

### Anonymous functions

`params => body` creates an anonymous function (a lambda). A single parameter needs no
parentheses, and `=> body` is a function without parameters:

```lcs
add := (a, b) => a + b
inc := x => x + 1
answer := => 42
[add(1, 2), inc(1), answer()]             // ⇒ [3, 2, 42]
map(x => x * 10, [1, 2, 3])               // ⇒ [10, 20, 30]
```

Functions are values and close over the variables they refer to:

```lcs
make-counter() := {
  n := 0
  () => { n = n + 1; n }    // a line starting with `=>` would continue `n := 0`
}
tick := make-counter()
tick(); tick()                            // ⇒ 2
compose(f, g) := x => f(g(x))
compose(inc, x => x * 2)(5)               // ⇒ 11
```

### Calls

A call `f(a, b)` evaluates the function and the arguments and applies the function. A
space between the function and the parenthesis is allowed. An argument followed by `...`
is spread: the elements of the list are passed as separate arguments.

```lcs
nums := [3, 7, 2]
[max(nums...), max(1, nums..., 9)]        // ⇒ [7, 9]
```

When the only argument of a call is a comprehension ([section 9](#9-comprehensions)), the
brackets can be omitted; the comprehension is passed as a list:

```lcs
apply(`+`, [x * x for x in [1, 2, 3]])    // ⇒ 14
list->string(char-upcase(c) for c in "cs")  // ⇒ "CS"
```

All procedures of LispKit are called the same way, with their Scheme names:
`string->symbol("a")`, `char-upcase(c)`, `vector-ref(v, 0)`.

---

## 6. Operators

### Precedence

Operators from the lowest to the highest precedence:

| Operators | Associativity | Meaning |
|---|---|---|
| `\|\|` `or` `∨` | left | logical or |
| `&&` `and` `∧` | left | logical and |
| `not` | prefix | logical not |
| `==` `!=` `≠` | none | equality |
| `<` `<=` `>` `>=` `≤` `≥` | chained | ordering |
| `??` | right | default for void |
| `::` | right | pair construction |
| `&` | left | concatenation |
| `+` `-` `−` | left | addition, subtraction |
| `*` `/` `%` `mod` `rem` `×` `÷` | left | multiplication, division, remainder |
| `-` `−` `+` `!` `¬` | prefix | negation, logical not |
| `^` `**` | right | power |
| `f(x)` `xs[i]` `p.x` | postfix | call, index, member access |

Forms that start with a keyword, such as `if`, `let`, `while`, `for`, `try`, `throw`, and
anonymous functions extend as far to the right as possible. As operands, they need
parentheses: `1 + (if a then 2 else 3)`.

### Arithmetic

`+`, `-`, `*` and `/` work on all kinds of numbers. Exact numbers stay exact, so dividing
integers yields a fraction; combining an exact with an inexact number yields an inexact
one. `%` and `mod` return the remainder of a floored division (the sign of the divisor),
`rem` the remainder of a truncated division (the sign of the dividend). `^` and `**`
compute powers.

```lcs
[7 / 2, 7 / 2.0, 1/3 + 1/6]               // ⇒ [7/2, 3.5, 1/2]
[-7 % 3, -7 mod 3, -7 rem 3]              // ⇒ [2, 2, -1]
[2 ^ 10, 2 ^ -1, 2 ^ 3 ^ 2, 2 ** 0.5]     // ⇒ [1024, 1/2, 512, 1.4142135623730951]
```

`quotient`, `remainder`, `floor/`, `exact`, `inexact`, `round`, `sqrt` and the other
numeric procedures of Scheme are available as functions.

### Comparisons

`<`, `<=`, `>` and `>=` compare real numbers, strings (by Unicode code points), characters
and dates; comparing values of other kinds, such as a number with a string, is an error.
Comparisons can be chained: `a < b <= c` means `a < b && b <= c`, but evaluates `b` only
once.

```lcs
1 < 2 <= 2 < 3                            // ⇒ true
"apple" < "banana"                        // ⇒ true
1 < "a"                                   // ⇒ error: cannot compare 1 with "a"
```

`==` compares values structurally: numbers by numeric value (`1 == 1.0`), lists, vectors,
maps and tables element by element, and dates by the point in time they denote. `!=` is its
negation.

```lcs
[1 == 1.0, [1, [2]] == [1.0, [2]], #[1, 2] == #[1, 2], 1 != 2]  // ⇒ [true, true, true, true]
```

The Scheme predicates `eq?`, `eqv?` and `equal?` remain available; note that `equal?(1,
1.0)` is false.

### Logical operators

Only `false` is false; every other value, including `0`, `[]`, `""` and `{}`, is true.
`&&` and `||` evaluate their right operand only if needed and return the operand that
decided the result. `!` and `not` negate. `not` has a lower precedence than comparisons,
`!` a higher one:

```lcs
[if 0 then "true" else "false", if [] then "true" else "false"]  // ⇒ ["true", "true"]
[1 && 2, false || "default", false && 2]  // ⇒ [2, "default", false]
[not 1 == 2, !1 == 2]                     // ⇒ [true, false]
```

`and`, `or` and `not` are alternative spellings of `&&`, `||` and `!` with the
precedences given in the table.

### Default values

`a ?? b` is the value of `a`, unless `a` is void; then it is the value of `b`. As with
`&&` and `||`, the right operand is only evaluated if needed. Since looking up a missing
key of a map yields void, `??` supplies defaults for missing keys. Unlike `||`, it treats
`false`, `0` and `[]` as values:

```lcs
counts := ['a: 2]
counts['a] ?? 0                           // ⇒ 2
counts['b] ?? 0                           // ⇒ 0
counts.b ?? counts.c ?? 0                 // ⇒ 0
counts['b] = (counts['b] ?? 0) + 1        // adds a key or increments its count
[false ?? 1, {} ?? 1]                     // ⇒ [false, 1]
counts['a] ?? (throw "no count for a")    // ⇒ 2
```

`??` is right-associative and binds more tightly than comparisons, but less tightly than
arithmetic, so a sum needs parentheses: `(counts[k] ?? 0) + 1`.

### Pairs and concatenation

`::` constructs a pair, like `cons` in Scheme. It is right-associative, so `x :: xs`
prepends an element to a list, and `1 :: 2 :: [3]` is the list `[1, 2, 3]`.

```lcs
1 :: 2 :: [3]                             // ⇒ [1, 2, 3]
1 :: 2                                    // ⇒ 1 :: 2
```

`&` concatenates lists with lists, vectors with vectors, bytevectors with bytevectors and
tables with tables. In all other cases, it concatenates the *display forms* of its operands
as strings, which makes it convenient for building messages:

```lcs
[1, 2] & [3]                              // ⇒ [1, 2, 3]
"n = " & 42 & ", ok: " & true             // ⇒ "n = 42, ok: true"
```

---

## 7. Control flow

### Conditionals

`if c then a else b` evaluates `a` if `c` is true, otherwise `b`. Without `else`, the
value is void if `c` is false. `else if` chains conditions; a dangling `else` belongs to the
nearest `if`.

```lcs
classify(n) := if n < 0 then "negative" else if n == 0 then "zero" else "positive"
[classify(-1), classify(0), classify(5)]  // ⇒ ["negative", "zero", "positive"]
```

### Switch

`switch` compares a value with the labels of its cases using `==`, and evaluates the body
of the first case with a matching label. A case may have several labels. Without a
`default` case, the value of an unmatched switch is void.

```lcs
weekday(d) := switch d {
  case 'sat, 'sun: "weekend"
  case 'mon, 'tue, 'wed, 'thu, 'fri: "workday"
  default: "unknown"
}
[weekday('sun), weekday('tue), weekday('xyz)]  // ⇒ ["weekend", "workday", "unknown"]
```

`match` ([section 11](#11-pattern-matching)) is the more powerful relative of `switch`.

### While loops

`while c do body` evaluates `body` as long as `c` is true. Its value is void.

```lcs
n := 1
while n < 100 do n = n * 2
n                                         // ⇒ 128
```

`while c unless stop do body` binds `stop` to a function that ends the loop when it is
called:

```lcs
i := 0
while true unless stop do {
  i = i + 1
  if i == 5 then stop()
}
i                                         // ⇒ 5
```

### For loops

A `for` loop iterates over collections and numbers. Its value is void; to collect values,
use a comprehension ([section 9](#9-comprehensions)), which uses the same headers.

```lcs
out := []
for x in [1, 2, 3] do out = x :: out
out                                       // ⇒ [3, 2, 1]
```

`for x in coll` iterates over the elements of a list, vector, string, bytevector, map,
table, range or generator. `for (a, b) in coll` destructures pairs: the elements of a map
are its entries `(key :: value)`.

Numeric clauses count with `from`, an optional bound and an optional step `by`: `to`
includes the bound, `below` stops before it when counting up, `above` stops before it when
counting down. Without a bound, the loop counts forever, unless another clause ends it.
An explicit step clause `x = first then next` computes each value from the previous one.

```lcs
[i for i from 1 to 10 by 3]               // ⇒ [1, 4, 7, 10]
[i for i from 0 below 10 by 4]            // ⇒ [0, 4, 8]
[i for i from 10 above 0 by -3]           // ⇒ [10, 7, 4, 1]
[p for p = 1 then p * 2 while p < 100]    // ⇒ [1, 2, 4, 8, 16, 32, 64]
```

A header can have several clauses, separated by commas, which advance in parallel; the
loop ends as soon as one of them is exhausted. `while c` ends the loop when `c` becomes
false, `until c` when it becomes true, and a final `if c` skips the iterations for which
`c` is false:

```lcs
[[i, c] for i from 1, c in "abc"]         // ⇒ [[1, #\a], [2, #\b], [3, #\c]]
[x for x in [5, 3, 8, 1] until x == 8]    // ⇒ [5, 3]
[x for x in [1, 2, 3, 4, 5, 6] if even?(x)]  // ⇒ [2, 4, 6]
```

Like `while`, a for loop can bind a function that ends it: `for x in xs unless stop do …`.

```lcs
found := false
for x in [4, 7, 10, 13] unless stop do
  if x > 5 then { found = x; stop() }
found                                     // ⇒ 7
```

---

## 8. Collections

### Lists

Lists are written in brackets. They are Scheme lists: immutable chains of pairs, which
share structure when one list is built from another. `xs[i]` returns the element at index
`i`; all indices in CS start at 0.

```lcs
xs := [10, 20, 30]
[xs[0], length(xs), reverse(xs)]          // ⇒ [10, 3, [30, 20, 10]]
xs[3]                                     // ⇒ error: index 3 out of range
xs[0] = 1                                 // ⇒ error: lists are immutable
```

An element followed by `...` is spread into the list:

```lcs
[0, xs..., 40]                            // ⇒ [0, 10, 20, 30, 40]
```

The list procedures of Scheme work on CS lists: `length`, `append`, `reverse`, `map`,
`filter`, `list-tail`, `assoc`, `sort`, `iota` and many more.

```lcs
filter(odd?, iota(10))                    // ⇒ [1, 3, 5, 7, 9]
sort(`<`, [3, 1, 2])                      // ⇒ [1, 2, 3]
```

### Vectors

`#[…]` creates a vector. Vectors created by CS syntax are *growable* vectors of the
library `(lispkit gvector)`; they are mutable and support indexing and assignment. The
procedures for growable vectors, such as `gvector-add!`, need `import lispkit.gvector`.

```lcs
import lispkit.gvector
vs := #[1, 2, 3]
vs[1] = 20
gvector-add!(vs, 4)
vs                                        // ⇒ #[1, 20, 3, 4]
#[1] & #[2, 3]                            // ⇒ #[1, 2, 3]
```

### Bytevectors and strings

`#u8[…]` creates a bytevector, whose elements are integers from 0 to 255. Strings can be
indexed, too; their elements are characters:

```lcs
bytes := #u8[1, 2, 255]
[bytes[2], "hello"[1]]                    // ⇒ [255, #\e]
```

### Maps

A map associates keys with values: `[key: value, …]`. Keys and values are expressions;
symbol keys are quoted. `[:]` is the empty map. Maps are mutable hash tables. Keys are
compared like Scheme's `equal?`, so `1` and `1.0` are different keys.

```lcs
person := ['name: "Ada", 'born: 1815, "tags": ['math]]
person['name]                             // ⇒ "Ada"
person.born                               // ⇒ 1815
person.born = 1816
person['city] = "London"
person                                    // ⇒ ["tags": [math], born: 1816, city: "London", name: "Ada"]
void?(person['zip])                       // ⇒ true
person['zip] ?? "unknown"                 // ⇒ "unknown"
```

Looking up a key that a map does not contain yields void, as `m.k` does, so `??` supplies
a value for missing keys (see [Default values](#default-values)). Indexing lists, vectors and strings
out of range is an error.

The member access `m.k` is short for `m['k]`. It is convenient for maps that act as simple
objects, which may hold functions, too:

```lcs
shape := ['width: 3, 'height: 4, 'area: (w, h) => w * h]
shape.area(shape.width, shape.height)     // ⇒ 12
```

Iterating over a map yields its entries as pairs `key :: value`, in an unspecified order.
The hash table procedures of Scheme, such as `hashtable-contains?`, `hashtable-ref` (with
a default), `hashtable-delete!` and `hashtable-size`, work on maps:

```lcs
stock := ['apples: 3, 'pears: 0]
[hashtable-contains?(stock, 'kiwis), hashtable-ref(stock, 'kiwis, 0)]  // ⇒ [false, 0]
sort(`<`, [n for (fruit, n) in stock])    // ⇒ [0, 3]
```

### Quoted data

A quote before an identifier creates a symbol: `'red`. A quote before a list, map or
vector literal creates *data*: inside it, identifiers are symbols and nested collections
are data, too, so no further quotes are needed. `::` builds pairs, and parentheses group.

```lcs
'red                                      // ⇒ red
'[red, green, [1, "two"]]                 // ⇒ [red, green, [1, "two"]]
'[name: Ada, langs: [en, fr]]             // ⇒ [langs: [en, fr], name: Ada]
'[a :: b, (1 :: 2) :: 3]                  // ⇒ [a :: b, (1 :: 2) :: 3]
```

Quoted lists are constants; quoted maps and vectors are created fresh every time, since they
are mutable. A quote inside quoted data is an error, since identifiers already are
symbols there. `'(…)` quotes data written in Scheme syntax; symbols that are not CS
identifiers, such as `*`, are printed in backquotes:

```lcs
'(define (f x) (* x 2))                   // ⇒ [define, [f, x], [`*`, x, 2]]
```

---

## 9. Comprehensions

A comprehension builds a collection from a for header ([section 7](#for-loops)): the
element expression is followed by one or more headers. The bracket determines the kind of
collection:

```lcs
[x * x for x in [1, 2, 3, 4] if even?(x)]    // ⇒ [4, 16]
#[c for c in "abc"]                          // ⇒ #[#\a, #\b, #\c]
#u8[i * 2 for i from 1 to 3]                 // ⇒ #u8[2, 4, 6]
[n: n * n for n from 1 to 3]                 // ⇒ [1: 1, 2: 4, 3: 9]
```

Several headers nest; the last one varies fastest. A spread element appends lists, which
flattens one level:

```lcs
[[x, y] for x in [1, 2] for y in "ab"]    // ⇒ [[1, #\a], [1, #\b], [2, #\a], [2, #\b]]
[ys... for ys in [[1, 2], [], [3]]]       // ⇒ [1, 2, 3]
```

---

## 10. Records and datatypes

### Records

`record` defines a record type with named fields. `record Point(x, y)` defines the
constructor `Point`, the predicate `Point?` and the type `<Point>`. Fields are read with
`p.x`; only fields marked `mutable` can be assigned.

```lcs
record Point(x, mutable y)
p := Point(1, 2)
p.y = 5
[p.x + p.y, Point?(p), Point?(42)]        // ⇒ [6, true, false]
p                                         // ⇒ Point(1, 5)
p.x = 0                                   // ⇒ error: cannot modify immutable field x
```

`extends` derives a record type from another one. The constructor of the derived type
takes the fields of the parent first, and its values also satisfy the parent's predicate:

```lcs
record Point3(z) extends <Point>
q := Point3(1, 2, 3)
[q.x, q.z, Point?(q)]                     // ⇒ [1, 3, true]
```

Record constructors can also be used as patterns ([section 11](#11-pattern-matching)).

### Datatypes

A `datatype` defines an algebraic datatype: a type whose values are built by one of
several variants. Each variant defines a constructor of the same name; a variant without
parameters is still written with parentheses. `where` attaches an invariant, which the
constructor checks.

```lcs
datatype Shape {
  case Circle(radius) where radius > 0
  case Rect(width, height)
  case Group(shapes)
}
s := Rect(2, 3)
[s, s.width, Shape?(s)]                   // ⇒ [Rect(2, 3), 2, true]
Circle(-1)                                // ⇒ error: invalid invariant
```

Datatype values are immutable. Their parameters can be read with the member access, as in
`s.width`, but they are usually taken apart with `match`.

`pattern` defines a derived pattern: a name for a combination of constructors, which acts
both as a constructor and as a pattern. Like in all patterns, each variable can occur only
once:

```lcs
pattern Strip(len) := Rect(len, 1)
Strip(4)                                  // ⇒ Rect(4, 1)
```

---

## 11. Pattern matching

`match` compares a value with the patterns of its cases in order and evaluates the body
of the first case whose pattern matches. The variables of the pattern are bound in the
body. A case can have several patterns (alternatives), which must bind the same
variables, and a guard `if c`. Without a `default` case, a value that matches no case is an
error.

```lcs
area(s) := match s {
  case Circle(r): 3 * r ^ 2
  case Rect(w, h): w * h
  case Group(shapes): apply(`+`, map(area, shapes))
}
area(Group([Circle(1), Rect(2, 3), Strip(4)]))  // ⇒ 13
match 5 { case 1: "one" }                 // ⇒ error: no matching case for 5
```

The patterns:

| Pattern | Matches |
|---|---|
| `x` | any value, and binds it to `x` |
| `_` | any value |
| `42`, `"s"`, `#\c`, `true`, `-1` | the literal; compared with `equal?`, so `0` does not match `0.0` |
| `'sym`, `'(a b)` | the quoted symbol or datum |
| `(e)` | the value of the expression `e` |
| `[]`, `[p1, p2]` | lists with exactly these elements |
| `[p1, rest...]`, `[xs...]` | lists with at least these elements; `rest` binds the remaining list |
| `p1 :: p2` | pairs, e.g. a non-empty list with head `p1` and tail `p2` |
| `Node(p1, p2)` | values of a datatype variant, a record type or a derived pattern |
| `p as x` | values matching `p`, and binds the whole value to `x` |

```lcs
limit2 := 100
describe-value(x) := match x {
  case []: "empty"
  case [a]: "one element: " & a
  case [a, b, rest...] if a == b: "starts with a pair of " & a
  case 0, 0.0: "zero"
  case 'yes, "yes", true: "affirmative"
  case (limit2): "the limit"
  case Point(px, _) as pt: "a point with x = " & px
  case h :: t: "starts with " & h
  default: "something else"
}
[describe-value([]), describe-value([7]), describe-value([1, 1, 2])]
                                          // ⇒ ["empty", "one element: 7", "starts with a pair of 1"]
[describe-value(0.0), describe-value("yes"), describe-value(100)]
                                          // ⇒ ["zero", "affirmative", "the limit"]
[describe-value(Point(5, 6)), describe-value([1, 2]), describe-value(#\x)]
                                          // ⇒ ["a point with x = 5", "starts with 1", "something else"]
```

A pattern variable can occur only once in a pattern; to test that two parts are equal,
use a guard, as the third case above does.

---

## 12. Errors

### Raising and handling errors

`error(message, irritants…)` raises an error object. `$0`, `$1`, … in the message are
replaced by the irritants. `throw e` raises any value. `try e catch x => h` evaluates `e`; if it
raises a value, the value is bound to `x` and the handler `h` is evaluated instead. A
catch clause can have a guard `if c`; the first clause whose guard holds handles the value,
and if none does, the value is raised again. `finally f` is evaluated whenever control
leaves the try expression, normally or by an error.

```lcs
safe-div(a, b) := try a / b catch e => inf
safe-div(1, 0)                            // ⇒ inf
try error("bad value $0", 42) catch e => error-object-message(e)  // ⇒ "bad value 42"
try error("bad value $0", 42) catch e => error-object-irritants(e)  // ⇒ [42]
try throw 404 catch e if string?(e) => "a string" catch e if number?(e) => "code " & e  // ⇒ "code 404"
```

```lcs
events := []
try 1 / 0 catch e => 'failed finally events = 'cleaned :: events  // ⇒ failed
events                                    // ⇒ [cleaned]
```

The predicates and accessors for error objects are those of Scheme: `error-object?`,
`error-object-message` and `error-object-irritants`. A raised value that is not handled
ends the program with an error message.

### Error messages

Syntax errors are reported with their position and, where possible, with a suggestion for
a fix:

```lcs
[for x in [1, 2] do x]                    // ⇒ error: a for loop is not a collection element; use a comprehension
```

Runtime errors are the errors of LispKit; they carry no CS source position.

---

## 13. Tables

A table is an immutable two-dimensional collection with named columns, such as a sheet of
data. Tables are data frames of LispKit's library `(lispkit data-frame)`. A table literal
lists the column names, then the rows, separated by `;`:

```lcs
people := #table[name, age: integer; "Alice", 34; "Bob", {}; "Carol", 27]
people                                    // ⇒ #table[name, age; "Alice", 34; "Bob", {}; "Carol", 27]
```

A column name can be followed by a column type: `integer`, `double`, `boolean`, `string`,
`date`, `data`, `array` or `object`. Columns without a type get one inferred from their
values. `{}` (void) denotes a missing value. `false` is only allowed in boolean columns.

`t[i]` returns row `i` as a list, and `t.name` or `t["name"]` returns a column as a
vector. Iterating over a table yields its rows.

```lcs
people[0]                                 // ⇒ ["Alice", 34]
people.name                               // ⇒ #["Alice", "Bob", "Carol"]
[row[0] for row in people if row[1] != {} && row[1] > 30]  // ⇒ ["Alice"]
```

Rows can also be produced by a comprehension whose elements are lists:

```lcs
#table[n, square; [i, i * i] for i from 1 to 3]  // ⇒ #table[n, square; 1, 1; 2, 4; 3, 9]
```

`&` appends tables with the same columns. [Library.md](Library.md#tables) describes the
procedures for tables, such as `table-filter`, `table-select` and `table-sort`:

```lcs
table-sort(people, "name" :: 'descending)  // ⇒ #table[name, age; "Carol", 27; "Bob", {}; "Alice", 34]
```

---

## 14. Dates

A date literal `#date[…]` contains an ISO 8601 date, optionally followed by a time and a
time zone. Without a time, the time is 00:00; without a time zone, the time zone of the
device is used when the literal is evaluated. `Z` stands for UTC; other time zones are
written with their identifiers.

```
#date[2024-01-15]                       January 15, 2024, 00:00, local time
#date[2024-01-15T10:30]                 10:30, local time
#date[2024-01-15T10:30:05.25Z]          10:30:05.25 UTC
#date[2024-01-15 Europe/Zurich]         00:00 in Zurich
```

Dates are date-time values of LispKit's library `(lispkit date-time)`, whose procedures
work with them. Comparisons and `==` compare dates by the point in time they denote:

```lcs
release := #date[2024-01-15T10:30Z]
[date-time-year(release), date-time-month(release), date-time-hour(release)]  // ⇒ [2024, 1, 10]
release < #date[2024-01-16Z]              // ⇒ true
#date[2024-01-15T11:30 Europe/Zurich] == release  // ⇒ true
```

---

## 15. Spreadsheet references

When a host application enables spreadsheet references, which it does for cell
formulas, CS has additional syntax for cells and ranges:

| Syntax | Meaning |
|---|---|
| `A1`, `$B$3` | the value of a cell; `$` marks absolute coordinates for copying formulas |
| `A1:C9` | a range of cells |
| `B*`, `*3`, `B*:D*` | whole columns and rows |
| `Data.B2`, `Data.A1:A9` | cells and ranges of another sheet |
| `self` | the current sheet |
| `Data.Sales` | the named table `Sales` of a sheet |
| `#REF` | an invalid reference, to cells that were deleted or lie off the sheet; reading it is an error |

```
B2 * C2                                 the product of two cells
apply(`+`, range-values(B2:B9))         the sum of a range
if void?(C4) then 0 else C4             an empty cell as 0
```

[Sheets.md](Sheets.md) describes sheets, the evaluation of formulas and their
dependencies, and formulas written in Scheme syntax (`#=`).

---

## 16. Printing values

LispKit CS writes values in CS syntax, so a printed value can usually be read back as a
literal:

| Value | Written as |
|---|---|
| numbers | `42`, `1/3`, `2.5`, `1 + 2i`, `inf`, `nan` |
| booleans, characters | `true`, `false`, `#\a`, `#\space` |
| strings | `"tab:\t"` |
| symbols | `name`, `` `hello world` `` |
| lists, pairs | `[1, 2, 3]`, `1 :: 2`, `1 :: 2 :: 3` |
| vectors, bytevectors | `#[1, 2]`, `#u8[1, 2]` |
| maps | `[a: 1, "b": 2]`, `[:]` |
| void | `{}` |
| multiple values | `(1, 2)` |
| records, datatype values | `Point(1, 2)`, `Rect(2, 3)` |
| tables | `#table[name, age; "Alice", 34]` |
| dates | `#date[2024-01-15T10:30Z]` |
| procedures | `#<procedure car>` |

Symbols, also inside collections, are written without a quote. Map entries are sorted by
key, so printed maps are stable.

`cs-write(x)` writes a value in this form; `cs-display(x)` writes strings and characters
without quotes and void as nothing, so it is meant for output to users. Both take an
optional port. `cs-string(x)` returns the display form as a string; `&` uses it to convert
its operands.

```lcs
cs-string([1, "two", 'three])             // ⇒ "[1, \"two\", three]"
cs-string("text") & "|" & cs-string({}) & "|"  // ⇒ "text||"
```

The Scheme procedures `write`, `display` and `newline` are available, too; `write` and
`display` use Scheme syntax.

---

## 17. Working with Scheme

### One language underneath

Every CS construct translates into a Scheme expression, and the two syntaxes share all
values and definitions:

| CS | Scheme |
|---|---|
| `x := 1` | `(define x 1)` |
| `f(x) := x + 1` | `(define (f x) (+ x 1))` |
| `x => x * 2` | `(lambda (x) (* x 2))` |
| `[1, 2]` | `(list 1 2)` |
| `#[1, 2]` | a growable vector, `(gvector 1 2)` |
| `['a: 1]` | an `equal?` hash table |
| `x :: xs` | `(cons x xs)` |
| `if c then a else b` | `(if c a b)` |
| `try e catch x => h` | `(guard (x (#t h)) e)` |

A CS function is a Scheme procedure, a CS list is a Scheme list, and a CS record is a
LispKit record, so CS code can call any LispKit library and Scheme code can call CS code.
The forms generated by CS refer to the CS core environment, so redefining a name such as
`list` or `+` in a program does not change the meaning of `[1, 2]` or of the `+` operator:

```lcs
{ list := 5; [1, 2] }                     // ⇒ [1, 2]
```

This protection only covers the code that CS generates. Scheme code embedded with `@(…)`
or loaded from Scheme files resolves names in the environment it runs in, so a CS
definition of a name such as `` `if` `` or `list` changes what that name means there.

### Scheme code in CS

`@(…)` embeds a Scheme expression, which is evaluated as it is:

```lcs
@(let loop ((i 0) (acc '())) (if (= i 3) acc (loop (+ i 1) (cons i acc))))  // ⇒ [2, 1, 0]
```

### Loading files

`cs-load("file.lcs")` loads a CS file and evaluates its statements in the current
environment; Scheme's `load("file.scm")` loads a Scheme file. Since both syntaxes share
the environment, a program can combine files written in either.

### Formatting and converting code

The REPL tool (`lispkit-cs --format`, `--to-lispkit`, `--to-cs`), the sample app CS
Sheets and the framework (`CSContext.format`, `CSContext.convert`) format CS code and
convert it between CS and LispKit syntax.

**Formatting** prints a CS program in a standard layout: two spaces per indentation level,
lines of at most 92 characters, one statement per line and no semicolons at the ends of
lines. It keeps what the author chose: comments, blank lines (several become one),
parentheses, `@(…)`, and the spelling of literals and operators (`#x1F`, `≤`). A comment
inside an expression moves to its own line before the statement or element that contains
it. A program with syntax errors is not formatted.

**CS to LispKit syntax** prints the Scheme code that the program translates to, made
readable: names are not qualified, sums and string concatenations are flattened, `if`
chains become `cond`, sequences of definitions become `let*`, `match` stays `match`, and
the libraries of the names the translation uses are added to the imports, so the result
runs on its own. Comments are kept: `// c` becomes `;; c` and `/* c */` becomes `#| c |#`.
For loops, comprehensions, spreads and table literals have no readable Scheme form; they
are converted to their full translation, which runs the same, with a warning.

**LispKit syntax to CS** reads the code with LispKit's reader and writes the corresponding
CS code: definitions, calls, operators (`(= a b)` becomes `a == b` and `(< a b)` becomes
`a < b`, while `(equal? a b)` stays the call `equal?(a, b)`), `if`/`cond`/`when`, `let` forms, named `let` (a local function), `guard` (`try`/`catch`),
`match`, records and datatypes. `(current-sheet)` becomes `self` and `(table-ref S 'T)`
becomes `S.T`. A form that has no CS equivalent, such as a macro definition, is embedded
with `@(…)` and reported with a warning. Comments are kept; a comment inside a form moves to
the line before the statement.

For formulas, both conversions are exact inverses:

```
=B10 * (1 + B4)                  #=(* B10 (+ 1 B4))
=sum(A1:A3) / count(Data.B*)     #=(/ (sum A1:A3) (count Data.B*))
```

### Using CS in an application

Applications embed CS with the Swift framework `LispKitCS`: a `CSContext` parses,
translates and evaluates CS code on top of a LispKit context. The framework documentation
and the [README](../README.md#using-lispkitcs-in-an-app) describe the API.

---

## 18. Quick reference

```
// Definitions                          // Control flow
x := 1                                  if c then a else b
f(a, b = 2, rest...) := a + b           switch x { case 1, 2: a; default: b }
(q, r) := floor/(7, 2)                  match v { case [a, b]: a; case _: 0 }
record P(x, mutable y) extends <Q>      while c unless stop do body
datatype T { case A(); case B(x) }      for x in xs, i from 0 while c if p do body
pattern P2(x) := B(B(x))                try e catch err if c => h finally f
let a := 1, b := 2 in a + b             throw e

// Assignment                           // Functions
x = 2                                   (a, b) => a + b
v[i] = x;  m.k = x;  (a, b) = (b, a)    x => x + 1;  => 42
                                        f(a, xs...)
// Collections
[1, 2, xs...]   #[1, 2]   #u8[1, 2]     // Operators, by increasing precedence
[k: v]   [:]   'sym   '[a, b: c]        ||  &&  not  ==  <  ??  ::  &  +  *  -x  ^
#table[a, b: integer; 1, 2; 3, 4]       f(x)  xs[i]  p.x
#date[2024-01-15T10:30Z]   @(scheme)

// Comprehensions
[f(x) for x in xs if p(x)]   #[…]   #u8[…]   [k: v for (k, v) in m]
```
