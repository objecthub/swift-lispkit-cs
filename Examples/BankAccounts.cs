// Bank accounts
//
// A small bank: accounts with a transaction history, savings accounts that earn
// interest, transfers that fail if the balance is too low, and monthly statements.
//
// Shows: records with mutable fields, record inheritance with `extends`, member access
// and assignment, records as patterns in `match`, records as exceptions with `throw` and
// `try`/`catch`/`finally`, maps, date literals, date arithmetic and comparisons, exact
// rationals, `let ... in` and sorting with lambdas.

import lispkit.base

record Transaction(date, amount, memo)
record Account(number, owner, mutable balance, mutable history)
record SavingsAccount(rate) extends <Account>

// Errors are records, too
record InsufficientFunds(account, amount)
record UnknownAccount(number)

// All accounts, by number
accounts := [:]
next-number := 1001

open-account(owner, rate = false) := {
  number := next-number
  next-number = next-number + 1
  account := if rate then SavingsAccount(number, owner, 0, [], rate)
             else Account(number, owner, 0, [])
  accounts[number] = account
  account
}

lookup(number) := multi-ref(accounts, number, false) || (throw UnknownAccount(number))

// Adds `amount` (negative for a withdrawal) to the balance and records it
book(account, date, amount, memo) := {
  if account.balance + amount < 0 then throw InsufficientFunds(account, -amount)
  account.balance = account.balance + amount
  account.history = Transaction(date, amount, memo) :: account.history
}

transfer(date, from, to, amount) :=
  let source := lookup(from), target := lookup(to) in {
    book(source, date, -amount, "transfer to " & to)
    book(target, date, amount, "transfer from " & from)
  }

// Interest for one month, for savings accounts only
add-interest(date) := for (_, account) in accounts do match account {
  case SavingsAccount(_, _, balance, _, rate):
    book(account, date, round(balance * rate / 12 * 100) / 100, "interest")
  default: {}
}

// Prints the transactions of an account from date `start` up to `end` (exclusive)
print-statement(account, start, end) := {
  display("Statement of account " & account.number & " (" & account.owner & ")")
  display(if SavingsAccount?(account) then ", savings at " & account.rate * 100 & "%\n"
          else "\n")
  for t in reverse(account.history) if start <= t.date < end do
    display("  " & t.date & "  " & pad(t.amount, 9) & "  " & t.memo & "\n")
  display("  balance: " & account.balance & "\n\n")
}

// Formats a number right-aligned in a field of `width` characters
pad(x, width) := {
  s := number->string(x)
  make-string(max(0, width - string-length(s)), #\space) & s
}

alice := open-account("Alice")
// Exact rationals avoid rounding errors: Bob's savings account earns 3/100 = 3% a year
bob := open-account("Bob", 3/100)

// Transactions of the first quarter, one week apart
day := #date[2026-01-05]
for week from 1 to 12 do {
  book(alice, day, 500, "salary")
  if week % 4 == 0 then transfer(day, alice.number, bob.number, 800)
  if week % 2 == 1 then book(alice, day, -120, "groceries")
  day = date-time-add(day, 7)
  if date-time-day(day) <= 7 then add-interest(day)
}

print-statement(alice, #date[2026-01-01], #date[2026-02-01])
print-statement(bob, #date[2026-01-01], #date[2026-04-01])

// Errors: a transfer that is too large, and a transfer to an unknown account
log := []
for (to, amount) in [bob.number :: 1000000, 9999 :: 10, bob.number :: 10] do
  try {
    transfer(#date[2026-04-01], alice.number, to, amount)
    display("transferred " & amount & " to " & to & "\n")
  } catch e if InsufficientFunds?(e) =>
    display("insufficient funds for " & e.amount & " in account " & e.account.number & "\n")
  catch e if UnknownAccount?(e) =>
    display("unknown account " & e.number & "\n")
  finally log = ("transfer of " & amount) :: log

display("log: " & reverse(log) & "\n")

// All accounts, the largest balance first
for a in sort((a, b) => a.balance > b.balance, [a for (_, a) in accounts]) do
  display(a.owner & ": " & a.balance & "\n")
display("total: " & apply(`+`, [a.balance for (_, a) in accounts]) & "\n")
