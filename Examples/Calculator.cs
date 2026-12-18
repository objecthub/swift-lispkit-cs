// A symbolic calculator
//
// Parses arithmetic formulas such as "3 * x ^ 2 + sin(x)" into an expression tree,
// evaluates them, computes derivatives and simplifies the results.
//
// Shows: datatypes, `match` with alternatives, guards and literal patterns, string
// processing with characters, `while` loops, multiple values as results of functions,
// maps as environments and `try`/`catch`.

import lispkit.base

// Expression trees
datatype Expr {
  case Num(value)
  case Var(name)
  case Add(left, right)
  case Sub(left, right)
  case Mul(left, right)
  case Div(left, right)
  case Pow(base, exponent)
  case Neg(arg)
  case Call(function, arg)
}

// ---- Tokenizer -------------------------------------------------------------------------
//
// A token is a number, a symbol for a name, or a character for an operator.

tokenize(s) := {
  tokens := []
  i := 0
  n := string-length(s)
  // Returns the end of the run of characters starting at `i` that satisfy `pred`
  scan(pred) := {
    j := i
    while j < n && pred(s[j]) do j = j + 1
    j
  }
  while i < n do {
    c := s[i]
    if char-whitespace?(c) then i = i + 1
    else if char-numeric?(c) then {
      j := scan(c => char-numeric?(c) || c == #\.)
      tokens = string->number(substring(s, i, j)) :: tokens
      i = j
    } else if char-alphabetic?(c) then {
      j := scan(char-alphabetic?)
      tokens = string->symbol(substring(s, i, j)) :: tokens
      i = j
    } else if memv(c, string->list("+-*/^()")) then {
      tokens = c :: tokens
      i = i + 1
    } else throw "unexpected character " & cs-string(c) & " at position " & i
  }
  reverse(tokens)
}

// ---- Parser ----------------------------------------------------------------------------
//
// A recursive descent parser. Every function parses a prefix of the list of tokens and
// returns two values: the expression and the remaining tokens.
//
//   sum     = product (("+" | "-") product)*
//   product = factor (("*" | "/") factor)*
//   factor  = "-" factor | atom ("^" factor)?
//   atom    = number | name | name "(" sum ")" | "(" sum ")"

parse-sum(tokens) := {
  (left, rest) := parse-product(tokens)
  more(left, tokens) := match tokens {
    case #\+ :: ts: { (right, rest) := parse-product(ts); more(Add(left, right), rest) }
    case #\- :: ts: { (right, rest) := parse-product(ts); more(Sub(left, right), rest) }
    default: (left, tokens)
  }
  more(left, rest)
}

parse-product(tokens) := {
  (left, rest) := parse-factor(tokens)
  more(left, tokens) := match tokens {
    case #\* :: ts: { (right, rest) := parse-factor(ts); more(Mul(left, right), rest) }
    case #\/ :: ts: { (right, rest) := parse-factor(ts); more(Div(left, right), rest) }
    default: (left, tokens)
  }
  more(left, rest)
}

parse-factor(tokens) := match tokens {
  case #\- :: ts: {
    (arg, rest) := parse-factor(ts)
    (Neg(arg), rest)
  }
  default: {
    (base, rest) := parse-atom(tokens)
    match rest {
      case #\^ :: ts: { (exponent, rest) := parse-factor(ts); (Pow(base, exponent), rest) }
      default: (base, rest)
    }
  }
}

