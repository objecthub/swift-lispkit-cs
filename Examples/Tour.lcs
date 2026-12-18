// A tour of LispKit CS
//
// A walk through the syntax of LispKit CS, section by section. Every line of output
// shows an expression and its value, written by the CS printer. The other examples in
// this directory show the same features in larger programs.

// Modifiers apply from left to right: `s1-first` and `s1-last` are `first` and `last`
// of SRFI 1
import lispkit.base, (srfi.1 only fold), (srfi.1 only first, last prefix s1-)

// Prints the text of an expression and its value in CS syntax
show(label, value) := {
  display(string-pad-right(label, #\space, max(36, string-length(label) + 2)))
  cs-write(value)
  newline()
}

section(title) := display("\n// " & title & "\n")

// Returns the written form of `x`; `cs-write` takes an optional port
written(x) := {
  port := open-output-string()
  cs-write(x, port)
  get-output-string(port)
}

// ---- Literals --------------------------------------------------------------------------
section("Literals")
show("42, -7, 1/3, 2.5e3", [42, -7, 1/3, 2.5e3])
show("#xFF, #b101, #e1.5, 2i", [#xFF, #b101, #e1.5, 2i])
show("true, false, #\\a, #\\space", [true, false, #\a, #\space])
show("\"tab:\\t, quote:\\\"\"", "tab:\t, quote:\"")
show("\"a long \\ (line break) string\"", "a long \
                                    string")
show("'symbol, '`hello world`", ['symbol, '`hello world`])
show("'(1 (2 . 3) \"s\" #(4))", '(1 (2 . 3) "s" #(4)))
show("#date[2026-07-04T12:30Z]", #date[2026-07-04T12:30Z])
show("{}", {})

// ---- Operators -------------------------------------------------------------------------
section("Operators")
show("1 + 2 * 3 - 4 / 8", 1 + 2 * 3 - 4 / 8)
show("2 ^ 10, 2 ** 0.5", [2 ^ 10, 2 ** 0.5])
show("7 % 3, -7 mod 3, -7 rem 3", [7 % 3, -7 mod 3, -7 rem 3])
show("6 × 7 ÷ 2 − 1", 6 × 7 ÷ 2 − 1)
show("1 < 2 <= 2 < 3", 1 < 2 <= 2 < 3)
show("\"apple\" < \"banana\"", "apple" < "banana")
show("1 == 1.0, 1 != 2, 1 ≠ 1", [1 == 1.0, 1 != 2, 1 ≠ 1])
show("true && false || true", true && false || true)
show("not true or false and true", not true or false and true)
show("¬true ∨ (1 ≤ 2 ∧ 3 ≥ 4)", ¬true ∨ (1 ≤ 2 ∧ 3 ≥ 4))
show("1 && \"deciding operand\"", 1 && "deciding operand")
show("1 :: 2 :: [3]", 1 :: 2 :: [3])
show("1 :: 2", 1 :: 2)
show("[1, 2] & [3], \"a\" & 1 & true", [[1, 2] & [3], "a" & 1 & true])

// ---- Definitions -----------------------------------------------------------------------
section("Definitions")
answer := 42
square(x) := x * x
greet(name, greeting = "Hello", punctuation = "!") := greeting & ", " & name & punctuation
count-args(first, rest...) := 1 + length(rest)
(quotient, remainder) := floor/(17, 5)
`in` := "a keyword as a variable name"
show("answer, square(answer)", [answer, square(answer)])
show("greet(\"Ann\")", greet("Ann"))
show("greet(\"Bob\", \"Hi\", \"?\")", greet("Bob", "Hi", "?"))
show("count-args(1, 2, 3)", count-args(1, 2, 3))
show("(quotient, remainder)", [quotient, remainder])
show("`in`", `in`)

// ---- Functions -------------------------------------------------------------------------
section("Functions")
add := (a, b) => a + b
inc := x => x + 1
thunk := => "called"
list-of := (xs...) => xs
show("add(1, 2), inc(1), thunk()", [add(1, 2), inc(1), thunk()])
show("list-of(1, 2, 3)", list-of(1, 2, 3))
show("map(x => x * 10, [1, 2, 3])", map(x => x * 10, [1, 2, 3]))
show("fold(`+`, 0, [1, 2, 3])", fold(`+`, 0, [1, 2, 3]))
show("s1-first([1, 2, 3]), s1-last(...)", [s1-first([1, 2, 3]), s1-last([1, 2, 3])])
xs := [3, 4]
show("add(xs...), list-of(1, xs..., 5)", [add(xs...), list-of(1, xs..., 5)])
compose(f, g) := x => f(g(x))
show("compose(inc, square)(3)", compose(inc, square)(3))
make-counter() := {
  n := 0
  () => { n = n + 1; n }        // a line starting with `=>` would continue `n := 0`
}
counter := make-counter()
counter()
show("counter() after one call", counter())

// ---- Control flow ----------------------------------------------------------------------
section("Control flow")
sign(x) := if x < 0 then -1 else if x == 0 then 0 else 1
show("[sign(-5), sign(0), sign(5)]", [sign(-5), sign(0), sign(5)])
show("if false then 1", if false then 1)
show("let a := 2, b := a * 3 in a + b", let a := 2, b := a * 3 in a + b)
show("{ a := 1; b := a + 1; a + b }", { a := 1; b := a + 1; a + b })
// A definition after an expression opens a nested scope
show("{ x := 1; y := x; x = 5; z := x; [x, y, z] }",
     { x := 1; y := x; x = 5; z := x; [x, y, z] })
n := 1
while n < 100 do n = n * 2
show("n after while", n)
weekday(d) := switch d {
  case 'sat, 'sun: "weekend"
  case 'mon, 'tue, 'wed, 'thu, 'fri: "workday"
  default: "unknown"
}
show("weekday('sun), weekday('mon)", [weekday('sun), weekday('mon)])

// ---- For loops -------------------------------------------------------------------------
section("For loops")
out := []
for x in [1, 2, 3] do out = x :: out
show("for x in [1, 2, 3]", reverse(out))
out = []
for c in "abc" do out = c :: out
show("for c in \"abc\"", reverse(out))
out = []
for i from 1 to 10 by 3 do out = i :: out
show("for i from 1 to 10 by 3", reverse(out))
out = []
for i from 0, x in ['a, 'b, 'c] do out = [i, x] :: out
show("for i from 0, x in ['a, 'b, 'c]", reverse(out))
out = []
for x in [5, 3, 8, 1] until x == 8 do out = x :: out
show("for x in [5, 3, 8, 1] until x == 8", reverse(out))
out = []
for (k, v) in [a: 1] do out = [k, v] :: out
show("for (k, v) in [a: 1]", reverse(out))
out = []
for x in [1, 2, 3, 4, 5] unless stop do { if x == 4 then stop(); out = x :: out }
show("... unless stop do ... stop()", reverse(out))

// ---- Collections -----------------------------------------------------------------------
section("Collections")
ys := [10, 20, 30]
v := #[1, 2, 3]
m := [name: "Ada", year: 1815, (1 + 1): "two", "key": 'value]
show("ys[1], v[2]", [ys[1], v[2]])
v[0] = 100
show("v after v[0] = 100", v)
show("#[1] & #[2, 3]", #[1] & #[2, 3])
show("#u8[1, 2, 255]", #u8[1, 2, 255])
show("[0, ys..., 40]", [0, ys..., 40])
show("m.name, m[2], m[\"key\"]", [m.name, m[2], m["key"]])
m.year = 1816
show("m after m.year = 1816", m)
show("[:]", [:])

// ---- Comprehensions --------------------------------------------------------------------
section("Comprehensions")
show("[x * x for x in [1, 2, 3, 4] if even?(x)]", [x * x for x in [1, 2, 3, 4] if even?(x)])
show("[[x, y] for x in [1, 2] for y in \"ab\"]", [[x, y] for x in [1, 2] for y in "ab"])
show("[xs... for xs in [[1, 2], [3]]]", [xs... for xs in [[1, 2], [3]]])
show("#[i for i from 1 to 5]", #[i for i from 1 to 5])
show("[(x): x * x for x in [1, 2, 3]]", [(x): x * x for x in [1, 2, 3]])
// A comprehension as the only argument of a call is passed as a list
show("list->string(char-upcase(c) for c in \"cs\")", list->string(char-upcase(c) for c in "cs"))

// ---- Records and datatypes -------------------------------------------------------------
section("Records and datatypes")
record Point(x, mutable y)
record Point3D(z) extends <Point>
p := Point3D(1, 2, 3)
p.y = 20
show("p := Point3D(1, 2, 3); p.y = 20", p)
show("p.x + p.y + p.z", p.x + p.y + p.z)
show("Point?(p), Point3D?(Point(1, 2))", [Point?(p), Point3D?(Point(1, 2))])
datatype Shape {
  case Circle(radius) where radius > 0
  case Rect(width, height)
  case Group(shapes)
}
area(s) := match s {
  case Circle(r): 3 * r ^ 2
  case Rect(w, h): w * h
  case Group(shapes): apply(`+`, map(area, shapes))
}
shapes := Group([Circle(1), Rect(2, 3), Group([Rect(1, 1)])])
show("area(shapes)", area(shapes))
show("Rect(2, 3).width", Rect(2, 3).width)
show("Circle(-1)", try Circle(-1) catch e => "rejected by the invariant")

// ---- Pattern matching ------------------------------------------------------------------
section("Pattern matching")
describe(x) := match x {
  case []: "empty list"
  case [a]: "one element: " & a
  case [a, b, rest...] if a == b: "starts with a pair of " & a & ", then " & rest
  case 0, 0.0: "zero"
  case -1: "minus one"
  case 'yes, "yes", true: "affirmative"
  case (answer): "the answer"
  case Point(px, _) as pt: "a point with x = " & px & ": " & written(pt)
  case h :: t: "a list or pair starting with " & h
  default: "something else: " & written(x)
}
for x in [[], [7], [1, 1, 2, 3], 0, -1, "yes", 42, Point(5, 6), 1 :: 2, #\x] do
  show("describe(" & written(x) & ")", describe(x))

// ---- Errors ----------------------------------------------------------------------------
section("Errors")
show("try 1 / 0 catch e => ...", try 1 / 0 catch e => "caught: " & error-object-message(e))
show("try throw 'oops catch e => e", try throw 'oops catch e => e)
show("catch e if number?(e) => ...",
     try throw 404 catch e if string?(e) => "a string" catch e if number?(e) => "code " & e)
cleaned-up := false
show("try 1 finally cleaned-up = true", try 1 finally cleaned-up = true)
show("cleaned-up", cleaned-up)
show("error(\"bad $0\", 42)", try error("bad $0", 42) catch e => error-object-message(e))
