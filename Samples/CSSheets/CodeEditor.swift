//
//  CodeEditor.swift
//  CS Sheets
//
//  Created by Matthias Zenger on 19/12/2026.
//

import SwiftUI
import Observation
import LispKit
import LispKitCS

///
/// The state of a code editor: its text, the analysis of the text, and the completions at
/// the cursor. The editor itself is a native text view (`CodeTextView`); the model applies
/// the highlights, error underlines and the matching bracket to its text storage. The text
/// is analyzed again after a short pause in typing.
///
@Observable
final class CodeEditorModel {

  /// What the editor edits
  enum Kind {
    /// A CS program with spreadsheet references, e.g. the script of a workbook
    case program
    /// The input of a cell: a formula in CS syntax after `=`, a formula in LispKit syntax
    /// after `#=`, or a value, which is not analyzed
    case cellInput
  }

  let kind: Kind

  /// The text
  private(set) var text: String = ""

  /// True while the text view has the keyboard focus
  fileprivate(set) var isFocused = false

  /// The rectangle of the cursor in the coordinates of the text view, for placing the
  /// list of completions
  fileprivate(set) var caretRect: CGRect? = nil

  /// The errors and warnings of the analysis
  private(set) var diagnostics: [CSSourceAnalysis.Diagnostic] = []

  /// The completions at the cursor, if they are shown
  private(set) var completions: CSSourceAnalysis.Completions? = nil {
    didSet {
      if (oldValue == nil) != (self.completions == nil) {
        self.view?.completionsDidChange()
      }
    }
  }

  /// The index of the selected completion
  var selectedCompletion = 0

  /// The references of a formula, for outlining the cells they refer to
  private(set) var references: [(sheet: String?, reference: CSReference)] = []

  /// The top-level definitions of a program, for an outline
  private(set) var definitions: [CSSourceAnalysis.Binding] = []

  /// The text view showing the text
  @ObservationIgnored fileprivate(set) weak var view: PlatformCodeTextView? = nil

  /// The analysis of the text, if it is code
  @ObservationIgnored private(set) var analysis: CSSourceAnalysis? = nil

  /// The UTF-16 offset of the analyzed code in the text, e.g. 1 after `=`
  @ObservationIgnored private(set) var codeOffset = 0

  /// The CS context and the environment for completion
  @ObservationIgnored private let cs: CSContext
  @ObservationIgnored private let env: Env

  /// The text of the last analysis
  @ObservationIgnored private var analyzedText: String? = nil

  /// The pending analysis
  @ObservationIgnored private var pending: Task<Void, Never>? = nil

  /// The ranges of the brackets marked as matching
  @ObservationIgnored private var markedBrackets: [NSRange] = []

  init(kind: Kind, cs: CSContext, env: Env) {
    self.kind = kind
    self.cs = cs
    self.env = env
  }

  // MARK: - Text view

  /// Connects the model with the text view that shows its text.
  func attach(_ view: PlatformCodeTextView) {
    self.view = view
    view.setCodeText(self.text, attributes: CodeStyle.attributes(for: self.kind))
    view.selectedUTF16Range = NSRange(location: (self.text as NSString).length, length: 0)
    self.markedBrackets = []
    self.applyAttributes()
  }

  /// Replaces the text, e.g. when another cell is selected, and analyzes it right away.
  func setText(_ string: String) {
    self.pending?.cancel()
    self.text = string
    self.completions = nil
    if let view = self.view {
      view.setCodeText(string, attributes: CodeStyle.attributes(for: self.kind))
      view.selectedUTF16Range = NSRange(location: (string as NSString).length, length: 0)
    }
    self.markedBrackets = []
    self.analyze(showCompletions: false)
  }