parse-atom(tokens) := match tokens {
  case n :: ts if number?(n): (Num(n), ts)
  case f :: #\( :: ts if symbol?(f): {
    (arg, rest) := parse-sum(ts)
    (Call(f, arg), expect(#\), rest))
  }
  case v :: ts if symbol?(v): (Var(v), ts)
  case #\( :: ts: {
    (e, rest) := parse-sum(ts)
    (e, expect(#\), rest))
  }
  case []: throw "unexpected end of formula"
  case t :: _: throw "unexpected token " & cs-string(t)
}

// Skips token `t`
expect(t, tokens) := match tokens {
  case (t) :: rest: rest
  default: throw "expected " & cs-string(t)
}

parse(s) := {
  (e, rest) := parse-sum(tokenize(s))
  if rest == [] then e else throw "unexpected token " & cs-string(car(rest))
}

// ---- Printer ---------------------------------------------------------------------------

// Returns `e` as a string; `level` is the precedence of the context: 0 for a sum,
// 1 for a product, 2 for a factor and 3 for an atom
show(e, level = 0) := {
  (s, precedence) := match e {
    case Num(n): (number->string(n), if n < 0 then 0 else 3)
    case Var(v): (symbol->string(v), 3)
    case Add(a, b): (show(a, 0) & " + " & show(b, 1), 0)
    case Sub(a, b): (show(a, 0) & " - " & show(b, 1), 0)
    case Mul(a, b): (show(a, 1) & " * " & show(b, 2), 1)
    case Div(a, b): (show(a, 1) & " / " & show(b, 2), 1)
    case Neg(a): ("-" & show(a, 2), 2)
    case Pow(a, b): (show(a, 3) & " ^ " & show(b, 2), 2)
    case Call(f, a): (f & "(" & show(a) & ")", 3)
  }
  if precedence < level then "(" & s & ")" else s
}

// ---- Evaluation ------------------------------------------------------------------------

functions := [sin: sin, cos: cos, exp: exp, log: log, sqrt: sqrt]

// Evaluates `e`; `env` maps variable names to values
evaluate(e, env) := match e {
  case Num(n): n
  case Var(v): multi-ref(env, v, false) || (throw "unknown variable " & v)
  case Add(a, b): evaluate(a, env) + evaluate(b, env)
  case Sub(a, b): evaluate(a, env) - evaluate(b, env)
  case Mul(a, b): evaluate(a, env) * evaluate(b, env)
  case Div(a, b): evaluate(a, env) / evaluate(b, env)
  case Pow(a, b): evaluate(a, env) ^ evaluate(b, env)
  case Neg(a): -evaluate(a, env)
  case Call(f, a): multi-ref(functions, f, false)(evaluate(a, env))
}

// ---- Differentiation and simplification ------------------------------------------------

// The derivative of `e` with respect to variable `x`
derive(e, x) := match e {
  case Num(_): Num(0)
  case Var(v): Num(if v == x then 1 else 0)
  case Add(a, b): Add(derive(a, x), derive(b, x))
  case Sub(a, b): Sub(derive(a, x), derive(b, x))
  case Mul(a, b): Add(Mul(derive(a, x), b), Mul(a, derive(b, x)))
  case Div(a, b): Div(Sub(Mul(derive(a, x), b), Mul(a, derive(b, x))), Pow(b, Num(2)))
  case Pow(a, Num(n)): Mul(Mul(Num(n), Pow(a, Num(n - 1))), derive(a, x))
  case Pow(a, b): derive(Call('exp, Mul(b, Call('log, a))), x)
  case Neg(a): Neg(derive(a, x))
  case Call('sin, a): Mul(Call('cos, a), derive(a, x))
  case Call('cos, a): Mul(Neg(Call('sin, a)), derive(a, x))
  case Call('exp, a): Mul(e, derive(a, x))
  case Call('log, a): Div(derive(a, x), a)
  case Call('sqrt, a): Div(derive(a, x), Mul(Num(2), e))
}

// Simplifies `e` bottom-up with a few algebraic rules
simplify(e) := match e {
  case Add(a, b): simplify-node(Add(simplify(a), simplify(b)))
  case Sub(a, b): simplify-node(Sub(simplify(a), simplify(b)))
  case Mul(a, b): simplify-node(Mul(simplify(a), simplify(b)))
  case Div(a, b): simplify-node(Div(simplify(a), simplify(b)))
  case Pow(a, b): simplify-node(Pow(simplify(a), simplify(b)))
  case Neg(a): simplify-node(Neg(simplify(a)))
  case Call(f, a): Call(f, simplify(a))
  default: e
}

simplify-node(e) := match e {
  case Add(Num(a), Num(b)): Num(a + b)
  case Sub(Num(a), Num(b)): Num(a - b)
  case Mul(Num(a), Num(b)): Num(a * b)
  case Add(Num(0), y), Add(y, Num(0)), Sub(y, Num(0)): y
  case Mul(Num(0), _), Mul(_, Num(0)), Div(Num(0), _): Num(0)
  case Mul(Num(1), y), Mul(y, Num(1)), Div(y, Num(1)), Pow(y, Num(1)): y
  case Pow(_, Num(0)): Num(1)
  case Sub(a, b) if a == b: Num(0)
  case Mul(Num(a), Mul(Num(b), y)): simplify-node(Mul(Num(a * b), y))
  case Mul(Num(-1), y): Neg(y)
  case Neg(Num(n)): Num(-n)
  case Neg(Neg(y)): y
  case Mul(y, Num(n)): Mul(Num(n), y)
  default: e
}

// ---- Examples --------------------------------------------------------------------------

for formula in ["3 * x ^ 2 + 2 * x - 1", "sin(x) * cos(x)", "x / (1 + x ^ 2)",
                "exp(-x ^ 2)", "sqrt(1 - x) - (x - 1) * 2"] do {
  e := parse(formula)
  d := simplify(derive(e, 'x))
  display("f(x)  = " & show(e) & "\n")
  display("f'(x) = " & show(d) & "\n")
  display("f(2)  = " & evaluate(e, [x: 2.0]) & ", f'(2) = " & evaluate(d, [x: 2.0]) & "\n\n")
}

// Expression trees print as constructor calls; `==` compares them structurally
cs-write(parse("a * (b + 1)"))
newline()
display("parse(\"2 * x\") == Mul(Num(2), Var('x)): " & (parse("2 * x") == Mul(Num(2), Var('x))) &
        "\n")

// Errors are thrown as strings
for formula in ["2 * (x + 1)", "2 * (x + 1", "2 $ 3", "1 + y"] do {
  result := try formula & " = " & evaluate(parse(formula), [x: 1])
            catch err if string?(err) => formula & ": " & err
  display(result & "\n")
}
