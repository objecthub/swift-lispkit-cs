// Spell numbers
//
// `spell(n)` returns the English words for an integer, e.g. `spell(4377901047)` is
// "four billion, three hundred and seventy-seven million, nine hundred and one thousand,
// forty-seven". The algorithm is based on the Racket solution of the Rosetta Code task
// "Number names".
//
// Port of LispKit's example `SpellNumbers.scm`.
//
// Shows: vectors and lists, local functions, multiple values, lambdas, `match` with cons
// patterns, `throw` and `try`/`catch`, big integers.

import lispkit.base

smalls := #["zero", "one", "two", "three", "four", "five", "six", "seven", "eight",
            "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen",
            "sixteen", "seventeen", "eighteen", "nineteen"]

tens := #["zero", "ten", "twenty", "thirty", "forty", "fifty", "sixty", "seventy",
          "eighty", "ninety"]

larges := ["thousand", "million", "billion", "trillion", "quadrillion", "quintillion",
           "sextillion", "septillion", "octillion", "nonillion", "decillion"]

spell(n) := {
  // Spells `n` as a multiple of `unit`, followed by the spelled remainder, if any
  step(unit, unit-name, separator, spell-multiple) := {
    (q, r) := truncate/(n, unit)
    s := if unit-name == "" then spell-multiple(q) else spell-multiple(q) & " " & unit-name
    if r == 0 then s else s & separator & spell(r)
  }
  // Finds the largest unit (a thousand, a million, ...) that is not larger than `n`
  scale(unit, names) := match names {
    case []: throw "number too big: " & n
    case name :: rest: if n < unit * 1000 then step(unit, name, ", ", spell)
                       else scale(unit * 1000, rest)
  }
  if n < 0 then "minus " & spell(-n)
  else if n < 20 then smalls[n]
  else if n < 100 then step(10, "", "-", q => tens[q])
  else if n < 1000 then step(100, "hundred", " and ", spell)
  else scale(1000, larges)
}

for n in [0, 7, 13, 42, -85, 100, 999, 1001, 20260, 4377901047, 2 ^ 64] do
  display(n & ": " & spell(n) & "\n")

display(try spell(10 ^ 40) catch e => "error: " & e)
newline()
