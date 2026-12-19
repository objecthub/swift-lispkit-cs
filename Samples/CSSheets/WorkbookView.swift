//
//  WorkbookView.swift
//  CS Sheets
//
//  Created by Matthias Zenger on 19/12/2026.
//

import SwiftUI
import LispKit
import LispKitCS

///
/// A workbook: the formula bar, the grid of the current sheet, the sheet tabs with a
/// status line, and the script in an inspector.
///
struct WorkbookView: View {
  @Bindable var model: WorkbookModel
  @State private var formula: CodeEditorModel
  @State private var script: CodeEditorModel
  @State private var showScript: Bool
  @State private var saveError: String? = nil
  /// The input of the last commit, to keep its error until the input is edited
  @State private var committed: String? = nil
  /// The input last shown in the formula bar, to tell whether it was edited
  @State private var shownInput = ""
  /// Is the name of a new table being entered?
  @State private var definingTable = false
  @State private var tableName = ""

  init(model: WorkbookModel) {
    self.model = model
    self._formula = State(initialValue: CodeEditorModel(kind: .cellInput, cs: model.cs,
                                                        env: model.env))
    self._script = State(initialValue: CodeEditorModel(kind: .program, cs: model.cs,
                                                       env: model.env))
    #if os(macOS)
    self._showScript = State(initialValue: true)
    #else
    self._showScript = State(initialValue: false)
    #endif
  }

  var body: some View {
    VStack(spacing: 0) {
      self.formulaBar
        .zIndex(1)  // The completions of the formula bar extend over the grid
      Divider()
      GridView(model: self.model,
               references: self.formula.isFocused ? self.formula.references : [],
               onEdit: { self.formula.focus() },
               onDefineTable: { self.defineTable() })
      Divider()
      self.footer
    }
    .inspector(isPresented: self.$showScript) {
      ScriptPanel(model: self.model, editor: self.script)
        .inspectorColumnWidth(min: 320, ideal: 460, max: 900)
    }
    .toolbar {
      ToolbarItemGroup(placement: .primaryAction) {
        Menu("Cells", systemImage: "tablecells") {
          CellCommands(model: self.model, onDefineTable: { self.defineTable() })
        }
        Button("Run Script", systemImage: "play.fill") {
          self.runScript()
        }
        .keyboardShortcut("r", modifiers: .command)
        if self.model.canSave {
          Button("Save", systemImage: "square.and.arrow.down") {
            self.save()
          }
          .keyboardShortcut("s", modifiers: .command)
        }
        Button("Script", systemImage: "curlybraces") {
          self.showScript.toggle()
        }
        .keyboardShortcut("e", modifiers: [.command, .option])
      }
    }
    .alert("Cannot save the workbook", isPresented: .constant(self.saveError != nil)) {
      Button("OK") { self.saveError = nil }
    } message: {
      Text(self.saveError ?? "")
    }
    .alert("Cannot change the cells", isPresented: .constant(self.model.actionError != nil)) {
      Button("OK") { self.model.actionError = nil }
    } message: {
      Text(self.model.actionError ?? "")
    }
    .alert("Define Table", isPresented: self.$definingTable) {
      TextField("Name", text: self.$tableName)
      Button("Cancel", role: .cancel) {}
      Button("Define") {
        self.model.defineTable(named: self.tableName)
      }
    } message: {
      Text("The selected cells \(self.model.selectedArea.description) become a table. Its first row holds the column names.")
    }
    .onAppear {
      self.showInput()
      self.script.setText(self.model.script)
    }
    .onChange(of: self.model.selection) {
      self.model.inputError = nil
      self.showInput()
    }
    .onChange(of: self.model.sheetIndex) {
      self.showInput()
    }
    .onChange(of: self.model.version) {
      // Cells may have changed, e.g. by pasting or deleting rows; an edited input stays
      if self.formula.text == self.shownInput {
        self.showInput()
      }
    }
    .onChange(of: self.formula.text) {
      if self.model.inputError != nil && self.formula.text != self.committed {
        self.model.inputError = nil
      }
    }
    .onChange(of: self.script.text) {
      self.model.script = self.script.text
    }
  }

  // MARK: - Formula bar

