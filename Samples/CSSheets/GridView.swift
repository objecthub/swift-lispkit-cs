//
//  GridView.swift
//  CS Sheets
//
//  Created by Matthias Zenger on 19/12/2026.
//

import SwiftUI
import LispKit
import LispKitCS

///
/// The cells of the current sheet. Cells show their values, computing pending formulas
/// lazily; the cells referred to by the formula being edited are outlined, and the regions
/// of named tables are tinted. The context menus of cells and headers offer the commands of
/// `CellCommands`, `RowCommands` and `ColumnCommands`.
///
struct GridView: View {
  let model: WorkbookModel

  /// The references of the formula being edited
  let references: [(sheet: String?, reference: CSReference)]

  /// Called when the selected cell is clicked or tapped again
  var onEdit: () -> Void = {}

  /// Called to define a named table for the selected area
  var onDefineTable: () -> Void = {}

  #if os(macOS)
  /// Has the grid the keyboard focus, so that copy, paste, delete and the arrow keys apply
  /// to the selected cells?
  @FocusState private var focused: Bool
  #endif

  static let cellWidth: CGFloat = 104
  static let cellHeight: CGFloat = 26
  static let headerWidth: CGFloat = 44

  /// The colors of the outlines of references
  static let referenceColors: [Color] = [.blue, .red, .purple, .green, .orange, .pink, .teal]

  var body: some View {
    let size = self.model.gridSize
    let outlines = self.outlines(size)
    let tables = self.tableCells(size)
    let area = self.model.selectedArea
    let grid = ScrollView([.horizontal, .vertical]) {
      LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
        Section {
          ForEach(0..<size.rows, id: \.self) { row in
            HStack(spacing: 0) {
              Text(CSReferenceName.row(row))
                .font(.caption.monospacedDigit())
                .foregroundStyle(area.rows.contains(row) ? .primary : .secondary)
                .frame(width: GridView.headerWidth, height: GridView.cellHeight)
                .background(.bar)
                .contentShape(Rectangle())
                .contextMenu {
                  RowCommands(model: self.model, row: row)
                }
              ForEach(0..<size.columns, id: \.self) { column in
                let pos = WorkbookModel.Position(column: column, row: row)
                CellView(model: self.model, pos: pos, outline: outlines[pos], table: tables[pos])
                  .onTapGesture {
                    self.tap(pos)
                  }
                  .contextMenu {
                    CellCommands(model: self.model, pos: pos, onDefineTable: self.onDefineTable)
                  }
              }
            }
          }
        } header: {
          HStack(spacing: 0) {
            Color.clear.frame(width: GridView.headerWidth, height: GridView.cellHeight)
            ForEach(0..<size.columns, id: \.self) { column in
              Text(CSReferenceName.column(column))
                .font(.caption.bold())
                .foregroundStyle(area.columns.contains(column) ? .primary : .secondary)
                .frame(width: GridView.cellWidth, height: GridView.cellHeight)
                .contentShape(Rectangle())
                .contextMenu {
                  ColumnCommands(model: self.model, column: column)
                }
            }
          }
          .background(.bar)
        }
      }
    }
    #if os(macOS)
    grid
      .focusable()
      .focused(self.$focused)
      .focusEffectDisabled()
      .onCommand(#selector(NSText.copy(_:))) {
        self.model.copySelection()
      }
      .onCommand(#selector(NSText.paste(_:))) {
        self.model.paste()
      }
      .onDeleteCommand {
        self.model.clearSelection()
      }
      .onMoveCommand { direction in
        let extend = NSEvent.modifierFlags.contains(.shift)
        switch direction {
          case .up:
            self.model.moveSelection(columns: 0, rows: -1, extend: extend)
          case .down:
            self.model.moveSelection(columns: 0, rows: 1, extend: extend)
          case .left:
            self.model.moveSelection(columns: -1, rows: 0, extend: extend)
          case .right:
            self.model.moveSelection(columns: 1, rows: 0, extend: extend)
          @unknown default:
            break
        }
      }
    #else
    grid
    #endif
  }

  /// Selects a cell; tapping the selected cell edits it. On macOS, a click with the shift
  /// key extends the selected area.
  private func tap(_ pos: WorkbookModel.Position) {
    #if os(macOS)
    if NSEvent.modifierFlags.contains(.shift) {
      self.model.select(pos, extend: true)
      self.focused = true
      return
    }
    #endif
    // A double-tap gesture would delay every single tap: tapping the selected cell edits
    // it instead
    if self.model.selection == pos && self.model.anchor == nil {
      self.onEdit()
    } else {
      self.model.select(pos)
      #if os(macOS)
      self.focused = true
      #endif
    }
  }

  /// The outline colors of the cells referred to by the formula being edited
  private func outlines(_ size: (columns: Int, rows: Int)) -> [WorkbookModel.Position: Color] {
    var result: [WorkbookModel.Position: Color] = [:]
    for (i, (sheet, ref)) in self.references.enumerated()
        where (sheet == nil || sheet == self.model.sheet.name) && !ref.isInvalid {
      let color = GridView.referenceColors[i % GridView.referenceColors.count]
      let to = ref.to ?? ref.from
      let columns = ref.from.column.flatMap { c1 in to.column.map { c2 in min(c1, c2)...max(c1, c2) } }
                      ?? 0...(size.columns - 1)
      let rows = ref.from.row.flatMap { r1 in to.row.map { r2 in min(r1, r2)...max(r1, r2) } }
                   ?? 0...(size.rows - 1)
      for column in columns.clamped(to: 0...(size.columns - 1)) {
        for row in rows.clamped(to: 0...(size.rows - 1)) {
          result[WorkbookModel.Position(column: column, row: row)] = color
        }
      }
    }
    return result
  }

  /// The cells of the regions of named tables: true for header cells
  private func tableCells(_ size: (columns: Int, rows: Int)) -> [WorkbookModel.Position: Bool] {
    var result: [WorkbookModel.Position: Bool] = [:]
    for (_, area) in self.model.tableAreas {
      for row in area.rows.clamped(to: 0...(size.rows - 1)) {
        for column in area.columns.clamped(to: 0...(size.columns - 1)) {
          result[WorkbookModel.Position(column: column, row: row)] = row == area.rows.lowerBound
        }
      }
    }
    return result
  }
}