  /// Replaces the whole text as an edit that can be undone, e.g. by the formatted text,
  /// and keeps the cursor on its line.
  func replaceText(_ string: String) {
    guard let view = self.view else {
      self.setText(string)
      return
    }
    let old = self.text as NSString
    let line = old.substring(to: min(view.selectedUTF16Range.location, old.length))
                  .components(separatedBy: "\n").count - 1
    view.replace(NSRange(location: 0, length: old.length), with: string)
    // The start of the same line in the new text
    var offset = 0
    let new = string as NSString
    for _ in 0..<line {
      let next = new.range(of: "\n", range: NSRange(location: offset, length: new.length - offset))
      guard next.location != NSNotFound else {
        break
      }
      offset = next.location + 1
    }
    view.selectedUTF16Range = NSRange(location: offset, length: 0)
    view.scrollToVisible(view.selectedUTF16Range)
  }

  /// Called by the text view when the user changed the text: schedules an analysis.
  fileprivate func textDidChange() {
    guard let view = self.view else {
      return
    }
    let text = view.codeText
    if self.kind == .cellInput && text.contains("\n") {
      // A cell input has no line breaks, e.g. after pasting several lines
      self.setText(text.replacingOccurrences(of: "\n", with: " "))
      return
    }
    self.text = text
    self.markedBrackets = []
    self.pending?.cancel()
    self.pending = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(150))
      if !Task.isCancelled {
        self?.analyze(showCompletions: true)
      }
    }
  }

  /// Called by the text view when the selection changed: marks the matching bracket and
  /// hides completions that no longer apply.
  fileprivate func selectionDidChange() {
    self.markMatchingBracket()
    if let completions = self.completions {
      if let cursor = self.cursor, cursor == completions.range.utf16.upperBound + self.codeOffset {
        self.caretRect = self.view?.caretRect(atUTF16Offset: cursor)
      } else {
        self.completions = nil
      }
    }
  }

  /// Called by the text view when it gains or loses the focus.
  fileprivate func focusDidChange(_ focused: Bool) {
    self.isFocused = focused
    if !focused {
      self.completions = nil
    }
  }

  /// The UTF-16 offset of the cursor, if the selection is empty
  var cursor: Int? {
    guard let range = self.view?.selectedUTF16Range, range.length == 0 else {
      return nil
    }
    return range.location
  }

  /// Gives the text view the keyboard focus.
  func focus() {
    self.view?.focus()
  }

  // MARK: - Analysis

  /// Analyzes the text, applies the highlights and diagnostics, and computes the
  /// completions if `showCompletions` is true and a name is being typed.
  func analyze(showCompletions: Bool) {
    let text = self.text
    self.analyzedText = text
    self.analysis = nil
    self.codeOffset = 0
    switch self.kind {
      case .program:
        self.analysis = CSSourceAnalysis(program: text, options: WorkbookModel.scriptOptions,
                                         in: self.cs)
      case .cellInput:
        if text.hasPrefix("#=") {
          self.codeOffset = 2
          self.analysis = CSSourceAnalysis(formula: String(text.dropFirst(2)),
                                           options: .lispkitFormula, in: self.cs)
        } else if text.hasPrefix("=") {
          self.codeOffset = 1
          self.analysis = CSSourceAnalysis(formula: String(text.dropFirst()),
                                           options: .formula, in: self.cs)
        }
    }
    self.diagnostics = self.analysis?.diagnostics ?? []
    self.definitions = self.analysis?.topLevelBindings ?? []
    self.references = self.referencesOfAnalysis()
    self.applyAttributes()
    if showCompletions {
      self.updateCompletions(explicitly: false)
    }
  }

  /// Shifts `range` of the analyzed code to a range of the text.
  private func textRange(_ range: CSRange) -> NSRange {
    return NSRange(location: range.utf16.lowerBound + self.codeOffset,
                   length: range.utf16.count)
  }

  /// Applies the highlights, the diagnostics and the matching bracket to the text view.
  private func applyAttributes() {
    guard let view = self.view, let storage = view.codeStorage,
          storage.length == (self.text as NSString).length else {
      return
    }
    let base = CodeStyle.attributes(for: self.kind)
    storage.beginEditing()
    storage.setAttributes(base, range: NSRange(location: 0, length: storage.length))
    if self.codeOffset > 0 {
      storage.addAttribute(.foregroundColor, value: CodeStyle.prefixColor,
                           range: NSRange(location: 0, length: min(self.codeOffset, storage.length)))
    }
    for highlight in self.analysis?.highlights ?? [] {
      let range = self.textRange(highlight.range)
      if NSMaxRange(range) <= storage.length {
        storage.addAttribute(.foregroundColor, value: CodeStyle.color(highlight.syntaxClass),
                             range: range)
      }
    }
    for diagnostic in self.diagnostics {
      var range = self.textRange(diagnostic.range)
      if range.length == 0 && range.location > 0 {
        // At the end of the text: mark the last character
        range = NSRange(location: range.location - 1, length: 1)
      }
      if NSMaxRange(range) <= storage.length {
        storage.addAttributes([
          .underlineStyle: NSUnderlineStyle([.single, .patternDot]).rawValue,
          .underlineColor: diagnostic.isError ? CodeStyle.errorColor : CodeStyle.warningColor
        ], range: range)
      }
    }
    storage.endEditing()
    view.resetTypingAttributes(base)
    self.markedBrackets = []
    self.markMatchingBracket()
  }

  /// The references of the analysis: the highlights of class `reference`
  private func referencesOfAnalysis() -> [(sheet: String?, reference: CSReference)] {
    guard let analysis = self.analysis else {
      return []
    }
    let source = analysis.source.text
    return analysis.highlights.compactMap { highlight in
      guard highlight.syntaxClass == .reference else {
        return nil
      }
      var name = String(source[highlight.range.range(in: source)])
      var sheet: String? = nil
      if let dot = name.lastIndex(of: "."), dot != name.startIndex {
        sheet = String(name[..<dot])
        name = String(name[name.index(after: dot)...])
      }
      guard let ref = CSReferenceName.parse(name) else {
        return nil
      }
      return (sheet == "self" ? nil : sheet, ref)
    }
  }

  /// Marks the bracket matching the bracket at the cursor.
  private func markMatchingBracket() {
    guard let analysis = self.analysis, self.analyzedText == self.text,
          let storage = self.view?.codeStorage else {
      return
    }
    var marks: [NSRange] = []
    if let cursor = self.cursor, cursor >= self.codeOffset,
       let partner = analysis.matchingBracket(atUTF16Offset: cursor - self.codeOffset),
       let own = analysis.matchingBracket(atUTF16Offset: partner.utf16.lowerBound) {
      marks = [self.textRange(partner), self.textRange(own)]
    }
    guard marks != self.markedBrackets else {
      return
    }
    storage.beginEditing()
    for range in self.markedBrackets where NSMaxRange(range) <= storage.length {
      storage.removeAttribute(.backgroundColor, range: range)
    }
    for range in marks where NSMaxRange(range) <= storage.length {
      storage.addAttribute(.backgroundColor, value: CodeStyle.bracketColor, range: range)
    }
    storage.endEditing()
    self.markedBrackets = marks
  }

  // MARK: - Completion

  /// Computes the completions at the cursor; unless `explicitly` is true, only while a
  /// name is being typed.
  func updateCompletions(explicitly: Bool) {
    if self.analyzedText != self.text {
      self.analyze(showCompletions: false)
    }
    guard let analysis = self.analysis,
          let cursor = self.cursor, cursor >= self.codeOffset else {
      self.completions = nil
      return
    }
    let completions = analysis.completions(atUTF16Offset: cursor - self.codeOffset,
                                           in: self.env)
    if completions.items.isEmpty ||
       (!explicitly && (completions.prefix.isEmpty ||
                        (completions.items.count == 1 &&
                         completions.items[0].insertText == completions.prefix))) {
      self.completions = nil
    } else {
      self.caretRect = self.view?.caretRect(atUTF16Offset: cursor)
      self.selectedCompletion = 0
      self.completions = completions
    }
  }

  /// Hides the completions.
  func dismissCompletions() {
    self.completions = nil
  }

  /// Moves the selected completion by `delta`.
  func moveCompletion(_ delta: Int) {
    guard let count = self.completions?.items.count, count > 0 else {
      return
    }
    self.selectedCompletion = (self.selectedCompletion + delta + count) % count
  }

  /// Replaces the prefix before the cursor with `completion`, or with the selected
  /// completion.
  func accept(_ completion: CSSourceAnalysis.Completion? = nil) {
    guard let completions = self.completions, let view = self.view,
          !completions.items.isEmpty else {
      return
    }
    let item = completion ?? completions.items[min(self.selectedCompletion,
                                                   completions.items.count - 1)]
    self.completions = nil
    view.replace(self.textRange(completions.range), with: item.insertText)
    self.pending?.cancel()
    self.text = view.codeText
    self.analyze(showCompletions: false)
    view.focus()
  }

  /// Handles Escape: hides the completions; otherwise cancels the input of a cell, or
  /// shows the completions at the cursor.
  fileprivate func escape(onCancel: (() -> Void)?) {
    if self.completions != nil {
      self.completions = nil
    } else if self.kind == .cellInput, let onCancel {
      onCancel()
    } else {
      self.updateCompletions(explicitly: true)
    }
  }

  /// The text inserted for a line break: a line break and the indentation of the current
  /// line, one more level after an opening bracket
  fileprivate func lineBreak(at offset: Int) -> String {
    let text = self.text as NSString
    let lineStart = text.lineRange(for: NSRange(location: min(offset, text.length),
                                                length: 0)).location
    let line = text.substring(with: NSRange(location: lineStart, length: offset - lineStart))
    var indentation = String(line.prefix { $0 == " " || $0 == "\t" })
    if let last = line.trimmingCharacters(in: .whitespaces).last, "{([".contains(last) {
      indentation += "  "
    }
    return "\n" + indentation
  }

  // MARK: - Navigation

  /// Selects `range` of the analyzed code, scrolls it into view and focuses the editor.
  func reveal(_ range: CSRange) {
    guard let view = self.view else {
      return
    }
    let range = self.textRange(range)
    view.focus()
    view.selectedUTF16Range = range
    view.scrollToVisible(range)
  }

  /// The range of the definition of the name at the cursor, if there is one
  var definition: CSRange? {
    if self.analyzedText != self.text {
      self.analyze(showCompletions: false)
    }
    guard let analysis = self.analysis, let cursor = self.cursor,
          cursor >= self.codeOffset else {
      return nil
    }
    return analysis.definition(atUTF16Offset: cursor - self.codeOffset)
  }

  /// The line and column of a diagnostic, for messages
  func location(_ diagnostic: CSSourceAnalysis.Diagnostic) -> String {
    return "\(diagnostic.range.start.line):\(diagnostic.range.start.column)"
  }
}