  private var formulaBar: some View {
    VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 8) {
        Text(WorkbookModel.name(self.model.selection))
          .font(.system(.callout, design: .monospaced).bold())
          .frame(minWidth: 44)
          .padding(.vertical, 4)
          .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
        CodeEditor(model: self.formula,
                   onCommit: { self.commit(moveDown: true) },
                   onCancel: { self.cancel() })
          .frame(height: 30)
          .padding(.horizontal, 4)
          .background(.background, in: RoundedRectangle(cornerRadius: 4))
          .overlay(RoundedRectangle(cornerRadius: 4)
                     .stroke(self.formula.isFocused ? Color.accentColor : Color.gray.opacity(0.4)))
        Button("Cancel", systemImage: "xmark") {
          self.cancel()
        }
        .labelStyle(.iconOnly)
        .disabled(self.formula.text == self.model.input(self.model.selection))
        Button("Enter", systemImage: "checkmark") {
          self.commit(moveDown: false)
        }
        .labelStyle(.iconOnly)
      }
      if let message = self.model.inputError ?? self.formula.diagnostics.first?.message {
        Text(message)
          .font(.caption)
          .foregroundStyle(self.model.inputError != nil || self.formula.diagnostics.first?.isError == true
                             ? Color.red : Color.orange)
          .lineLimit(2)
      }
    }
    .padding(8)
  }

  private func commit(moveDown: Bool) {
    self.committed = self.formula.text
    if self.model.commit(self.formula.text) {
      if moveDown {
        self.model.moveSelection(columns: 0, rows: 1)
      } else {
        self.showInput()
      }
    }
  }

  private func cancel() {
    self.model.inputError = nil
    self.showInput()
  }

  // MARK: - Footer

  private var footer: some View {
    HStack(spacing: 12) {
      Picker("Sheet", selection: self.$model.sheetIndex) {
        ForEach(Array(self.model.sheetNames.enumerated()), id: \.offset) { (i, name) in
          Text(name).tag(i)
        }
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .fixedSize()
      Text(self.status)
        .font(.caption)
        .foregroundStyle(self.model.result(self.model.selection).error != nil ? .red : .secondary)
        .lineLimit(2)
        .truncationMode(.tail)
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 6)
  }

  /// The status of the selected cell: its error, or the dependencies of its formula, and
  /// the table it belongs to
  private var status: String {
    let pos = self.model.selection
    let area = self.model.selectedArea
    let name = area.columns.count > 1 || area.rows.count > 1 ? area.description
                                                              : WorkbookModel.name(pos)
    let table = self.model.table(at: pos).map { " (table \($0))" } ?? ""
    let result = self.model.result(pos)
    if let error = result.error {
      return "\(name)\(table): \(error.message)"
    }
    if self.model.isFormula(pos) {
      let dependencies = self.model.dependencies(pos)
      return dependencies.isEmpty ? "\(name)\(table): formula"
                                  : "\(name)\(table) depends on \(dependencies)"
    }
    return name + table
  }

  // MARK: - Actions

  private func runScript() {
    self.model.script = self.script.text
    self.model.runScript()
    self.showInput()
  }

  /// Shows the input of the selected cell in the formula bar.
  private func showInput() {
    self.shownInput = self.model.input(self.model.selection)
    self.formula.setText(self.shownInput)
  }

  private func defineTable() {
    self.tableName = ""
    self.definingTable = true
  }

  private func save() {
    do {
      try self.model.save()
    } catch {
      self.saveError = error.localizedDescription
    }
  }
}

///
/// The script of a workbook with its outline, errors and the console.
///
struct ScriptPanel: View {
  let model: WorkbookModel
  let editor: CodeEditorModel

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Text("Script").font(.headline)
        Spacer()
        Menu("Definitions", systemImage: "list.bullet") {
          ForEach(Array(self.editor.definitions.enumerated()), id: \.offset) { (_, binding) in
            Button(binding.signature ?? binding.name) {
              self.editor.reveal(binding.range)
            }
          }
        }
        .disabled(self.editor.definitions.isEmpty)
        .fixedSize()
        Button("Go to Definition", systemImage: "arrow.turn.down.right") {
          if let range = self.editor.definition {
            self.editor.reveal(range)
          }
        }
        .keyboardShortcut("j", modifiers: [.command, .control])
        .labelStyle(.iconOnly)
        Button("Format Script", systemImage: "text.alignleft") {
          if let text = self.model.format(script: self.editor.text), text != self.editor.text {
            self.editor.replaceText(text)
          }
        }
        .keyboardShortcut("f", modifiers: [.shift, .option])
        .labelStyle(.iconOnly)
      }
      #if os(macOS)
      .padding(8)
      #else
      .padding(16)  // Clears the rounded corners of the sheet
      #endif
      Divider()
      CodeEditor(model: self.editor)
        .padding(4)
        .background(CodeStyle.background)
        .zIndex(1)  // The completions extend below the editor
      if !self.editor.diagnostics.isEmpty {
        Divider()
        ScrollView {
          VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(self.editor.diagnostics.prefix(20).enumerated()), id: \.offset) { (_, d) in
              Button {
                self.editor.reveal(d.range)
              } label: {
                Label("\(self.editor.location(d)): \(d.message)",
                      systemImage: d.isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                  .foregroundStyle(d.isError ? .red : .orange)
                  .font(.caption)
                  .lineLimit(2)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
              .buttonStyle(.plain)
            }
          }
          .padding(8)
        }
        .frame(maxHeight: 90)
      }
      Divider()
      HStack {
        Text("Console").font(.headline)
        Spacer()
        Button("Clear", systemImage: "trash") {
          self.model.clearConsole()
        }
        .labelStyle(.iconOnly)
      }
      .padding(8)
      ScrollView {
        Text(self.model.console)
          .font(.system(.caption, design: .monospaced))
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(8)
      }
      .defaultScrollAnchor(.bottom)
      .frame(minHeight: 120, maxHeight: 220)
    }
  }
}