///
/// A cell of the grid
///
struct CellView: View {
  let model: WorkbookModel
  let pos: WorkbookModel.Position
  let outline: Color?
  /// nil if the cell is not part of a named table, true for the header row of a table
  let table: Bool?

  var body: some View {
    let result = self.model.result(self.pos)
    let selected = self.model.selection == self.pos
    let inArea = self.model.selectedArea.contains(column: self.pos.column, row: self.pos.row)
    Group {
      if let error = result.error {
        Text("#ERROR")
          .foregroundStyle(.red)
          .help(error.message)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        Text(self.model.text(self.pos))
          .fontWeight(self.table == true ? .semibold : .regular)
          .foregroundStyle(self.model.isFormula(self.pos) ? Color.primary : Color.primary.opacity(0.85))
          .frame(maxWidth: .infinity, alignment: CellView.alignment(result.value))
      }
    }
    .font(.system(.callout))
    .lineLimit(1)
    .padding(.horizontal, 4)
    .frame(width: GridView.cellWidth, height: GridView.cellHeight)
    .background(self.table.map { Color.green.opacity($0 ? 0.2 : 0.07) } ?? Color.clear)
    .background(inArea ? Color.accentColor.opacity(0.15) : Color.clear)
    .overlay {
      Rectangle().stroke(Color.gray.opacity(0.25), lineWidth: 0.5)
    }
    .overlay {
      if selected {
        Rectangle().stroke(Color.accentColor, lineWidth: 2)
      } else if let outline = self.outline {
        Rectangle().stroke(outline, style: StrokeStyle(lineWidth: 1.5, dash: [4, 2]))
      }
    }
    .contentShape(Rectangle())
  }

  /// Numbers are aligned to the right, everything else to the left
  static func alignment(_ value: Expr?) -> Alignment {
    switch value {
      case .some(.fixnum(_)), .some(.bignum(_)), .some(.rational(_, _)), .some(.flonum(_)):
        return .trailing
      default:
        return .leading
    }
  }
}

///
/// The commands on cells, for the context menu of the cell at `pos` and, with `pos` nil, the
/// toolbar menu. They apply to the selected area if it contains the cell, and otherwise
/// to the cell alone. Only the toolbar menu has keyboard shortcuts.
///
struct CellCommands: View {
  let model: WorkbookModel
  var pos: WorkbookModel.Position? = nil
  var onDefineTable: () -> Void = {}