///
/// A code editor: the native text view and, on macOS, the list of completions at the
/// cursor. For cell inputs, Return calls `onCommit` and Escape `onCancel`.
///
struct CodeEditor: View {
  let model: CodeEditorModel
  var onCommit: (() -> Void)? = nil
  var onCancel: (() -> Void)? = nil

  var body: some View {
    CodeTextView(model: self.model, onCommit: self.onCommit, onCancel: self.onCancel)
      #if os(macOS)
      .overlay(alignment: .topLeading) {
        if self.model.completions != nil, let caret = self.model.caretRect {
          CompletionList(model: self.model)
            .frame(width: 380, alignment: .topLeading)
            .offset(x: max(0, caret.minX - 30), y: caret.maxY + 2)
        }
      }
      #endif
  }
}

// MARK: - Platform text views

#if os(macOS)
import AppKit

typealias PlatformColor = NSColor
typealias PlatformFont = NSFont

///
/// The text view of a code editor on macOS
///
final class PlatformCodeTextView: NSTextView {
  weak var model: CodeEditorModel?
  var onCommit: (() -> Void)? = nil
  var onCancel: (() -> Void)? = nil

  var codeText: String {
    return self.string
  }

  /// Replaces the text; `attributes` are the attributes of the text and of typed text.
  func setCodeText(_ text: String, attributes: [NSAttributedString.Key: Any]) {
    self.textStorage?.setAttributedString(NSAttributedString(string: text,
                                                             attributes: attributes))
    self.typingAttributes = attributes
  }

