//
//  CSLayout.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation

///
/// A document for the pretty printers of LispKit CS, in the style of Wadler's "prettier
/// printer": text with optional line breaks, grouped so that a group is laid out on one
/// line if it fits the width, and with its line breaks otherwise.
///
/// Two refinements make code layouts work:
///
/// - A hard line break always breaks the line, but it does not force the groups around it
///   to break: when a group is measured, measuring stops at the first hard line break. So
///   `f(x, {` stays on one line even though the block below it spans several lines. Each
///   group is decided when it is reached, so groups after a hard line break are measured
///   again.
/// - `breakParent` forces all groups around it to break, e.g. for a line comment, after
///   which the line must end.
///
public indirect enum CSDoc {
  /// Nothing
  case empty
  /// Text without line breaks
  case text(String)
  /// A space, or a line break if the group breaks
  case line
  /// Nothing, or a line break if the group breaks
  case softline
  /// A line break
  case hardline
  /// An empty line: a line break that leaves the next line empty, followed by a line break
  case blankline
  /// A line break without indentation, for text that is copied verbatim, such as the
  /// second line of a block comment
  case rawline
  /// Forces all enclosing groups to break
  case breakParent
  /// `flat` if the enclosing group is laid out on one line, `broken` otherwise
  case choice(flat: CSDoc, broken: CSDoc)
  /// Line breaks within the document are indented by `n` more columns
  case nest(Int, CSDoc)
  /// Line breaks within the document are indented to the current column
  case align(CSDoc)
  /// Line breaks within the document are indented by `n` more columns than the line on
  /// which the document starts, ignoring the indentation by `align`, e.g. for the body of
  /// a block within an aligned expression
  case lineNest(Int, CSDoc)
  /// Spaces up to column `n`, or one space if the current column is `n` or beyond
  case padTo(Int)
  /// A group; `broken` is set by `resolve` if the group contains `breakParent`
  case group(CSDoc, broken: Bool)
  /// A sequence of documents
  case concat([CSDoc])

  public static func group(_ doc: CSDoc) -> CSDoc {
    return .group(doc, broken: false)
  }

  public static func + (lhs: CSDoc, rhs: CSDoc) -> CSDoc {
    switch (lhs, rhs) {
      case (.empty, _):
        return rhs
      case (_, .empty):
        return lhs
      case (.concat(let l), .concat(let r)):
        return .concat(l + r)
      case (.concat(let l), _):
        return .concat(l + [rhs])
      case (_, .concat(let r)):
        return .concat([lhs] + r)
      default:
        return .concat([lhs, rhs])
    }
  }

  public static func + (lhs: CSDoc, rhs: String) -> CSDoc {
    return lhs + .text(rhs)
  }

  public static func + (lhs: String, rhs: CSDoc) -> CSDoc {
    return .text(lhs) + rhs
  }

  /// Text that may contain line breaks; lines after the first are copied verbatim.
  public static func verbatim(_ str: String) -> CSDoc {
    let lines = str.split(separator: "\n", omittingEmptySubsequences: false)
    var res: CSDoc = .text(String(lines[0]))
    for line in lines.dropFirst() {
      res = res + .rawline + .text(String(line))
    }
    return res
  }

  /// Joins `docs` with `separator`.
  public static func join(_ docs: [CSDoc], _ separator: CSDoc) -> CSDoc {
    var res: CSDoc = .empty
    for (i, doc) in docs.enumerated() {
      res = i == 0 ? doc : res + separator + doc
    }
    return res
  }

  /// Returns true if this document contains `breakParent`.
  var containsBreakParent: Bool {
    switch self {
      case .breakParent:
        return true
      case .nest(_, let doc), .align(let doc), .lineNest(_, let doc):
        return doc.containsBreakParent
      case .choice(let flat, let broken):
        return flat.containsBreakParent || broken.containsBreakParent
      case .group(_, let broken):
        return broken
      case .concat(let docs):
        return docs.contains { $0.containsBreakParent }
      default:
        return false
    }
  }

  /// Marks the groups that contain `breakParent` as broken.
  func resolve() -> CSDoc {
    switch self {
      case .nest(let n, let doc):
        return .nest(n, doc.resolve())
      case .align(let doc):
        return .align(doc.resolve())
      case .lineNest(let n, let doc):
        return .lineNest(n, doc.resolve())
      case .choice(let flat, let broken):
        return .choice(flat: flat.resolve(), broken: broken.resolve())
      case .group(let doc, let broken):
        let doc = doc.resolve()
        return .group(doc, broken: broken || doc.containsBreakParent)
      case .concat(let docs):
        return .concat(docs.map { $0.resolve() })
      default:
        return self
    }
  }

  /// Returns true if this document always contains a line break.
  public var containsHardline: Bool {
    switch self {
      case .hardline, .blankline, .rawline, .breakParent:
        return true
      case .nest(_, let doc), .align(let doc), .lineNest(_, let doc), .group(let doc, _):
        return doc.containsHardline
      case .choice(let flat, let broken):
        return flat.containsHardline && broken.containsHardline
      case .concat(let docs):
        return docs.contains { $0.containsHardline }
      default:
        return false
    }
  }

  /// Lays out this document for lines of at most `width` columns.
  public func render(width: Int) -> String {
    var renderer = CSDocRenderer(width: width)
    renderer.render(self.resolve())
    return renderer.output
  }
}

/// Renders documents.
private struct CSDocRenderer {
  enum Mode {
    case flat
    case broken
    /// A group that fits up to its first hard line break: its line breaks are spaces
    /// until a line break was written after line `n`, and line breaks afterwards
    case hug(Int)
  }

