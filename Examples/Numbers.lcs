// Fun with numbers
//
// Prime numbers, perfect numbers, the Collatz sequence, Fibonacci numbers and a tour of
// the numeric tower: exact integers of any size, exact rationals, floating-point numbers
// and complex numbers.
//
// Shows: all kinds of for loops (`from`/`to`/`below`/`above`/`by`, `while`, `until`,
// `if` filters, explicit steps, parallel clauses), comprehensions for lists, vectors and
// bytevectors, generator arguments, `while` with a break procedure, comparison chains,
// the operators `%`, `mod`, `rem`, `^` and their Unicode spellings, and imports with
// modifiers.

import lispkit.base, (srfi.1 only fold, take-while), (lispkit.math.util prefix util-)

// Operators are not procedures; the procedure `+` is written as the verbatim identifier
// `+` in backquotes
sum(xs) := fold(`+`, 0, xs)

// ---- Primes ----------------------------------------------------------------------------

// The sieve of Eratosthenes, with a bytevector of flags
primes-up-to(n) := {
  flags := make-bytevector(n + 1, 1)
  flags[0] = 0; flags[1] = 0
  for i from 2 while i * i <= n do
    if flags[i] == 1 then for j from i * i to n by i do flags[j] = 0
  [i for i from 2 to n if flags[i] == 1]
}

primes := primes-up-to(100)
display("primes below 100: " & primes & "\n")
display("twin primes: " & [[p, q] for p in primes, q in cdr(primes) if q - p == 2] & "\n")
display("sum of the primes below 100: " & sum(primes) & "\n")
display("sum of their squares: " & sum(p ^ 2 for p in primes) & "\n")

// ---- Divisors and perfect numbers ------------------------------------------------------

// The proper divisors of n. Divisors come in pairs d and n / d, so it suffices to test
// the numbers up to the square root of n.
divisors(n) := {
  small := [d for d from 1 while d * d <= n if n % d == 0]
  large := [n / d for d in reverse(small) if d != 1 && d * d != n]
  small & large
}
perfect?(n) := sum(divisors(n)) == n

display("divisors of 360: " & divisors(360) & "\n")
display("perfect numbers below 10000: " & [n for n from 2 to 10000 if perfect?(n)] & "\n")

// ---- Collatz sequences -----------------------------------------------------------------

// The sequence n, n / 2 or 3n + 1, ..., 1
collatz(n) := [k for k = n then (if even?(k) then k / 2 else 3 * k + 1) until k == 1] & [1]

display("collatz(27) has " & length(collatz(27)) & " elements and a maximum of " &
        apply(max, collatz(27)) & "\n")

// The first number whose sequence has more than 100 elements, found with a loop that is
// left with the break procedure `found`
first-long := {
  n := 1
  while true unless found do {
    if length(collatz(n)) > 100 then found()
    n = n + 1
  }
  n
}
display("first sequence with more than 100 elements: collatz(" & first-long & ")\n")

// ---- Fibonacci numbers -----------------------------------------------------------------

// The first `n` Fibonacci numbers. The two clauses advance in parallel and the loop ends
// when the first one does; `p` is a pair of two consecutive Fibonacci numbers.
fibonacci(n) := #[car(p) for i from 0 below n, p = (0 :: 1) then (cdr(p) :: car(p) + cdr(p))]

display("fibonacci numbers: " & fibonacci(15) & "\n")
display("fib(300) = " & {
  (a, b) := (0, 1)
  for i from 1 to 300 do (a, b) = (b, a + b)
  a
} & "\n")

// Fibonacci numbers below 1000 that are divisible by 3, largest first
display("divisible by 3: " &
        [f for f in reverse(take-while(f => f < 1000, vector->list(fibonacci(30))))
           if f mod 3 == 0] & "\n")

// Counting down
display("countdown: " & [i for i from 10 above 0 by -2] & "\n")

// ---- The numeric tower -----------------------------------------------------------------

display("2 ^ 100 = " & 2 ^ 100 & "\n")
display("1/3 + 1/6 = " & 1/3 + 1/6 & ", as a float: " & inexact(1/3 + 1/6) & "\n")
display("1 / 3.0 = " & 1 / 3.0 & "\n")
display("-7 % 3 = " & -7 % 3 & ", -7 mod 3 = " & (-7 mod 3) & ", -7 rem 3 = " & (-7 rem 3) &
        "\n")
display("-2 ^ 2 = " & -2 ^ 2 & ", 2 ^ -1 = " & 2 ^ -1 & ", 2 ^ 3 ^ 2 = " & 2 ^ 3 ^ 2 & "\n")
display("(1 + 2i) × (3 − 4i) = " & (1 + 2i) × (3 − 4i) & ", sqrt(-4) = " & sqrt(-4) & "\n")
display("#xFF = " & #xFF & ", #b1010 = " & #b1010 & ", 1e3 = " & 1e3 & "\n")
display("inf > 10 ^ 300: " & (inf > 10 ^ 300) & ", nan == nan: " & (nan == nan) & "\n")
display("1 == 1.0: " & (1 == 1.0) & ", [1, 2] == [1.0, 2]: " & ([1, 2] == [1.0, 2]) & "\n")
display("0 ≤ 5 < 10 ≠ 11: " & (0 ≤ 5 < 10 ≠ 11) & "\n")
display("gcd and lcm of 12 and 18: " & [gcd(12, 18), lcm(12, 18)] & "\n")
display("prime?(97), prime?(91): " & [util-prime?(97), util-prime?(91)] & "\n")

// Bytevector comprehension: the bytes of a string, and the string back
bytes := #u8[char->integer(c) for c in "LispKit CS"]
display("bytes: " & bytes & "\n")
display("string: " & list->string([integer->char(b) for b in bytes]) & "\n")