  var codeStorage: NSTextStorage? {
    return self.textStorage
  }

  var selectedUTF16Range: NSRange {
    get { self.selectedRange() }
    set { self.setSelectedRange(newValue) }
  }

  func focus() {
    self.window?.makeFirstResponder(self)
  }

  func scrollToVisible(_ range: NSRange) {
    self.scrollRangeToVisible(range)
  }

  func replace(_ range: NSRange, with text: String) {
    self.insertText(text, replacementRange: range)
  }

  func resetTypingAttributes(_ attributes: [NSAttributedString.Key: Any]) {
    self.typingAttributes = attributes
  }

  func completionsDidChange() {}

  /// The rectangle of the cursor at `offset` in the coordinates of the scroll view, with
  /// the origin at the top left
  func caretRect(atUTF16Offset offset: Int) -> CGRect? {
    guard let window = self.window, let scrollView = self.enclosingScrollView else {
      return nil
    }
    let screen = self.firstRect(forCharacterRange: NSRange(location: offset, length: 0),
                                actualRange: nil)
    guard screen != .zero else {
      return nil
    }
    let rect = scrollView.convert(window.convertFromScreen(screen), from: nil)
    let y = scrollView.isFlipped ? rect.minY : scrollView.bounds.height - rect.maxY
    return CGRect(x: rect.minX, y: y, width: rect.width, height: rect.height)
  }

