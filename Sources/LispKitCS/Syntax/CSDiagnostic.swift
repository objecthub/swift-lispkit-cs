//
//  CSDiagnostic.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import LispKit

///
/// A syntax error or warning found while scanning, parsing or translating CS code.
///
public struct CSDiagnostic: Equatable, CustomStringConvertible {
  public enum Severity: Equatable {
    case error
    case warning
  }

  public let severity: Severity
  public let message: String
  public let pos: CSPosition
  public let end: CSPosition
  /// Is this an error caused by reaching the end of the input? A REPL can use this to ask
  /// for more input.
  public let atEndOfInput: Bool

  public init(_ severity: Severity,
              _ message: String,
              at pos: CSPosition,
              to end: CSPosition? = nil,
              atEndOfInput: Bool = false) {
    self.severity = severity
    self.message = message
    self.pos = pos
    self.end = end ?? pos
    self.atEndOfInput = atEndOfInput
  }

  public var isError: Bool {
    return self.severity == .error
  }

  public var description: String {
    return "\(self.pos): \(self.severity == .error ? "error" : "warning"): \(self.message)"
  }

  /// Converts this diagnostic into a LispKit runtime error.
  public func runtimeError(sourceId: UInt16) -> RuntimeError {
    return RuntimeError.custom("syntax error", self.message, [])
                       .at(self.pos.sourcePosition(sourceId))
  }
}

///
/// Collects diagnostics; shared by scanner, parser and translator.
///
public final class CSDiagnostics {
  public private(set) var all: [CSDiagnostic] = []
  public let limit: Int

  public init(limit: Int = 100) {
    self.limit = limit
  }

  public var errorCount: Int {
    return self.all.filter { $0.isError }.count
  }

  public var hasErrors: Bool {
    return self.all.contains { $0.isError }
  }

  public var limitReached: Bool {
    return self.errorCount >= self.limit
  }

  public func error(_ message: String,
                    at pos: CSPosition,
                    to end: CSPosition? = nil,
                    atEndOfInput: Bool = false) {
    guard !self.limitReached else {
      return
    }
    self.all.append(CSDiagnostic(.error, message, at: pos, to: end,
                                 atEndOfInput: atEndOfInput))
  }

  public func warning(_ message: String, at pos: CSPosition, to end: CSPosition? = nil) {
    self.all.append(CSDiagnostic(.warning, message, at: pos, to: end))
  }

  public func append(_ diagnostics: [CSDiagnostic]) {
    self.all.append(contentsOf: diagnostics)
  }
}
