//
//  WorkbookModel.swift
//  CS Sheets
//
//  Created by Matthias Zenger on 19/12/2026.
//

import Foundation
import Observation
import LispKit
import LispKitCS

///
/// Collects the console output of LispKit, e.g. of `display`.
///
final class ConsoleDelegate: ContextDelegate {
  var output: (String) -> Void = { _ in }

  func print(_ str: String) {
    self.output(str)
  }

  func read() -> String? {
    return nil
  }
}

///
/// A workbook: the sheets of a folder of CSV files and a CS program, the script, whose
/// definitions the formulas of the sheets can use. Each workbook has a LispKit context of
/// its own. All evaluation happens on the main thread.
///
@Observable
final class WorkbookModel {

  /// Where the sheets of a workbook come from
  enum Source: Equatable {
    /// A sample of the app bundle, e.g. `Store`: `Store.csv`, its tables `Store.*.csv` and
    /// the script `Store.lcs`
    case sample(String)
    /// A folder with CSV files and an optional script `Script.lcs`
    case folder(URL)
  }

  /// The position of a cell
  typealias Position = CSGridSheet.Position

  /// The source of the workbook
  let source: Source

  /// The title of the workbook
  let title: String

  /// The LispKit context and its delegate; the CS context refers to the context without
  /// retaining it
  @ObservationIgnored private let delegate: ConsoleDelegate
  @ObservationIgnored let context: LispKitContext
  @ObservationIgnored let cs: CSContext

  /// The environment of the workbook's formulas and script
  @ObservationIgnored let env: Env

  /// The workbook
  @ObservationIgnored let book: CSWorkbook

  /// The names of the sheets
  private(set) var sheetNames: [String] = []

  /// The index of the current sheet
  var sheetIndex: Int = 0 {
    didSet {
      self.selection = Position(column: 0, row: 0)
    }
  }

  /// The selected cell of the current sheet
  var selection = Position(column: 0, row: 0)

  /// The script
  var script: String = ""

  /// The console output
  private(set) var console: String = ""

  /// Incremented whenever cells may show different values, so that views reading cells
  /// update
  private(set) var version: Int = 0

  /// The error of the last failed attempt to set a cell
  var inputError: String? = nil

