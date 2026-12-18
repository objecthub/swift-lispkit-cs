// N-queens problem
//
// Computes all ways of placing n queens on an n×n chess board such that no queen attacks
// another one. Prints the number of solutions for boards of size 4 to 8 and the solutions
// for n = 6.
//
// Port of LispKit's example `Queens.scm`.
//
// Shows: records, recursive functions with nested definitions, `if`/`else if` chains,
// `match` on lists, numeric for loops and the `::` operator.

import lispkit.base

// A queen at a column and a row of the board
record Queen(column, row)

// Two queens attack each other if they share a column, a row or a diagonal
attacks?(a, b) :=
  a.column == b.column || a.row == b.row ||
  abs(a.column - b.column) == abs(a.row - b.row)

// A queen is safe if none of the queens already placed attacks it
safe?(q, placed) := match placed {
  case []: true
  case p :: rest: !attacks?(q, p) && safe?(q, rest)
}

// Returns all solutions for a board of size n. `place` tries square (x, y) for the queen
// of column x, given the queens `placed` so far and the solutions found so far.
queens(n) := {
  place(x, y, placed, solutions) :=
    if y >= n then solutions                               // all rows of column x tried
    else if x >= n then reverse(placed) :: solutions       // a queen in every column
    else if safe?(Queen(x, y), placed) then
      place(x, y + 1, placed, place(x + 1, 0, Queen(x, y) :: placed, solutions))
    else place(x, y + 1, placed, solutions)
  place(0, 0, [], [])
}

// Prints a board with an `x` for every queen
print-board(n, solution) := {
  for y from 0 below n do {
    for x from 0 below n do
      display(if any?(q => q.column == x && q.row == y, solution) then " x" else " .")
    newline()
  }
  newline()
}

for n from 4 to 8 do display(length(queens(n)) & " solutions for n = " & n & "\n")
newline()
for solution in queens(6) do print-board(6, solution)
