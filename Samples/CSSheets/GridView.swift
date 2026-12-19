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
/// lazily; the cells referred to by the formula being edited are outlined.
///
struct GridView: View {
  let model: WorkbookModel

  /// The references of the formula being edited
  let references: [(sheet: String?, reference: CSReference)]

  /// Called when the selected cell is clicked or tapped again
  var onEdit: () -> Void = {}

  static let cellWidth: CGFloat = 104
  static let cellHeight: CGFloat = 26
  static let headerWidth: CGFloat = 44

  /// The colors of the outlines of references
  static let referenceColors: [Color] = [.blue, .red, .purple, .green, .orange, .pink, .teal]

  var body: some View {
    let size = self.model.gridSize
    let outlines = self.outlines(size)
    ScrollView([.horizontal, .vertical]) {
      LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
        Section {
          ForEach(0..<size.rows, id: \.self) { row in
            HStack(spacing: 0) {
              Text(CSReferenceName.row(row))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: GridView.headerWidth, height: GridView.cellHeight)
                .background(.bar)
              ForEach(0..<size.columns, id: \.self) { column in
                let pos = WorkbookModel.Position(column: column, row: row)
                CellView(model: self.model, pos: pos, outline: outlines[pos])
                  .onTapGesture {
                    // A double-tap gesture would delay every single tap: tapping the
                    // selected cell edits it instead
                    if self.model.selection == pos {
                      self.onEdit()
                    } else {
                      self.model.selection = pos
                    }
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
                .foregroundStyle(column == self.model.selection.column ? .primary : .secondary)
                .frame(width: GridView.cellWidth, height: GridView.cellHeight)
            }
          }
          .background(.bar)
        }
      }
    }
  }

  /// The outline colors of the cells referred to by the formula being edited
  private func outlines(_ size: (columns: Int, rows: Int)) -> [WorkbookModel.Position: Color] {
    var result: [WorkbookModel.Position: Color] = [:]
    for (i, (sheet, ref)) in self.references.enumerated()
        where sheet == nil || sheet == self.model.sheet.name {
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
}

///
/// A cell of the grid
///
struct CellView: View {
  let model: WorkbookModel
  let pos: WorkbookModel.Position
  let outline: Color?

  var body: some View {
    let result = self.model.result(self.pos)
    let selected = self.model.selection == self.pos
    Group {
      if let error = result.error {
        Text("#ERROR")
          .foregroundStyle(.red)
          .help(error.message)
          .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        Text(self.model.text(self.pos))
          .foregroundStyle(self.model.isFormula(self.pos) ? Color.primary : Color.primary.opacity(0.85))
          .frame(maxWidth: .infinity, alignment: CellView.alignment(result.value))
      }
    }
    .font(.system(.callout))
    .lineLimit(1)
    .padding(.horizontal, 4)
    .frame(width: GridView.cellWidth, height: GridView.cellHeight)
    .background(selected ? Color.accentColor.opacity(0.15) : Color.clear)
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
