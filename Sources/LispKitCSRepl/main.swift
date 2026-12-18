//
//  main.swift
//  LispKitCSRepl
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import CommandLineKit
import LispKit
import LispKitCS
import LispKitTools

///
/// `lispkit-cs` is a command-line read-eval-print loop for LispKit CS. It is built on
/// `LispKitRepl` of LispKitTools, which provides line editing, history and the command-line
/// flags of LispKit's own REPL, and replaces the Scheme-specific parts:
///
/// - Input is read until it forms a complete CS statement; an empty line ends incomplete
///   input.
/// - Results are printed in CS syntax; definitions and void print nothing.
/// - Programs (`lispkit-cs program.cs arg ...`) and preludes (`-p prelude.cs`) are CS files.
/// - Libraries imported with `-i` are imported into the CS environment.
///
/// `--references` enables spreadsheet references (`A1`, `B2:C5`).
///
final class CSReplTool: LispKitRepl {

  /// Flag that enables spreadsheet references; registered with `flags` in the initializer
  private(set) var references: Option!

  /// The CS context, created after the LispKit context is configured
  private(set) var cs: CSContext?

  /// The environment in which CS code is evaluated
  private(set) var env: Env?

  /// The options for parsing programs and input
  private var options: CSOptions {
    return CSOptions(referencesEnabled: self.references.wasSet)
  }

  /// Libraries to import into the CS environment, in addition to the default ones
  private var libraries: [[String]] = []

  init() {
    super.init(name: "LispKit CS",
               version: LispKitContext.implementationVersion ?? "",
               build: "",
               copyright: "Copyright © 2016–2026 Matthias Zenger. All rights reserved.",
               prompt: "cs> ")
    self.references = self.flags.option(nil, "references",
                                        description: "Enables spreadsheet references.")
  }

  // MARK: - Configuration

  /// Collects the libraries given by `-i`, `--lispkit` and `--r7rs`; they are imported into
  /// the CS environment when it is created.
  override func importLibraries(_ initialLibraries: [String]) -> Bool {
    var libs = initialLibraries
    if self.lispkit.wasSet {
      libs.append("lispkit base")
    } else if self.r7rs.wasSet {
      libs.append("scheme base")
    }
    libs.append(contentsOf: self.importLibs.value)
    for lib in libs {
      var name = lib
      if name.first == "(" && name.last == ")" {
        name.removeFirst()
        name.removeLast()
      }
      self.libraries.append(name.split(separator: " ").map(String.init))
    }
    return true
  }

  /// Sets up CS (the last configuration step) and runs the prelude given with `-p` as a CS
  /// file. LispKit's default prelude is a Scheme file and is not loaded.
  override func loadPrelude() -> Bool {
    guard let context = self.context else {
      return false
    }
    do {
      let cs = try CSContext.shared(in: context)
      self.cs = cs
      self.env = try cs.makeEnvironment(importing: CSContext.defaultLibraries + self.libraries)
    } catch let error as RuntimeError {
      print("cannot set up LispKit CS: \(error.printableDescription(context: context))")
      return false
    } catch {
      print("cannot set up LispKit CS: \(error.localizedDescription)")
      return false
    }
    if let path = self.prelude.value {
      if case .error(let err) = self.evaluate(file: path) {
        return self.printError("cannot evaluate prelude \(path): " +
                               (self.cs?.printableDescription(of: err) ??
                                err.printableDescription(context: context)))
      }
    }
    return true
  }

  // MARK: - Evaluation

