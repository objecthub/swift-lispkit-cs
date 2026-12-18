// AVL trees
//
// Immutable balanced binary search trees: the heights of the two subtrees of every node
// differ by at most one, so lookups, insertions and deletions take logarithmic time.
//
// Port of LispKit's example `AvlTrees.scm`.
//
// Shows: algebraic datatypes with an invariant, derived patterns, `match` with nested
// patterns, guards and `default`, `switch`, member access on datatype values, default
// parameters, rest parameters and the CS printer.

import lispkit.base

// A tree is empty or a node with an element, two subtrees and its height
datatype AvlTree {
  case Empty()
  case Node(element, left, right, height)
    where AvlTree?(left) && AvlTree?(right)
}

// A derived pattern: a node without children. It can be used as a constructor, too.
pattern Leaf(x) := Node(x, Empty(), Empty(), 1)

height(t) := match t {
  case Empty(): 0
  case Node(_, _, _, h): h
}

// Creates a node and computes its height
tree(x, l, r) := Node(x, l, r, 1 + max(height(l), height(r)))

// The height of the right subtree minus the height of the left subtree
balance-factor(t) := match t {
  case Empty(): 0
  case Node(_, l, r, _): height(r) - height(l)
}

size(t) := match t {
  case Empty(): 0
  case Node(_, l, r, _): 1 + size(l) + size(r)
}

contains?(t, x) := match t {
  case Empty(): false
  case Node(e, l, _, _) if x < e: contains?(l, x)
  case Node(e, _, r, _) if x > e: contains?(r, x)
  default: true
}

// Rotations restore the balance after an insertion or deletion
rotate-left(t) := match t {
  case Node(e, l, Node(re, rl, rr, _), _): tree(re, tree(e, l, rl), rr)
}
rotate-right(t) := match t {
  case Node(e, Node(le, ll, lr, _), r, _): tree(le, ll, tree(e, lr, r))
}

balance(t) := switch balance-factor(t) {
  case 2:
    if balance-factor(t.right) < 0 then rotate-left(tree(t.element, t.left, rotate-right(t.right)))
    else rotate-left(t)
  case -2:
    if balance-factor(t.left) > 0 then rotate-right(tree(t.element, rotate-left(t.left), t.right))
    else rotate-right(t)
  default: t
}

insert(t, x) := match t {
  case Empty(): Leaf(x)
  case Node(e, l, r, _) if x < e: balance(tree(e, insert(l, x), r))
  case Node(e, l, r, _) if x > e: balance(tree(e, l, insert(r, x)))
  default: t
}

minimum(t) := match t {
  case Node(e, Empty(), _, _): e
  case Node(_, l, _, _): minimum(l)
}

delete(t, x) := match t {
  case Empty(): t
  case Node(e, l, r, _) if x < e: balance(tree(e, delete(l, x), r))
  case Node(e, l, r, _) if x > e: balance(tree(e, l, delete(r, x)))
  case Node(_, Empty(), r, _): r
  case Node(_, l, Empty(), _): l
  case Node(_, l, r, _): {
    m := minimum(r)
    balance(tree(m, l, delete(r, m)))
  }
}

// The elements in ascending order
elements(t) := match t {
  case Empty(): []
  case Node(e, l, r, _): elements(l) & [e] & elements(r)
}

make-avl-tree(xs...) := {
  t := Empty()
  for x in xs do t = insert(t, x)
  t
}

// Prints the tree rotated by 90 degrees: the root is on the left, larger elements on top
print-tree(t, indent = "") := match t {
  case Empty(): {}
  case Node(e, l, r, _): {
    print-tree(r, indent & "    ")
    display(indent & e & "\n")
    print-tree(l, indent & "    ")
  }
}

tree1 := make-avl-tree(39, 21, 99, 4, 1, 19, 78, 41, 21)
tree2 := insert(tree1, 50)
tree3 := delete(tree2, 21)

display("tree1: " & elements(tree1) & ", size " & size(tree1) & ", height " &
        tree1.height & ", root " & tree1.element & "\n")
display("tree1 is a subset of tree2: " & every?(x => contains?(tree2, x), elements(tree1)) &
        "\n")
display("tree1 is a subset of tree3: " & every?(x => contains?(tree3, x), elements(tree1)) &
        "\n")
display("sizes: " & [size(t) for t in [tree1, tree2, tree3]] & "\n")
display("tree3 is a leaf: " & (match tree3 { case Leaf(_): true; default: false }) & "\n")
display("the smallest element is a leaf: " &
        (match tree3.left.left { case Leaf(x): "yes, " & x; default: "no" }) & "\n\n")

print-tree(tree3)
newline()

// Datatype values print as constructor calls
cs-write(make-avl-tree(2, 1, 3))
newline()

// Inserting 1000 elements in ascending order still yields a balanced tree
big := make-avl-tree([i for i from 1 to 1000]...)
display("1000 ascending insertions: size " & size(big) & ", height " & big.height & "\n")