  /// The number of line breaks written so far
  var lines = 0

  /// True if line breaks are spaces in `mode`.
  func isFlat(_ mode: Mode) -> Bool {
    switch mode {
      case .flat:
        return true
      case .broken:
        return false
      case .hug(let n):
        return self.lines == n
    }
  }

  struct Command {
    let indent: Int
    /// The indentation set by `nest` and `lineNest`, without `align`
    let base: Int
    let mode: Mode
    let doc: CSDoc

    init(indent: Int, base: Int = 0, mode: Mode, doc: CSDoc) {
      self.indent = indent
      self.base = base
      self.mode = mode
      self.doc = doc
    }

    func with(_ doc: CSDoc, mode: Mode? = nil) -> Command {
      return Command(indent: self.indent, base: self.base, mode: mode ?? self.mode, doc: doc)
    }
  }

  let width: Int
  var output = ""
  var column = 0
  /// The indentation of a line break that has not been written yet; it is only written
  /// with the next text, so that empty lines have no trailing spaces
  var pendingIndent: Int? = nil
  /// The indentation of the current line set by `nest` and `lineNest`, without `align`
  var lineBase = 0

  init(width: Int) {
    self.width = width
  }

  mutating func render(_ doc: CSDoc) {
    var stack = [Command(indent: 0, mode: .broken, doc: doc)]
    while let cmd = stack.popLast() {
      switch cmd.doc {
        case .empty, .breakParent:
          break
        case .text(let str):
          self.write(str)
        case .line:
          if self.isFlat(cmd.mode) {
            self.write(" ")
          } else {
            self.newline(cmd.indent, cmd.base)
          }
        case .softline:
          if !self.isFlat(cmd.mode) {
            self.newline(cmd.indent, cmd.base)
          }
        case .hardline:
          self.newline(cmd.indent, cmd.base)
        case .rawline:
          self.newline(0, 0)
          self.pendingIndent = nil
        case .choice(let flat, let broken):
          stack.append(cmd.with(self.isFlat(cmd.mode) ? flat : broken))
        case .blankline:
          self.newline(0, cmd.base)
          self.newline(cmd.indent, cmd.base)
        case .nest(let n, let doc):
          stack.append(Command(indent: cmd.indent + n, base: cmd.base + n, mode: cmd.mode,
                               doc: doc))
        case .align(let doc):
          stack.append(Command(indent: self.currentColumn, base: cmd.base, mode: cmd.mode,
                               doc: doc))
        case .lineNest(let n, let doc):
          stack.append(Command(indent: self.lineBase + n, base: self.lineBase + n,
                               mode: cmd.mode, doc: doc))
        case .padTo(let n):
          self.write(String(repeating: " ", count: max(1, n - self.currentColumn)))
        case .group(let doc, let broken):
          if !broken && self.fits(cmd.with(doc, mode: .flat), rest: stack) {
            stack.append(cmd.with(doc, mode: .hug(self.lines)))
          } else {
            stack.append(cmd.with(doc, mode: .broken))
          }
        case .concat(let docs):
          for doc in docs.reversed() {
            stack.append(cmd.with(doc))
          }
      }
    }
  }

  /// The column at which the next text is written.
  var currentColumn: Int {
    return self.pendingIndent ?? self.column
  }

  mutating func write(_ str: String) {
    if let indent = self.pendingIndent {
      self.output += String(repeating: " ", count: indent)
      self.column = indent
      self.pendingIndent = nil
    }
    self.output += str
    self.column += str.count
  }

  mutating func newline(_ indent: Int, _ base: Int) {
    self.lines += 1
    self.output += "\n"
    self.column = 0
    self.pendingIndent = indent
    self.lineBase = indent
  }

  /// Returns true if `cmd`, followed by the commands of `rest`, fits on the current line
  /// up to the next line break.
  func fits(_ cmd: Command, rest: [Command]) -> Bool {
    var remaining = self.width - self.currentColumn
    var stack = [cmd]
    var restIndex = rest.count
    while remaining >= 0 {
      let cmd: Command
      if let next = stack.popLast() {
        cmd = next
      } else if restIndex > 0 {
        restIndex -= 1
        cmd = rest[restIndex]
      } else {
        return true
      }
      switch cmd.doc {
        case .empty, .breakParent:
          break
        case .text(let str):
          remaining -= str.count
        case .line:
          if self.isFlat(cmd.mode) {
            remaining -= 1
          } else {
            return true
          }
        case .softline:
          if !self.isFlat(cmd.mode) {
            return true
          }
        case .hardline, .blankline, .rawline:
          return true
        case .choice(let flat, let broken):
          stack.append(cmd.with(self.isFlat(cmd.mode) ? flat : broken))
        case .nest(let n, let doc):
          stack.append(Command(indent: cmd.indent + n, mode: cmd.mode, doc: doc))
        case .align(let doc), .lineNest(_, let doc):
          stack.append(Command(indent: cmd.indent, mode: cmd.mode, doc: doc))
        case .padTo(let n):
          remaining -= max(1, n - (self.width - remaining))
        case .group(let doc, let broken):
          stack.append(Command(indent: cmd.indent, mode: broken ? .broken : cmd.mode, doc: doc))
        case .concat(let docs):
          for doc in docs.reversed() {
            stack.append(Command(indent: cmd.indent, mode: cmd.mode, doc: doc))
          }
      }
    }
    return false
  }
}

extension CSDoc: ExpressibleByStringLiteral {
  public init(stringLiteral value: String) {
    self = .text(value)
  }
}