  override func becomeFirstResponder() -> Bool {
    let result = super.becomeFirstResponder()
    if result {
      self.model?.focusDidChange(true)
    }
    return result
  }

  override func resignFirstResponder() -> Bool {
    let result = super.resignFirstResponder()
    if result {
      self.model?.focusDidChange(false)
    }
    return result
  }
}

struct CodeTextView: NSViewRepresentable {
  let model: CodeEditorModel
  let onCommit: (() -> Void)?
  let onCancel: (() -> Void)?

  func makeNSView(context: NSViewRepresentableContext<CodeTextView>) -> NSScrollView {
    let scrollView = NSScrollView()
    scrollView.drawsBackground = false
    scrollView.borderType = .noBorder
    scrollView.hasVerticalScroller = self.model.kind == .program
    scrollView.hasHorizontalScroller = false
    scrollView.autohidesScrollers = true
    let view = PlatformCodeTextView(usingTextLayoutManager: true)
    view.model = self.model
    view.delegate = context.coordinator
    view.drawsBackground = false
    view.isRichText = false
    view.allowsUndo = true
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    view.isAutomaticSpellingCorrectionEnabled = false
    view.isContinuousSpellCheckingEnabled = false
    view.isGrammarCheckingEnabled = false
    view.smartInsertDeleteEnabled = false
    view.font = CodeStyle.font(for: self.model.kind)
    view.minSize = .zero
    view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                          height: CGFloat.greatestFiniteMagnitude)
    view.isVerticallyResizable = true
    view.autoresizingMask = [.width]
    switch self.model.kind {
      case .program:
        view.textContainerInset = NSSize(width: 4, height: 6)
        view.isHorizontallyResizable = false
        view.textContainer?.widthTracksTextView = true
      case .cellInput:
        // One line that scrolls horizontally
        view.textContainerInset = NSSize(width: 2, height: 6)
        view.isHorizontallyResizable = true
        view.textContainer?.widthTracksTextView = false
        view.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude,
                                                   height: CGFloat.greatestFiniteMagnitude)
    }
    scrollView.documentView = view
    self.model.attach(view)
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView,
                    context: NSViewRepresentableContext<CodeTextView>) {
    guard let view = scrollView.documentView as? PlatformCodeTextView else {
      return
    }
    view.onCommit = self.onCommit
    view.onCancel = self.onCancel
    if view.model !== self.model {
      view.model = self.model
      self.model.attach(view)
    }
  }

  func makeCoordinator() -> Coordinator {
    return Coordinator()
  }

  final class Coordinator: NSObject, NSTextViewDelegate {

    func textDidChange(_ notification: Notification) {
      (notification.object as? PlatformCodeTextView)?.model?.textDidChange()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
      (notification.object as? PlatformCodeTextView)?.model?.selectionDidChange()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
      guard let view = textView as? PlatformCodeTextView, let model = view.model else {
        return false
      }
      let completing = model.completions != nil
      switch selector {
        case #selector(NSResponder.insertNewline(_:)):
          if completing {
            model.accept()
          } else if model.kind == .cellInput {
            view.onCommit?()
          } else {
            view.insertText(model.lineBreak(at: view.selectedRange().location),
                            replacementRange: view.selectedRange())
          }
          return true
        case #selector(NSResponder.insertTab(_:)):
          if completing {
            model.accept()
            return true
          }
          return model.kind == .cellInput
        case #selector(NSResponder.moveUp(_:)):
          if completing {
            model.moveCompletion(-1)
          }
          return completing
        case #selector(NSResponder.moveDown(_:)):
          if completing {
            model.moveCompletion(1)
          }
          return completing
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)):
          model.escape(onCancel: view.onCancel)
          return true
        default:
          return false
      }
    }
  }
}

