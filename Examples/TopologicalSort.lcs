// Topological sorting
//
// Orders the vertices of a directed acyclic graph such that every vertex comes before
// all vertices it has an edge to. The classic example: Prof. Bumstead gets dressed. The
// graph is a list of entries `(u v1 v2 ...)`, meaning that garment `u` has to be put on
// before the garments `v1`, `v2`, ...
//
// Port of LispKit's example `Topological.scm` (whose algorithm was originally written by
// Mikael Djurfeldt); this version also detects cycles.
//
// Shows: s-expression literals, symbols, maps and map comprehensions, `switch` on
// symbols, `throw` with a list, and `try`/`catch` with a condition.

import lispkit.base

// Returns the vertices of `graph` in topological order. Throws `['cycle, v]` if the graph
// has a cycle through vertex `v`.
topological-sort(graph) := {
  edges := [(u): vs for (u, vs) in graph]
  state := [:]                                  // vertex => 'active or 'done
  sorted := []
  // Depth-first search; a vertex is added to `sorted` after all vertices it points to
  visit(u) := switch multi-ref(state, u, 'new) {
    case 'done: {}
    case 'active: throw ['cycle, u]
    default: {
      state[u] = 'active
      for v in multi-ref(edges, u, []) do visit(v)
      state[u] = 'done
      sorted = u :: sorted
    }
  }
  for (u, _) in graph do visit(u)
  sorted
}

clothes := '((shirt tie belt)
             (tie jacket)
             (belt jacket)
             (watch)
             (pants shoes belt)
             (undershorts pants shoes)
             (socks shoes))

display("getting dressed: " & topological-sort(clothes) & "\n")

// The same kind of graph, written with CS lists: courses and the courses they unlock
courses := [["intro", "algorithms", "databases"],
            ["algorithms", "compilers"],
            ["databases", "compilers"],
            ["math", "algorithms"]]
display("course order: " & topological-sort(courses) & "\n")

// A graph with a cycle
cyclic := '((a b) (b c) (c a))
display(try topological-sort(cyclic)
        catch e if pair?(e) && car(e) == 'cycle => "cycle through " & cadr(e))
newline()