  /// Loads the workbook of `source`.
  init(_ source: Source) throws {
    self.source = source
    let delegate = ConsoleDelegate()
    self.delegate = delegate
    self.context = LispKitContext(delegate: delegate,
                                  commandLineArguments: [],
                                  includeDocumentPath: nil)
    try self.context.bootstrap()
    self.cs = try CSContext.shared(in: self.context)
    self.env = try self.cs.makeEnvironment()
    self.book = try CSWorkbook(cs: self.cs, env: self.env)
    switch source {
      case .sample(let name):
        self.title = name
        if let url = Bundle.main.url(forResource: name, withExtension: "csv") {
          try self.book.addSheet(contentsOf: url)
        }
        if let url = Bundle.main.url(forResource: name, withExtension: "lcs") {
          self.script = try String(contentsOf: url, encoding: .utf8)
        }
      case .folder(let url):
        self.title = url.lastPathComponent
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
          if accessing {
            url.stopAccessingSecurityScopedResource()
          }
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: url.path)
        // Sheets are CSV files without a period in their name; `Name.Table.csv` are tables
        for file in files.sorted() where file.hasSuffix(".csv") &&
                                         !file.dropLast(4).contains(".") {
          try self.book.addSheet(contentsOf: url.appendingPathComponent(file))
        }
        let script = url.appendingPathComponent(WorkbookModel.scriptName)
        if FileManager.default.fileExists(atPath: script.path) {
          self.script = try String(contentsOf: script, encoding: .utf8)
        }
    }
    if self.book.sheets.isEmpty {
      try self.book.addSheet(named: "Sheet1")
    }
    self.sheetNames = self.book.sheets.map { $0.name }
    delegate.output = { [weak self] str in
      self?.console += str
    }
    self.runScript(clearConsole: true)
  }

  /// The name of the script of a folder
  static let scriptName = "Script.lcs"

  /// The current sheet
  var sheet: CSGridSheet {
    return self.book.sheets[self.sheetIndex]
  }

  /// The number of columns and rows to show: the used area and some room to grow
  var gridSize: (columns: Int, rows: Int) {
    _ = self.version
    let area = self.sheet.usedArea
    return (max(26, (area?.columns.upperBound ?? 0) + 4),
            max(60, (area?.rows.upperBound ?? 0) + 20))
  }

  // MARK: - Cells

  /// The text shown in a cell; computes pending formulas
  func text(_ pos: Position) -> String {
    _ = self.version
    return self.sheet.text(column: pos.column, row: pos.row)
  }

  /// The result of a cell; computes pending formulas
  func result(_ pos: Position) -> CSFormulaResult {
    _ = self.version
    return self.sheet.result(column: pos.column, row: pos.row)
  }

  /// True if the cell holds a formula
  func isFormula(_ pos: Position) -> Bool {
    _ = self.version
    return self.sheet.formula(column: pos.column, row: pos.row) != nil
  }

  /// The input of a cell, as shown in the formula bar
  func input(_ pos: Position) -> String {
    _ = self.version
    return self.sheet.input(column: pos.column, row: pos.row)
  }

  /// The name of a cell, e.g. `B3`
  static func name(_ pos: Position) -> String {
    return CSReferenceName.cell(column: pos.column, row: pos.row)
  }

  /// Sets the selected cell to `input`, as if it was typed into the cell. Returns false
  /// and sets `inputError` if the input is a formula with a syntax error.
  @discardableResult
  func commit(_ input: String) -> Bool {
    do {
      try self.sheet.set(input: input, column: self.selection.column,
                         row: self.selection.row)
      self.inputError = nil
      self.version += 1
      return true
    } catch let error as RuntimeError {
      self.inputError = error.message
    } catch {
      self.inputError = error.localizedDescription
    }
    return false
  }

  /// Empties the selected cell.
  func clearSelection() {
    self.sheet.set(.void, column: self.selection.column, row: self.selection.row)
    self.version += 1
  }

  /// Moves the selection by `columns` and `rows`.
  func moveSelection(columns: Int, rows: Int) {
    let size = self.gridSize
    self.selection = Position(column: min(max(0, self.selection.column + columns), size.columns - 1),
                              row: min(max(0, self.selection.row + rows), size.rows - 1))
  }

  /// Describes the dependencies of a formula result, e.g. `B2, Data.A1:A9`
  func dependencies(_ pos: Position) -> String {
    return self.result(pos).dependencies.map { dependency -> String in
      switch dependency {
        case .cell(let sheet, let column, let row):
          return self.qualified(sheet, CSReferenceName.cell(column: column, row: row))
        case .range(let sheet, let c1, let r1, let c2, let r2):
          return self.qualified(sheet, CSReferenceName.range(column1: c1, row1: r1,
                                                            column2: c2, row2: r2))
        case .table(let sheet, let name):
          return "\(sheet.name).\(name)"
      }
    }.joined(separator: ", ")
  }

  private func qualified(_ sheet: CSSheet, _ name: String) -> String {
    return sheet === self.sheet ? name : "\(sheet.name).\(name)"
  }

  // MARK: - Script

  /// The options of the script: CS syntax with references, which refer to the current
  /// sheet
  static let scriptOptions = CSOptions(syntax: .cs, referencesEnabled: true)

  /// Evaluates the script in the environment of the workbook, so that formulas can use its
  /// definitions, and recomputes all formulas.
  func runScript(clearConsole: Bool = false) {
    if clearConsole {
      self.console = ""
    }
    self.cs.defaultSheet = self.sheet
    defer {
      self.cs.defaultSheet = nil
    }
    do {
      let result = try self.cs.eval(program: self.script,
                                    options: WorkbookModel.scriptOptions,
                                    in: self.env)
      if case .void = result {
      } else {
        self.console += "⇒ " + self.cs.write(result) + "\n"
      }
    } catch let error as RuntimeError {
      self.console += "error: " + self.cs.printableDescription(of: error) + "\n"
    } catch {
      self.console += "error: \(error.localizedDescription)\n"
    }
    // Definitions are no dependencies: recompute all formulas
    self.book.invalidateFormulas()
    self.version += 1
  }

  func clearConsole() {
    self.console = ""
  }

  // MARK: - Saving

  /// True if the workbook can be saved, i.e. it was loaded from a folder
  var canSave: Bool {
    if case .folder(_) = self.source {
      return true
    }
    return false
  }

  /// Writes the sheets and the script back to the folder of the workbook. Named tables are
  /// not written; they are data given by the files.
  func save() throws {
    guard case .folder(let url) = self.source else {
      return
    }
    let accessing = url.startAccessingSecurityScopedResource()
    defer {
      if accessing {
        url.stopAccessingSecurityScopedResource()
      }
    }
    for sheet in self.book.sheets {
      try sheet.csv.write(to: url.appendingPathComponent(sheet.name + ".csv"),
                          atomically: true, encoding: .utf8)
    }
    try self.script.write(to: url.appendingPathComponent(WorkbookModel.scriptName),
                          atomically: true, encoding: .utf8)
  }
}