#else
import UIKit

typealias PlatformColor = UIColor
typealias PlatformFont = UIFont

///
/// The text view of a code editor on iOS. Completions are shown in a bar above the
/// keyboard; with a hardware keyboard, Tab accepts one, the arrow keys select one and
/// Escape shows or hides them.
///
final class PlatformCodeTextView: UITextView {
  weak var model: CodeEditorModel?
  var onCommit: (() -> Void)? = nil
  var onCancel: (() -> Void)? = nil
  private var completionBar: UIView? = nil

  var codeText: String {
    return self.text
  }

  /// Replaces the text; `attributes` are the attributes of the text and of typed text.
  func setCodeText(_ text: String, attributes: [NSAttributedString.Key: Any]) {
    self.attributedText = NSAttributedString(string: text, attributes: attributes)
    self.typingAttributes = attributes
  }

  var codeStorage: NSTextStorage? {
    return self.textStorage
  }

  var selectedUTF16Range: NSRange {
    get { self.selectedRange }
    set { self.selectedRange = newValue }
  }

  func focus() {
    _ = self.becomeFirstResponder()
  }

  func scrollToVisible(_ range: NSRange) {
    self.layoutIfNeeded()
    self.scrollRangeToVisible(range)
  }

  func replace(_ range: NSRange, with text: String) {
    guard let start = self.position(from: self.beginningOfDocument, offset: range.location),
          let end = self.position(from: start, offset: range.length),
          let textRange = self.textRange(from: start, to: end) else {
      return
    }
    self.replace(textRange, withText: text)
  }

  func resetTypingAttributes(_ attributes: [NSAttributedString.Key: Any]) {
    self.typingAttributes = attributes
  }

  /// Shows the bar of completions above the keyboard while there are completions.
  func completionsDidChange() {
    guard let model = self.model else {
      return
    }
    if model.completions != nil {
      if self.completionBar == nil {
        let host = UIHostingController(rootView: KeyboardCompletions(editor: model))
        host.view.frame = CGRect(x: 0, y: 0, width: self.bounds.width, height: 48)
        host.view.autoresizingMask = [.flexibleWidth]
        host.view.backgroundColor = .clear
        self.completionBar = host.view
      }
      self.inputAccessoryView = self.completionBar
    } else {
      self.inputAccessoryView = nil
    }
    self.reloadInputViews()
  }

  func caretRect(atUTF16Offset offset: Int) -> CGRect? {
    guard let position = self.position(from: self.beginningOfDocument, offset: offset) else {
      return nil
    }
    let rect = self.caretRect(for: position)
    return rect.offsetBy(dx: -self.contentOffset.x, dy: -self.contentOffset.y)
  }

