//
//  CSRepl.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import LispKit

/// The outcome of entering a line into a CS REPL.
public enum CSReplResult: Equatable {

  /// The input ends in the middle of a construct; the REPL waits for more lines.
  case incomplete

  /// The input was evaluated. The associated value is the written form of the result, or
  /// nil if the result is void and nothing should be printed.
  case value(String?)

  /// The input has syntax errors or its evaluation failed; the associated value is the
  /// error message in LispKit's format.
  case error(String)
}

///
/// `CSRepl` implements the logic of a read-eval-print loop for CS [F9]. It collects lines
/// until they form complete input, evaluates the input in its environment and returns the
/// result written with the CS printer. Output of the evaluated code goes to the delegate of
/// the LispKit context. Input that ends in a definition or an import prints nothing.
///
/// Entering an empty line while the input is incomplete evaluates what was entered so far,
/// so that its syntax errors get reported.
///
public final class CSRepl {

  /// The CS context
  public let cs: CSContext

  /// The environment in which input is evaluated
  public let env: Env

  /// The source id used for positions in error messages
  public let sourceId: UInt16

  /// The options for parsing input, e.g. whether spreadsheet references are enabled
  public let options: CSOptions

  /// The lines entered so far for incomplete input
  public private(set) var pending: String = ""

  public init(cs: CSContext,
              env: Env,
              sourceId: UInt16 = SourceManager.consoleSourceId,
              options: CSOptions = .program) {
    self.cs = cs
    self.options = options
    self.env = env
    self.sourceId = sourceId
  }

  /// True if the REPL waits for more lines of incomplete input.
  public var isContinuing: Bool {
    return !self.pending.isEmpty
  }

  /// Enters `line` and evaluates the input once it is complete.
  public func evaluate(line: String) -> CSReplResult {
    let input = self.pending.isEmpty ? line : self.pending + "\n" + line
    let parsed = self.cs.parse(program: input, options: self.options)
    let blank = line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    if parsed.isIncomplete && !blank {
      self.pending = input
      return .incomplete
    }
    self.pending = ""
    let (_, diagnostics) = self.cs.translate(parsed)
    let errors = diagnostics.filter { $0.isError }
    guard errors.isEmpty else {
      return .error(errors.map {
        self.cs.printableDescription(of: $0.runtimeError(sourceId: self.sourceId))
      }.joined(separator: "\n"))
    }
    do {
      let result = try self.cs.eval(program: input,
                                    sourceId: self.sourceId,
                                    options: self.options,
                                    in: self.env)
      // Definitions and imports print nothing, like a void result
      switch parsed.statements.last {
        case .none, .definition(_), .importDecl(_, _):
          return .value(nil)
        case .expression(_):
          break
      }
      if case .void = result {
        return .value(nil)
      }
      return .value(self.cs.printer.replForm(result))
    } catch let error as RuntimeError {
      return .error(self.cs.printableDescription(of: error))
    } catch {
      return .error(self.cs.printableDescription(of: RuntimeError.os(error)))
    }
  }

  /// Discards incomplete input.
  public func reset() {
    self.pending = ""
  }
}
