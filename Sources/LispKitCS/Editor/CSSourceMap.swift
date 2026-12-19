//
//  CSSourceMap.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation

///
/// A range of source code, given both as positions (lines and columns, as used by the
/// scanner and parser) and as UTF-16 offsets (as used by `NSString`, `NSRange`, TextKit
/// and most web editors). The end is exclusive.
///
public struct CSRange: Equatable, Hashable, CustomStringConvertible {
  public let start: CSPosition
  public let end: CSPosition
  /// The UTF-16 offsets of the range
  public let utf16: Range<Int>

  public init(start: CSPosition, end: CSPosition, utf16: Range<Int>) {
    self.start = start
    self.end = end
    self.utf16 = utf16
  }

  /// The range as an `NSRange`
  public var nsRange: NSRange {
    return NSRange(location: self.utf16.lowerBound, length: self.utf16.count)
  }

  /// True if the range is empty
  public var isEmpty: Bool {
    return self.utf16.isEmpty
  }

  /// Returns the range of `text` that this range denotes; `text` must be the source code
  /// the range was computed for.
  public func range(in text: String) -> Range<String.Index> {
    let utf16 = text.utf16
    let lower = utf16.index(utf16.startIndex, offsetBy: self.utf16.lowerBound)
    let upper = utf16.index(lower, offsetBy: self.utf16.count)
    return lower..<upper
  }

  public var description: String {
    return "\(self.start)-\(self.end)"
  }
}

///
/// Converts between the positions of the scanner (lines and columns that count Unicode
/// scalars, starting at 1), scalar indices and UTF-16 offsets of a source text. Lines end
/// with `\n`, `\r\n` or `\r`, as for the scanner.
///
public final class CSSourceMap {

  /// The source text
  public let text: String

  /// The Unicode scalars of the text
  public let scalars: [Unicode.Scalar]

  /// The scalar index at which each line starts; line 1 starts at index 0
  private let lineStarts: [Int]

  /// The UTF-16 offset of each scalar index, and of the end of the text
  private let utf16Offsets: [Int]

  public init(_ text: String) {
    self.text = text
    let scalars = Array(text.unicodeScalars)
    var lineStarts = [0]
    var utf16Offsets: [Int] = []
    utf16Offsets.reserveCapacity(scalars.count + 1)
    var offset = 0
    for (i, ch) in scalars.enumerated() {
      utf16Offsets.append(offset)
      offset += ch.utf16.count
      if ch == "\n" || (ch == "\r" && (i + 1 == scalars.count || scalars[i + 1] != "\n")) {
        lineStarts.append(i + 1)
      }
    }
    utf16Offsets.append(offset)
    self.scalars = scalars
    self.lineStarts = lineStarts
    self.utf16Offsets = utf16Offsets
  }

  /// The number of lines; an empty text and a text ending with a line break have an empty
  /// last line
  public var lineCount: Int {
    return self.lineStarts.count
  }

  /// The length of the text in UTF-16 code units
  public var utf16Length: Int {
    return self.utf16Offsets.last!
  }

  /// The scalar index of the start of `line` (1-based); clamped to the existing lines
  public func lineStart(_ line: Int) -> Int {
    return self.lineStarts[max(0, min(line - 1, self.lineStarts.count - 1))]
  }

  /// The scalar index of the end of `line`, excluding its line break
  public func lineEnd(_ line: Int) -> Int {
    guard line >= 1 && line < self.lineStarts.count else {
      return self.scalars.count
    }
    var end = self.lineStarts[line] - 1
    if end > 0 && self.scalars[end] == "\n" && self.scalars[end - 1] == "\r" {
      end -= 1
    }
    return end
  }

  /// The scalar index of `pos`; a column beyond the end of its line is clamped to the end
  /// of the line.
  public func scalarIndex(of pos: CSPosition) -> Int {
    guard pos.line <= self.lineStarts.count else {
      return self.scalars.count
    }
    let start = self.lineStart(pos.line)
    return min(start + max(0, pos.column - 1), self.lineEnd(pos.line))
  }

  /// The position of scalar index `index`
  public func position(ofScalar index: Int) -> CSPosition {
    let index = max(0, min(index, self.scalars.count))
    let line = self.lastIndex(in: self.lineStarts, notAbove: index)
    return CSPosition(line: line + 1, column: index - self.lineStarts[line] + 1)
  }

  /// The UTF-16 offset of scalar index `index`
  public func utf16Offset(ofScalar index: Int) -> Int {
    return self.utf16Offsets[max(0, min(index, self.scalars.count))]
  }

  /// The UTF-16 offset of `pos`
  public func utf16Offset(of pos: CSPosition) -> Int {
    return self.utf16Offset(ofScalar: self.scalarIndex(of: pos))
  }

  /// The scalar index at UTF-16 offset `offset`; an offset within a surrogate pair maps to
  /// its scalar
  public func scalarIndex(atUTF16Offset offset: Int) -> Int {
    return self.lastIndex(in: self.utf16Offsets, notAbove: max(0, offset))
  }

  /// The position at UTF-16 offset `offset`
  public func position(atUTF16Offset offset: Int) -> CSPosition {
    return self.position(ofScalar: self.scalarIndex(atUTF16Offset: offset))
  }

  /// The range between the scalar indices `start` and `end`
  public func range(scalars start: Int, _ end: Int) -> CSRange {
    let end = max(start, end)
    return CSRange(start: self.position(ofScalar: start),
                   end: self.position(ofScalar: end),
                   utf16: self.utf16Offset(ofScalar: start)..<self.utf16Offset(ofScalar: end))
  }

  /// The range between the positions `start` and `end`
  public func range(from start: CSPosition, to end: CSPosition) -> CSRange {
    return self.range(scalars: self.scalarIndex(of: start), self.scalarIndex(of: end))
  }

  /// The UTF-16 range of `line`, excluding its line break
  public func utf16Range(ofLine line: Int) -> Range<Int> {
    return self.utf16Offset(ofScalar: self.lineStart(line))..<self.utf16Offset(ofScalar: self.lineEnd(line))
  }

  /// Returns the largest index `i` of the sorted array `xs` with `xs[i] <= x`, or 0.
  private func lastIndex(in xs: [Int], notAbove x: Int) -> Int {
    var lo = 0
    var hi = xs.count - 1
    while lo < hi {
      let mid = (lo + hi + 1) / 2
      if xs[mid] <= x {
        lo = mid
      } else {
        hi = mid - 1
      }
    }
    return lo
  }
}
