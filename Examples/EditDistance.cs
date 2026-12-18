// Edit distances between strings
//
// Implements the Levenshtein distance between two strings: the minimum number of
// single-character insertions, deletions and substitutions that turn one string into the
// other. `nearest-words` uses it to suggest corrections for a misspelled word.
//
// Port of LispKit's example `EditDistance.scm` (whose algorithm was originally
// implemented by Alex Shinn).
//
// Shows: growable vectors and comprehensions, indexing strings and vectors, index
// assignment, nested for loops, optional parameters and `for (a, b) in` over pairs.

import lispkit.base

// Computes the Levenshtein distance between `s1` and `s2` by dynamic programming, in
// quadratic time and linear memory: `row[i]` is the distance between the first `i`
// characters of `s1` and the part of `s2` processed so far.
edit-distance(s1, s2) := {
  n := string-length(s1)
  row := #[i for i from 0 to n]
  for j from 0 below string-length(s2) do {
    diagonal := row[0]
    row[0] = j + 1
    for i from 1 to n do {
      above := row[i]
      row[i] = min(above + 1,
                   row[i - 1] + 1,
                   diagonal + (if s1[i - 1] == s2[j] then 0 else 1))
      diagonal = above
    }
  }
  row[n]
}

// Returns the strings of `words` with the smallest edit distance to `word`, in their
// original order. Only words with a distance of at most `max-distance` are returned.
nearest-words(word, words, max-distance = inf) := {
  best := max-distance
  result := []
  for w in words do {
    d := edit-distance(word, w)
    if d < best then { best = d; result = [w] }
    else if d == best then result = result & [w]
  }
  result
}

for (a, b) in ["similar" :: "similar", "similar" :: "similarly", "same" :: "sand",
               "saturday" :: "sunday", "kitten" :: "sitting"] do
  display("edit-distance(\"" & a & "\", \"" & b & "\") = " & edit-distance(a, b) & "\n")

dictionary := ["band", "sand", "sane", "same", "sang", "hand", "stand", "salad"]
for word in ["sabd", "samd", "xyz"] do {
  display("nearest words to \"" & word & "\": ")
  cs-display(nearest-words(word, dictionary, 2))
  newline()
}