  var body: some View {
    let area = self.pos.map { pos in
      self.model.selectedArea.contains(column: pos.column, row: pos.row)
        ? self.model.selectedArea : CSArea(columns: pos.column...pos.column, rows: pos.row...pos.row)
    } ?? self.model.selectedArea
    if let pos = self.pos, pos != self.model.selection {
      Button("Extend Selection to Here", systemImage: "rectangle.dashed") {
        self.model.select(pos, extend: true)
      }
      Divider()
    }
    Button("Copy", systemImage: "doc.on.doc") {
      _ = self.model.target(self.pos)
      self.model.copySelection()
    }
    Button("Paste", systemImage: "doc.on.clipboard") {
      _ = self.model.target(self.pos)
      self.model.paste()
    }
    Button("Clear", systemImage: "eraser") {
      _ = self.model.target(self.pos)
      self.model.clearSelection()
    }
    Divider()
    self.shortcut(Button("Fill Down", systemImage: "arrow.down.to.line") {
      _ = self.model.target(self.pos)
      self.model.fill(.down)
    }, "d")
    .disabled(area.rows.count < 2)
    self.shortcut(Button("Fill Right", systemImage: "arrow.right.to.line") {
      _ = self.model.target(self.pos)
      self.model.fill(.right)
    }, "l")
    .disabled(area.columns.count < 2)
    if let pos = self.pos, let formula = self.model.sheet.formula(column: pos.column, row: pos.row) {
      Divider()
      Button(formula.syntax == .cs ? "Convert to LispKit Syntax" : "Convert to CS Syntax",
             systemImage: "arrow.left.arrow.right") {
        self.model.convertFormula(pos)
      }
    }
    Divider()
    RowCommands(model: self.model, rows: area.rows)
    Divider()
    ColumnCommands(model: self.model, columns: area.columns)
    Divider()
    Button("Define Table…", systemImage: "tablecells") {
      _ = self.model.target(self.pos)
      self.onDefineTable()
    }
    .disabled(area.rows.count < 2)
    if let table = self.model.table(at: self.pos ?? self.model.selection) {
      Button("Remove Table \(table)", systemImage: "tablecells.badge.ellipsis") {
        self.model.removeTable(named: table)
      }
    }
  }

  /// Adds the keyboard shortcut ⌘`key` to the toolbar menu.
  @ViewBuilder
  private func shortcut(_ button: Button<Label<Text, Image>>, _ key: KeyEquivalent) -> some View {
    if self.pos == nil {
      button.keyboardShortcut(key, modifiers: .command)
    } else {
      button
    }
  }
}

///
/// Inserting and deleting rows: the selected rows if they include `row`, otherwise `row`
///
struct RowCommands: View {
  let model: WorkbookModel
  let rows: ClosedRange<Int>

  init(model: WorkbookModel, rows: ClosedRange<Int>) {
    self.model = model
    self.rows = rows
  }

  init(model: WorkbookModel, row: Int) {
    let selected = model.selectedArea.rows
    self.init(model: model, rows: selected.contains(row) ? selected : row...row)
  }

  var body: some View {
    let n = self.rows.count
    let what = n == 1 ? "Row" : "\(n) Rows"
    Button("Insert \(what) Above", systemImage: "arrow.up.to.line.compact") {
      self.model.apply(.insertRows(at: self.rows.lowerBound, count: n))
    }
    Button("Insert \(what) Below", systemImage: "arrow.down.to.line.compact") {
      self.model.apply(.insertRows(at: self.rows.upperBound + 1, count: n))
    }
    Button("Delete \(what)", systemImage: "minus.square", role: .destructive) {
      self.model.apply(.deleteRows(at: self.rows.lowerBound, count: n))
    }
  }
}

///
/// Inserting and deleting columns: the selected columns if they include `column`, otherwise
/// `column`
///
struct ColumnCommands: View {
  let model: WorkbookModel
  let columns: ClosedRange<Int>

  init(model: WorkbookModel, columns: ClosedRange<Int>) {
    self.model = model
    self.columns = columns
  }

  init(model: WorkbookModel, column: Int) {
    let selected = model.selectedArea.columns
    self.init(model: model, columns: selected.contains(column) ? selected : column...column)
  }

  var body: some View {
    let n = self.columns.count
    let what = n == 1 ? "Column" : "\(n) Columns"
    Button("Insert \(what) Left", systemImage: "arrow.left.to.line.compact") {
      self.model.apply(.insertColumns(at: self.columns.lowerBound, count: n))
    }
    Button("Insert \(what) Right", systemImage: "arrow.right.to.line.compact") {
      self.model.apply(.insertColumns(at: self.columns.upperBound + 1, count: n))
    }
    Button("Delete \(what)", systemImage: "minus.square", role: .destructive) {
      self.model.apply(.deleteColumns(at: self.columns.lowerBound, count: n))
    }
  }
}