  /// Evaluates the CS program in file `path` and returns its result, or an error.
  private func evaluate(file path: String) -> Expr {
    guard let context = self.context, let cs = self.cs, let env = self.env else {
      return .false
    }
    let current = context.fileHandler.currentDirectoryPath
    let filename = context.fileHandler.filePath(forFile: path, relativeTo: current) ??
                   context.fileHandler.path(path, relativeTo: current)
    let url = URL(fileURLWithPath: filename)
    do {
      let source = try String(contentsOf: url, encoding: .utf8)
      return try cs.eval(program: source,
                         sourceId: context.sources.obtainSourceId(for: url),
                         options: self.options,
                         in: env)
    } catch let error as RuntimeError {
      return .error(error)
    } catch {
      return .error(RuntimeError.os(error))
    }
  }

  /// Evaluates a CS program given on the command line. On failure, `run()` sets the exit
  /// status to 1.
  override func execute(file path: String) -> Bool {
    guard let context = self.context else {
      return false
    }
    let res = self.evaluate(file: path)
    if context.evaluator.exitTriggered {
      return self.handleExit(with: context.evaluator.exitObject ?? .true)
    }
    if case .error(_) = res {
      self.printResult(res)
      return false
    }
    return true
  }

  /// Evaluates one complete CS input.
  override func execute(command buffer: String) -> Expr {
    guard let cs = self.cs, let env = self.env else {
      return .false
    }
    do {
      return try cs.eval(program: buffer, options: self.options, in: env)
    } catch let error as RuntimeError {
      return .error(error)
    } catch {
      return .error(RuntimeError.os(error))
    }
  }

  /// Prints a result in CS syntax, and errors in LispKit's format with CS call traces.
  override func printResult(_ res: Expr) {
    guard let cs = self.cs else {
      return super.printResult(res)
    }
    switch res {
      case .void:
        break
      case .error(let err):
        self.terminal.print("\(cs.printableDescription(of: err))\n")
      default:
        self.terminal.print(cs.printer.write(res) + "\n")
    }
  }

  // MARK: - Read-eval-print loop

  override func runRepl() -> Bool {
    guard let context = self.context, let cs = self.cs, let env = self.env else {
      return false
    }
    let repl = CSRepl(cs: cs, env: env, options: self.options)
    let prompt = self.prompt.value ?? "cs> "
    let continuation = String(repeating: ".", count: max(prompt.count - 1, 1)) + " "
    defer {
      self.prompt.value = prompt
    }
    var input: [String] = []
    while true {
      self.prompt.value = repl.isContinuing ? continuation : prompt
      // Without a terminal, `readCommand` returns lines with their line break
      guard var line = self.readCommand() else {
        return true
      }
      while line.hasSuffix("\n") || line.hasSuffix("\r") {
        line.removeLast()
      }
      input.append(line)
      let result = repl.evaluate(line: line)
      if context.evaluator.exitTriggered {
        return self.handleExit(with: context.evaluator.exitObject ?? .true)
      }
      switch result {
        case .incomplete:
          continue
        case .value(let str):
          if let str {
            self.terminal.print(str + "\n")
          }
        case .error(let message):
          self.terminal.print(message + "\n")
      }
      let entry = input.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
      if !entry.isEmpty {
        self.lineReader?.addHistory(entry)
      }
      input.removeAll()
    }
  }
}

// MARK: - Main

let tool = CSReplTool()
guard tool.flagsValid() else {
  exit(1)
}
guard tool.shouldRunRepl() else {
  exit(0)
}
var features = ["repl"]
if tool.runloop.wasSet {
  features.append("runloop")
}
guard tool.configurationSuccessfull(features: features) else {
  exit(1)
}
if tool.runloop.wasSet {
  // Execute the read-eval-print loop in a new thread, so that the main thread can run the
  // run loop for asynchronous APIs
  tool.toolMessage = "[enabled run loop]"
  let main = Thread {
    _ = tool.run()
    tool.release()
    exit(tool.exitStatus)
  }
  main.stackSize = (tool.systemStackSize.value ?? (12 * 1024)) * 1024
  main.qualityOfService = .userInitiated
  main.start()
  RunLoop.current.run()
} else {
  _ = tool.run()
  tool.release()
  exit(tool.exitStatus)
}
