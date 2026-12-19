# The Library `(lispkit cs)`

The library `(lispkit cs)` contains the procedures that the syntax of LispKit CS relies
on, together with procedures for printing, loading, tables and spreadsheets. It is always
imported into CS environments. Since it is a regular LispKit library, Scheme code can
import it, too, and use every feature of CS with Scheme syntax.

Most procedures are what a CS construct translates into: `a == b` calls `cs-equal?`,
`xs[i]` calls `cs-ref`, `p.x` calls `member-ref`, `a ?? b` uses the syntax `??`, and a table
literal calls `cs-table`.
CS code rarely calls them directly, but they are useful as procedure values, for example
`sort(cs-less?, names)`, and in Scheme code.

The procedures are written in CS syntax below. The examples are run by the test suite, like
those of [Language.md](Language.md), whose conventions they follow.

## Contents

- [Equality and ordering](#equality-and-ordering)
- [Concatenation and printing](#concatenation-and-printing)
- [Indexing and member access](#indexing-and-member-access)
- [Iteration](#iteration)
- [Numbers](#numbers)
- [Loading CS files](#loading-cs-files)
- [Tables](#tables)
- [Sheets and references](#sheets-and-references)
- [Datatypes](#datatypes)

---

## Equality and ordering

**`cs-equal?(a, b)`**

Returns `true` if `a` and `b` are equal in the sense of `==`: numbers are compared with
`=`, so exactness does not matter; dates are compared by the point in time they denote;
lists, pairs, vectors, maps and tables are compared element by element, and fixed and
growable vectors are treated alike. All other values are compared like `equal?`.

```lcs
cs-equal?([1, #[2, 3]], [1.0, vector(2, 3)])  // ⇒ true
cs-equal?(['a: 1], ['a: 1.0])                 // ⇒ true
cs-equal?("a", 'a)                            // ⇒ false
```

**`cs-less?(a, b, c…)`**, **`cs-less-equal?(a, b, c…)`**,
**`cs-greater?(a, b, c…)`**, **`cs-greater-equal?(a, b, c…)`**

Return `true` if the arguments are ordered by `<`, `<=`, `>` or `>=`. Real numbers can be
compared with each other, strings with strings (by Unicode code points), characters with
characters, and dates with dates. Any other combination is an error, including complex
numbers with a non-zero imaginary part.

```lcs
cs-less?(1, 2, 3)                             // ⇒ true
sort(cs-less?, ["pear", "apple", "fig"])      // ⇒ ["apple", "fig", "pear"]
cs-greater-equal?(#\b, #\a)                   // ⇒ true
cs-less?(1, 'a)                               // ⇒ error: cannot compare 1 with a
```

---

## Concatenation and printing

**`cs-append(a, b, ...)`**

Concatenates `a` and `b`; this is the operator `&`. With more arguments, it concatenates
from left to right: `cs-append(a, b, c)` is `(a & b) & c`. Lists are appended to lists, vectors to
vectors (the result is a new growable vector), bytevectors to bytevectors, and tables to
tables. In all other cases, the result is the string concatenation of `cs-string(a)` and
`cs-string(b)`.

```lcs
cs-append([1], [2, 3])                        // ⇒ [1, 2, 3]
cs-append(#u8[1], #u8[2])                     // ⇒ #u8[1, 2]
cs-append("total: ", 12.5)                    // ⇒ "total: 12.5"
cs-append("x = ", 1, ", y = ", 2)             // ⇒ "x = 1, y = 2"
```

**`cs-string(x)`**

Returns the display form of `x` as a string: strings and characters at the top level
without quotes, void as the empty string, and everything else as `cs-write` writes it.

```lcs
[cs-string("text"), cs-string(#\a), cs-string({})]  // ⇒ ["text", "a", ""]
cs-string(['b: "two", 'a: 1])                       // ⇒ "[a: 1, b: \"two\"]"
```

**`cs-write(x)`**, **`cs-write(x, port)`**

Writes `x` in CS syntax to `port`, by default the current output port. The output can
usually be read back as a literal. [Language.md](Language.md#16-printing-values) lists how
the values are written.

**`cs-display(x)`**, **`cs-display(x, port)`**

Writes the display form of `x` (see `cs-string`) to `port`, by default the current output
port.

```lcs
port := open-output-string()
cs-write("hi", port)
cs-display("hi", port)
cs-display([1, 'b], port)
get-output-string(port)                       // ⇒ "\"hi\"hi[1, b]"
```

---

## Indexing and member access

**`cs-ref(obj, key)`**, **`cs-ref(obj, key, default)`**

Returns the element of `obj` selected by `key`; this is what `obj[key]` translates to.
Lists, vectors, strings and bytevectors take a zero-based exact integer; maps take any key;
tables take a row index (the row as a list) or a column name (the column as a growable
vector); records take a field index or a field name. If the element does not exist,
`cs-ref` returns `default` if it is given. Otherwise, a missing key of a map yields void, so
that `m[k] ?? d` supplies a default, and every other missing element is an error.

```lcs
cs-ref([10, 20, 30], 1)                          // ⇒ 20
cs-ref([10, 20, 30], 5, 'none)                   // ⇒ none
cs-ref(['a: 1], 'b, 0)                           // ⇒ 0
void?(cs-ref(['a: 1], 'b))                       // ⇒ true
cs-ref("hello", 9)                               // ⇒ error: index 9 out of range
```

**`cs-set!(obj, key, value)`**

Sets the element of `obj` selected by `key` to `value`; this is what `obj[key] = value`
translates to. Vectors, strings, bytevectors and maps can be modified, and records in
their mutable fields. Lists and tables are immutable.

```lcs
v := #[1, 2, 3]
cs-set!(v, 0, 'x)
v                                             // ⇒ #[x, 2, 3]
```

**`member-ref(obj, name)`**

Returns member `name`, a symbol, of `obj`; this is what `obj.name` translates to. For
records, it returns the field `name`; for maps, the value of key `name`; for tables, the
column `name`; for datatype values defined in CS, the argument of parameter `name`; and for
sheets, the named table `name`. As with `cs-ref`, a missing key of a map yields void.

```lcs
record Account(owner, mutable balance)
acct := Account("Ada", 100)
member-ref(acct, 'owner)                      // ⇒ "Ada"
member-ref(['x: 1], 'x)                       // ⇒ 1
```

**`member-set!(obj, name, value)`**

Sets member `name` of `obj` to `value`; this is what `obj.name = value` translates to.
Mutable record fields and map entries can be set; tables, sheets and datatype values are
immutable.

```lcs
member-set!(acct, 'balance, 150)
acct                                          // ⇒ Account("Ada", 150)
member-set!(acct, 'owner, "Bob")              // ⇒ error: cannot modify immutable field owner
```

**`(?? a b …)`**

The syntax behind `a ?? b`: evaluates `a` and returns its value unless it is void; then it
evaluates and returns `b`. With more operands, `(?? a b c)` is `(?? a (?? b c))`. Being a
syntax rather than a procedure, it is used in Scheme code, e.g. `(?? (cs-ref m k) 0)`; CS
code writes `m[k] ?? 0`.

---

## Iteration

**`make-iterator(coll)`**

Returns an iterator for `coll`, which `for` loops and comprehensions use. The iterable
values are lists, vectors, strings, bytevectors, maps (yielding entries `key :: value`),
tables (yielding rows as lists), ranges of sheets (yielding pairs `id :: value`) and
generators.

A *generator* is a procedure without parameters that returns the next element every time
it is called, and an end-of-file object when there are no more elements. Generators make
any sequence iterable:

```lcs
countdown(n) := () => if n == 0 then eof-object() else { n = n - 1; n + 1 }
[x for x in countdown(3)]                     // ⇒ [3, 2, 1]
```

---

## Numbers

**`inf`**, **`nan`**

The floating-point values positive infinity and not-a-number, since CS number literals have
no syntax for them. Negative infinity is `-inf`.

```lcs
[1 / 0.0, -inf < -1e300, nan == nan]          // ⇒ [inf, true, false]
```

---

## Loading CS files

**`cs-load(filename)`**, **`cs-load(filename, env)`**

Loads the CS file `filename` and evaluates its statements one after the other in the
environment `env`, by default the environment of the code calling `cs-load`. It returns
the value of the last statement, or void if the file ends with a definition or import. A
relative `filename` is resolved against the current directory; if no file of that name
exists, the extension `.lcs` is added. The file is always read as CS code; spreadsheet
references are enabled if they are enabled in the code calling `cs-load`.

```
cs-load("Examples/AvlTrees")         loads Examples/AvlTrees.lcs
```

To load a Scheme file, use LispKit's `load`.

---

## Tables

Tables are immutable data frames of the library `(lispkit data-frame)`, so its procedures
work on them, too. In a table, void (`{}`) denotes a missing value. Every column has a
type, which is one of `integer`, `double`, `boolean`, `string`, `date`, `data`, `array`
and `object`; columns without an explicit type get one inferred from their values.
`false` may only appear in boolean columns. Exact fractions and large integers are stored
as floating-point numbers, symbols as strings and vectors as lists.

Column names are strings; procedures that take column names also accept symbols.

```lcs
sales := #table[region, units: integer, price: double;
                "north", 12, 2.5; "south", {}, 3.0; "east", 7, 2.0]
```

**`cs-table(names, rows, types)`**

Creates a table with the column names `names`, the rows `rows`, each a list of values,
and the column types `types`, an association list or map from column names to types;
this is what a table literal translates to. `make-table(names, rows)` and
`make-table(names, rows, types)` do the same with an optional `types` argument.

```lcs
make-table(["x", "y"], [[1, 2], [3, 4]])      // ⇒ #table[x, y; 1, 2; 3, 4]
make-table(['ok], [[true], [{}]], ['ok: 'boolean])  // ⇒ #table[ok; true; {}]
```

**`table?(x)`**

Returns `true` if `x` is a table.

**`table-columns(t)`**, **`table-size(t)`**, **`table-rows(t)`**

Return the column names of `t`, its number of rows, and its rows as a list of lists.

```lcs
[table-columns(sales), table-size(sales)]     // ⇒ [["region", "units", "price"], 3]
table-rows(sales)[1]                          // ⇒ ["south", {}, 3.0]
```

**`table-with-column(t, name, values)`**, **`table-with-column(t, name, values, type)`**

Returns a table like `t` in which column `name` has the given values; the column is added
if `t` has no column `name`.

```lcs
revenue := [if u == {} then {} else u * p for u in sales.units, p in sales.price]
table-with-column(sales, "revenue", revenue)
  // ⇒ #table[region, units, price, revenue; "north", 12, 2.5, 30.0; "south", {}, 3.0, {}; "east", 7, 2.0, 14.0]
```

**`table-filter(t, pred)`**

Returns a table with the rows of `t`, given as lists, for which `pred` returns true.

```lcs
table-filter(sales, row => row[2] < 2.8)      // ⇒ #table[region, units, price; "north", 12, 2.5; "east", 7, 2.0]
```

**`table-select(t, names)`**

Returns a table with the columns `names` of `t`, in this order.

```lcs
table-select(sales, ['price, 'region])        // ⇒ #table[price, region; 2.5, "north"; 3.0, "south"; 2.0, "east"]
```

**`table-sort(t, key, keys…)`**

Returns `t` sorted by the given keys. A key is a column name, for ascending order, or a
pair `name :: 'descending`. Later keys order the rows that are equal in the earlier keys.

```lcs
table-sort(sales, "price" :: 'descending)     // ⇒ #table[region, units, price; "south", {}, 3.0; "north", 12, 2.5; "east", 7, 2.0]
```

**`table-append(t, ts…)`**

Appends the rows of the tables `ts` to `t`; all tables must have the same columns. `t1 &
t2` is the same as `table-append(t1, t2)`.

```lcs
table-size(table-append(sales, sales, sales))  // ⇒ 9
```

**`table-ref(sheet, name)`**

Returns the named table `name`, a symbol or string, of the sheet `sheet`; `Data.Sales`
translates to it. A table that is a region of the sheet is read from its cells. **`range->table(r)`** converts a range of a sheet into a table whose
column names are in the first row of the range. Both are described in
[Sheets.md](Sheets.md).

---

## Sheets and references

The library contains the procedures behind spreadsheet references: reading cells
(`cell-ref`, `range-ref`, `range-values`), cell identifiers and ranges (`cell-id`,
`cell-range` and their accessors), the current sheet (`current-sheet`, `sheet?`,
`sheet-name`, `formula?`) and the names of cells and ranges (`cell-name`, `range-name`,
`name->cell-id`, `name->cell-range`). Since they need sheets of a host application, they
are documented together with sheets in [Sheets.md, section 3](Sheets.md#3-accessing-sheets).

---

## Datatypes

**`cs-register-datatype!(type, variants)`**

Registers the parameter names of the variants of a datatype, so that member access such as
`n.left` works on its values. A `datatype` definition in CS calls it with the type and a
list with one list per variant, consisting of the constructor followed by the parameter
names. Scheme code can call it for datatypes defined with `define-datatype` of
`(lispkit datatype)`, to make their values accessible to CS code in the same way.
