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
/// - Programs (`lispkit-cs program.lcs arg ...`) and preludes (`-p prelude.lcs`) are CS files.
/// - Libraries imported with `-i` are imported into the CS environment.
///
/// `--references` enables spreadsheet references (`A1`, `B2:C5`). `--sheet data.csv` loads
/// a CSV file into a sheet named after the file (`data`), with the files `data.<table>.csv`
/// next to it as its named tables; it implies `--references`. The
/// first sheet is the current sheet of the REPL, so `A1` and `self` refer to it, and fields
/// starting with `=` are formulas. Sheets are kept in a `CSWorkbook`.
///
/// `--format`, `--to-lispkit` and `--to-cs` print the program file formatted, converted
/// into LispKit syntax, or converted from LispKit syntax into CS, instead of running it.
///
final class CSReplTool: LispKitRepl {

  /// Flag that enables spreadsheet references; registered with `flags` in the initializer
  private(set) var references: Option!

  /// CSV files to load as sheets
  private(set) var sheets: RepeatedArgument<String>!

  /// Flags that print the program file formatted or converted instead of running it
  private(set) var format: Option!
  private(set) var toLispKit: Option!
  private(set) var toCS: Option!

  /// The workbook with the sheets loaded with `--sheet`
  private(set) var workbook: CSWorkbook?

  /// The CS context, created after the LispKit context is configured
  private(set) var cs: CSContext?

  /// The environment in which CS code is evaluated
  private(set) var env: Env?

  /// The options for parsing programs and input
  private var options: CSOptions {
    return CSOptions(referencesEnabled: self.references.wasSet || self.sheets.wasSet)
  }

  /// Libraries to import into the environment, after the CS default libraries
  private var libraries: [[String]] = []

  init() {
    super.init(name: "LispKit CS",
               version: LispKitContext.implementationVersion ?? "",
               build: "",
               copyright: "Copyright © 2016–2026 Matthias Zenger. All rights reserved.",
               prompt: "cs> ")
    self.references = self.flags.option(nil, "references",
                                        description: "Enables spreadsheet references.")
    self.sheets = self.flags.strings(nil, "sheet",
                                     paramIdent: "file.csv",
                                     description: "Loads a CSV file as a sheet; the first " +
                                                  "sheet is the current sheet.",
                                     greedy: false)
    self.format = self.flags.option(nil, "format",
                                    description: "Prints the CS program file formatted " +
                                                 "instead of running it.")
    self.toLispKit = self.flags.option(nil, "to-lispkit",
                                       description: "Prints the CS program file in LispKit " +
                                                    "syntax instead of running it.")
    self.toCS = self.flags.option(nil, "to-cs",
                                  description: "Prints the LispKit program file in CS " +
                                               "syntax instead of running it.")
  }

  // MARK: - Configuration

  /// Collects the libraries to import into the environment: `(lispkit base)` and
  /// `(lispkit date-time)`, or `(scheme base)` with `--r7rs`, followed by the libraries given
  /// by `-i`.
  override func importLibraries(_ initialLibraries: [String]) -> Bool {
    var libs = initialLibraries
    if self.r7rs.wasSet && !self.lispkit.wasSet {
      libs.append("scheme base")
    } else {
      libs.append(contentsOf: ["lispkit base", "lispkit date-time"])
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

  /// Adds the resources in `root` (given with `-r`) to the search paths. Unlike LispKit's
  /// REPL, this does not make `root/Prelude.scm` the prelude: the prelude is a CS file.
  override func setupBinaryBundle(root: URL) -> Bool {
    if let context = self.context {
      CSPackageResources.addSearchPaths(for: root, to: context)
    }
    return true
  }

  /// Sets up the resources given with `-r`. When built with the Swift Package Manager,
  /// LispKit does not bundle its resources; without `-r`, they are taken from the source
  /// code of LispKit.
  override func setupRootPaths(includeInternalResources: Bool) -> Bool {
    guard super.setupRootPaths(includeInternalResources: includeInternalResources) else {
      return false
    }
    #if SWIFT_PACKAGE
    if !self.roots.wasSet {
      guard let root = CSPackageResources.lispKitResources() else {
        print("cannot find the resources of LispKit; use " +
              "-r <LispKit>/Sources/LispKit/Resources")
        return false
      }
      return self.setupBinaryBundle(root: root)
    }
    #endif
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
      // CS code is evaluated in LispKit's interaction environment, like Scheme code in
      // LispKit's REPL, so that `load` and `interaction-environment` refer to it
      let env = try cs.environment
      try cs.importLibraries(self.libraries, into: env)
      self.env = env
      try self.loadSheets(cs: cs, env: env)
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

  /// Loads the CSV files given with `--sheet` into a workbook; each sheet is named after
  /// its file and bound in `env`. The first sheet becomes the current sheet.
  private func loadSheets(cs: CSContext, env: Env) throws {
    guard let context = self.context, !self.sheets.value.isEmpty else {
      return
    }
    let workbook = try CSWorkbook(cs: cs, env: env)
    let current = context.fileHandler.currentDirectoryPath
    for path in self.sheets.value {
      try workbook.addSheet(contentsOf: URL(fileURLWithPath:
                                              context.fileHandler.path(path, relativeTo: current)))
    }
    cs.defaultSheet = workbook.sheets.first
    self.workbook = workbook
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
    if self.format.wasSet || self.toLispKit.wasSet || self.toCS.wasSet {
      return self.convert(file: path)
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

  /// Prints the program in file `path` formatted or converted, with its diagnostics.
  private func convert(file path: String) -> Bool {
    guard let cs = self.cs else {
      return false
    }
    guard let source = try? String(contentsOfFile: path, encoding: .utf8) else {
      print("cannot read \(path)")
      return false
    }
    let result: CSFormatResult
    if self.toLispKit.wasSet {
      result = cs.convert(program: source, from: .cs, to: .lispkit, options: self.options)
    } else if self.toCS.wasSet {
      result = cs.convert(program: source, from: .lispkit, to: .cs, options: self.options)
    } else {
      result = cs.format(program: source, options: self.options)
    }
    for diagnostic in result.diagnostics {
      FileHandle.standardError.write(
        "\(path):\(diagnostic)\n".data(using: .utf8)!)
    }
    if let text = result.text {
      print(text, terminator: "")
      return true
    }
    return false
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
        self.terminal.print(cs.printer.replForm(res) + "\n")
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
