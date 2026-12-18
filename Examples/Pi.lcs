// Digits of pi
//
// Computes decimal digits of pi with a spigot algorithm that only uses exact integer
// arithmetic, and checks the result against the floating-point constant `pi`.
//
// Port of LispKit's example `Pi.scm`.
//
// Shows: exact big integers, `floor-quotient`, multiple-value assignment, numeric for
// loops, comprehensions, spread arguments and verbatim identifiers.

import lispkit.base

// Returns a list with 3 followed by the first `n` decimal digits of pi
pi-digits(n) := {
  (q, r, t) := (1, 180, 60)
  digits := []
  for i from 2 to n + 2 do {
    u := 3 * (3 * i + 1) * (3 * i + 2)
    y := floor-quotient(q * (27 * i - 12) + 5 * r, 5 * t)
    digits = y :: digits
    // The three variables are updated simultaneously from their old values
    (q, r, t) = (10 * q * i * (2 * i - 1), 10 * u * (q * (5 * i - 2) + r - y * t), t * u)
  }
  reverse(digits)
}

// Returns pi with `n` decimal digits as a string
pi-string(n) := {
  digits := pi-digits(n)
  string-append(number->string(car(digits)), ".",
                [number->string(d) for d in cdr(digits)]...)
}

display(pi-string(100) & "\n")

// The first 15 digits agree with the floating-point value of pi
display("matches pi: " & (abs(string->number(pi-string(15)) - pi) < 1e-14) & "\n")

// How often does each digit occur among the first 500 decimal digits?
counts := make-vector(10, 0)
for d in cdr(pi-digits(500)) do counts[d] = counts[d] + 1
display("digit counts: " & vector->list(counts) & "\n")
display("total: " & apply(`+`, vector->list(counts)) & "\n")
