// Word frequencies
//
// Splits a text into words, counts how often each word occurs, and prints the most
// frequent words with a bar chart, a few statistics and an index of the words by their
// first letter.
//
// Shows: strings and characters, maps (creation, update, map comprehensions, iteration
// over entries), sorting, `switch` with several labels per case, `unless` in a for loop,
// comprehensions over strings, s-expressions with `@(...)` and imports that rename.

import lispkit.base, (srfi.1 only delete-duplicates rename delete-duplicates as unique)

// A line break after a binary operator such as `&` continues the statement
text := "A spreadsheet is a grid of cells. Every cell holds a value or a formula, and a " &
        "formula computes its value from the values of other cells. When a cell changes, " &
        "every formula that depends on it is computed again, and so are the formulas that " &
        "depend on those formulas. A good spreadsheet makes this feel instant, even for " &
        "large sheets with many thousands of cells and formulas."

// Words are maximal runs of letters, in lower case
words(s) := {
  result := []
  word := []
  flush() := if word != [] then {
    result = list->string(reverse(word)) :: result
    word = []
  }
  for c in s do if char-alphabetic?(c) then word = char-downcase(c) :: word else flush()
  flush()
  reverse(result)
}

// A map from every word to the number of its occurrences
count(ws) := {
  counts := [:]
  for w in ws do counts[w] = multi-ref(counts, w, 0) + 1
  counts
}

ws := words(text)
counts := count(ws)

display(length(ws) & " words, " & hashtable-size(counts) & " different ones\n\n")

// The ten most frequent words; words with the same count in alphabetical order
ranking := sort((a, b) => cdr(a) > cdr(b) || cdr(a) == cdr(b) && car(a) < car(b),
                [w :: n for (w, n) in counts])
rank := 1
for (w, n) in ranking unless done do {
  if rank > 10 then done()
  display(string-pad-right(w, #\space, 12) & make-string(n, #\#) & " " & n & "\n")
  rank = rank + 1
}
newline()

// Statistics with a switch
kind(w) := switch string-length(w) {
  case 1, 2, 3: 'short
  case 4, 5, 6: 'medium
  default: 'long
}
kinds := count([kind(w) for w in ws])
display("short words: " & multi-ref(kinds, 'short, 0) & ", medium: " &
        multi-ref(kinds, 'medium, 0) & ", long: " & multi-ref(kinds, 'long, 0) & "\n")
display("longest words: " & {
  longest := apply(max, [string-length(w) for w in ws])
  unique([w for w in ws if string-length(w) == longest])
} & "\n")

// `@(...)` embeds Scheme code, and `'(...)` quoted Scheme data
vowel? := @(lambda (c) (and (memv (char-downcase c) '(#\a #\e #\i #\o #\u)) #t))
display("vowels: " & length([c for c in text if vowel?(c)]) & ", consonants: " &
        length([c for c in text if char-alphabetic?(c) && !vowel?(c)]) & "\n")
display("words starting with a vowel: " &
        unique([w for w in ws if memv(w[0], '(#\a #\e #\i #\o #\u))]) & "\n\n")

// An index of the different words by their first letter: a map comprehension that maps
// every initial to the sorted list of words starting with it
vocabulary := sort((a, b) => a < b, unique(ws))
index := [(c): [w for w in vocabulary if w[0] == c] for c in unique([w[0] for w in ws])]
for c in sort((a, b) => a < b, [c for (c, _) in index]) do
  display(char-upcase(c) & ": " & index[c] & "\n")
