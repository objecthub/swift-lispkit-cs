// Coroutines with continuations
//
// Cooperative threads implemented with first-class continuations: `spawn` adds a thread
// to a queue, `yield` passes control to the next thread in the queue and `quit` ends the
// current thread. Three threads share a counter and take turns decrementing it.
//
// Port of LispKit's example `Coroutines.scm` (originally written by Matt Might).
//
// Shows: `call/cc`, lambdas without parameters, `while` loops, global state and
// `if` without `else`.

import lispkit.base

// The continuations of the threads that wait for their turn
thread-queue := []

// The continuation that ends `start-threads`
halt := false

// Returns the continuation of its call. When that continuation is called with a value
// later, the call returns again, this time with that value.
current-continuation() := call/cc(cc => cc(cc))

// Adds a thread running `thunk` to the queue
spawn(thunk) := {
  cc := current-continuation()
  if procedure?(cc) then thread-queue = thread-queue & [cc]
  else { thunk(); quit() }
}

// Passes control from the current thread to the next one
yield() := {
  cc := current-continuation()
  if procedure?(cc) && pair?(thread-queue) then {
    next := car(thread-queue)
    thread-queue = cdr(thread-queue) & [cc]
    next('resume)
  }
}

// Ends the current thread and continues with the next one
quit() :=
  if pair?(thread-queue) then {
    next := car(thread-queue)
    thread-queue = cdr(thread-queue)
    next('resume)
  } else halt()

// Runs the threads in the queue until all of them have quit
start-threads() := {
  cc := current-continuation()
  if cc then {
    halt = => cc(false)
    quit()
  }
}

counter := 10

make-coroutine(name) := => while true do {
  if counter < 0 then {
    display("quitting thread " & name & "\n")
    quit()
  }
  display("in thread " & name & "; counter = " & counter & "\n")
  counter = counter - 1
  yield()
}

spawn(make-coroutine('a))
spawn(make-coroutine('b))
spawn(make-coroutine('c))
start-threads()
display("all threads have quit\n")