  override var keyCommands: [UIKeyCommand]? {
    var commands = [UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [],
                                 action: #selector(self.escapeKey))]
    if self.model?.completions != nil {
      commands.append(UIKeyCommand(input: "\t", modifierFlags: [],
                                   action: #selector(self.acceptCompletion)))
      commands.append(UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [],
                                   action: #selector(self.previousCompletion)))
      commands.append(UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [],
                                   action: #selector(self.nextCompletion)))
    }
    for command in commands {
      command.wantsPriorityOverSystemBehavior = true
    }
    return commands + (super.keyCommands ?? [])
  }

  @objc private func escapeKey() {
    self.model?.escape(onCancel: self.onCancel)
  }

  @objc private func acceptCompletion() {
    self.model?.accept()
  }

  @objc private func previousCompletion() {
    self.model?.moveCompletion(-1)
  }

  @objc private func nextCompletion() {
    self.model?.moveCompletion(1)
  }
}

struct CodeTextView: UIViewRepresentable {
  let model: CodeEditorModel
  let onCommit: (() -> Void)?
  let onCancel: (() -> Void)?

  func makeUIView(context: UIViewRepresentableContext<CodeTextView>) -> PlatformCodeTextView {
    let view = PlatformCodeTextView(usingTextLayoutManager: true)
    view.model = self.model
    view.delegate = context.coordinator
    view.backgroundColor = .clear
    view.autocorrectionType = .no
    view.autocapitalizationType = .none
    view.spellCheckingType = .no
    view.smartQuotesType = .no
    view.smartDashesType = .no
    view.smartInsertDeleteType = .no
    view.inlinePredictionType = .no
    view.font = CodeStyle.font(for: self.model.kind)
    switch self.model.kind {
      case .program:
        view.textContainerInset = UIEdgeInsets(top: 6, left: 2, bottom: 6, right: 2)
      case .cellInput:
        view.textContainerInset = UIEdgeInsets(top: 5, left: 0, bottom: 5, right: 0)
        view.textContainer.lineFragmentPadding = 2
    }
    self.model.attach(view)
    return view
  }

  func updateUIView(_ view: PlatformCodeTextView,
                    context: UIViewRepresentableContext<CodeTextView>) {
    view.onCommit = self.onCommit
    view.onCancel = self.onCancel
    if view.model !== self.model {
      view.model = self.model
      self.model.attach(view)
    }
  }

  func makeCoordinator() -> Coordinator {
    return Coordinator()
  }

  final class Coordinator: NSObject, UITextViewDelegate {

    func textViewDidChange(_ textView: UITextView) {
      (textView as? PlatformCodeTextView)?.model?.textDidChange()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
      (textView as? PlatformCodeTextView)?.model?.selectionDidChange()
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
      (textView as? PlatformCodeTextView)?.model?.focusDidChange(true)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
      (textView as? PlatformCodeTextView)?.model?.focusDidChange(false)
    }

    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange,
                  replacementText text: String) -> Bool {
      guard text == "\n", let view = textView as? PlatformCodeTextView,
            let model = view.model else {
        return true
      }
      // Return is part of the text input, so it arrives after the text typed before it
      if model.kind == .cellInput {
        view.onCommit?()
      } else {
        view.replace(range, with: model.lineBreak(at: range.location))
      }
      return false
    }
  }
}

///
/// The completions of an editor in a bar above the keyboard
///
struct KeyboardCompletions: View {
  let editor: CodeEditorModel

  var body: some View {
    ScrollView(.horizontal) {
      HStack {
        ForEach(Array((self.editor.completions?.items ?? []).prefix(20).enumerated()),
                id: \.offset) { (_, item) in
          Button(item.insertText) {
            self.editor.accept(item)
          }
          .font(.system(.callout, design: .monospaced))
          .buttonStyle(.bordered)
        }
      }
      .padding(.horizontal, 8)
    }
    .scrollIndicators(.hidden)
    .frame(height: 48)
    .background(.bar)
  }
}
#endif

// MARK: - Style

///
/// The fonts and colors of the code editors
///
enum CodeStyle {

  /// The font of an editor: programs use a smaller font on iOS
  static func font(for kind: CodeEditorModel.Kind) -> PlatformFont {
    #if os(macOS)
    return NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    #else
    let style: UIFont.TextStyle = kind == .program ? .footnote : .subheadline
    return UIFont.monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: style).pointSize,
                                       weight: .regular)
    #endif
  }

  /// The attributes of text without highlights
  static func attributes(for kind: CodeEditorModel.Kind) -> [NSAttributedString.Key: Any] {
    return [.font: CodeStyle.font(for: kind), .foregroundColor: CodeStyle.textColor]
  }

  private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> PlatformColor {
    #if os(macOS)
    return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    #else
    return UIColor(red: red, green: green, blue: blue, alpha: 1)
    #endif
  }

  #if os(macOS)
  static let textColor: PlatformColor = .labelColor
  static let prefixColor: PlatformColor = .secondaryLabelColor
  #else
  static let textColor: PlatformColor = .label
  static let prefixColor: PlatformColor = .secondaryLabel
  #endif
  static let errorColor: PlatformColor = .systemRed
  static let warningColor: PlatformColor = .systemOrange
  static let bracketColor: PlatformColor = PlatformColor.systemYellow.withAlphaComponent(0.4)

  /// The background of the script editor: white, or black in dark mode
  #if os(macOS)
  static let background = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .black : .white
  })
  #else
  static let background = Color(uiColor: .systemBackground)
  #endif

