//
//  CSSheetsApp.swift
//  CS Sheets
//
//  Created by Matthias Zenger on 19/12/2026.
//

import SwiftUI
import UniformTypeIdentifiers

/// LispKit has a `Color` type, too
typealias Color = SwiftUI.Color

///
/// CS Sheets: a small spreadsheet that uses LispKit CS for its formulas and scripts. It
/// shows how an app embeds LispKit CS: a workbook of sheets (`CSWorkbook`), a formula bar
/// and a script editor with highlighting, error markers and completion
/// (`CSSourceAnalysis`).
///
@main
struct CSSheetsApp: App {
  var body: some Scene {
    WindowGroup {
      ContentView()
    }
    #if os(macOS)
    .defaultSize(width: 1280, height: 800)
    #endif
  }
}

///
/// Opens a workbook: one of the samples of the app, or a folder of CSV files.
///
struct ContentView: View {
  @State private var model: WorkbookModel? = nil
  @State private var loadError: String? = nil
  @State private var importing = false

  /// The samples bundled with the app
  static let samples = ["Store", "Budget"]

  var body: some View {
    NavigationStack {
      Group {
        if let model = self.model {
          WorkbookView(model: model)
            .id(ObjectIdentifier(model))
        } else if let error = self.loadError {
          ContentUnavailableView("Cannot open the workbook", systemImage: "tablecells",
                                 description: Text(error))
        } else {
          ProgressView()
        }
      }
      .navigationTitle(self.model?.title ?? "CS Sheets")
      #if os(iOS)
      .navigationBarTitleDisplayMode(.inline)
      #endif
      .toolbar {
        ToolbarItem(placement: .navigation) {
          Menu("Open", systemImage: "folder") {
            ForEach(ContentView.samples, id: \.self) { name in
              Button("Sample: \(name)") {
                self.open(.sample(name))
              }
            }
            Divider()
            Button("Open Folder…") {
              self.importing = true
            }
          }
        }
      }
      .fileImporter(isPresented: self.$importing, allowedContentTypes: [.folder]) { result in
        switch result {
          case .success(let url):
            self.open(.folder(url))
          case .failure(let error):
            self.loadError = error.localizedDescription
        }
      }
    }
    .task {
      if self.model == nil {
        self.open(.sample(ContentView.samples[0]))
      }
    }
  }

  private func open(_ source: WorkbookModel.Source) {
    do {
      self.model = try WorkbookModel(source)
      self.loadError = nil
    } catch {
      self.model = nil
      self.loadError = "\(error)"
    }
  }
}