  /// The colors of the syntax classes
  static func color(_ syntaxClass: CSSourceAnalysis.SyntaxClass) -> PlatformColor {
    switch syntaxClass {
      case .keyword, .contextualKeyword, .boolean:
        return rgb(0.70, 0.15, 0.55)
      case .identifier, .operator:
        return CodeStyle.textColor
      case .definition:
        return rgb(0.10, 0.40, 0.75)
      case .parameter:
        return rgb(0.20, 0.55, 0.55)
      case .constructor:
        return rgb(0.45, 0.25, 0.75)
      case .number, .date:
        return rgb(0.15, 0.30, 0.85)
      case .string, .character:
        return rgb(0.80, 0.20, 0.15)
      case .reference:
        return rgb(0.85, 0.45, 0.0)
      case .comment:
        return rgb(0.40, 0.55, 0.35)
      case .symbol:
        return rgb(0.55, 0.40, 0.20)
      case .punctuation:
        return CodeStyle.prefixColor
      case .invalid:
        return CodeStyle.errorColor
    }
  }
}

// MARK: - Completion list

///
/// The list of completions of a code editor.
///
struct CompletionList: View {
  @Bindable var model: CodeEditorModel
  var maxItems = 8

  var body: some View {
    if let completions = self.model.completions {
      let items = Array(completions.items.prefix(50).enumerated())
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(items, id: \.offset) { (i, item) in
              Button {
                self.model.accept(item)
              } label: {
                HStack(spacing: 8) {
                  Text(CompletionList.symbol(item.kind))
                    .font(.caption.monospaced().bold())
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(CompletionList.color(item.kind),
                                in: RoundedRectangle(cornerRadius: 4))
                  Text(item.detail ?? item.name)
                    .font(.system(.callout, design: .monospaced))
                    .lineLimit(1)
                  Spacer(minLength: 0)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
                .background(i == self.model.selectedCompletion
                              ? Color.accentColor.opacity(0.25) : Color.clear)
              }
              .buttonStyle(.plain)
              .id(i)
              .help(item.documentation ?? item.kind.rawValue)
            }
          }
        }
        .frame(maxHeight: CGFloat(min(items.count, self.maxItems)) * 24)
        .onChange(of: self.model.selectedCompletion) {
          proxy.scrollTo(self.model.selectedCompletion)
        }
      }
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).stroke(.separator))
      .shadow(radius: 4)
    }
  }

  static func symbol(_ kind: CSSourceAnalysis.SymbolKind) -> String {
    switch kind {
      case .keyword: return "K"
      case .variable: return "V"
      case .function: return "F"
      case .parameter: return "P"
      case .constructor: return "C"
      case .pattern: return "M"
      case .type: return "T"
      case .syntax: return "S"
      case .library: return "L"
      case .sheet: return "#"
      case .table: return "≡"
    }
  }

  static func color(_ kind: CSSourceAnalysis.SymbolKind) -> Color {
    switch kind {
      case .keyword, .syntax: return .pink
      case .variable, .parameter: return .teal
      case .function: return .blue
      case .constructor, .pattern, .type: return .purple
      case .library: return .gray
      case .sheet, .table: return .orange
    }
  }
}
