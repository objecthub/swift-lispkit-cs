//
//  CSPackageResources.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import LispKit

///
/// Support for builds with the Swift Package Manager. In such builds, LispKit does not
/// bundle its resources (Scheme libraries, assets and prelude), so they are taken from
/// the source code of LispKit: from its checkout in `.build/checkouts`, from a package
/// edited with `swift package edit`, or from a `swift-lispkit` directory next to this
/// package.
///
public enum CSPackageResources {

  /// The location of LispKit's resources relative to the root of its source code
  private static let resourcesPath = "Sources/LispKit/Resources"

  /// Returns the directory with LispKit's resources, or `nil` if it cannot be found. The
  /// search starts at the source code of this framework and then at the executable.
  public static func lispKitResources() -> URL? {
    let starts = [URL(fileURLWithPath: #filePath),
                  Bundle.main.executableURL?.resolvingSymlinksInPath()]
    for case let start? in starts {
      if let url = self.lispKitResources(searchingUpFrom: start) {
        return url
      }
    }
    return nil
  }

  /// Returns the directory with LispKit's resources, searching from `start` upwards.
  public static func lispKitResources(searchingUpFrom start: URL) -> URL? {
    let candidates = [".build/checkouts/swift-lispkit",
                      "checkouts/swift-lispkit",
                      "Packages/swift-lispkit",
                      "swift-lispkit"]
    var dir = start.standardizedFileURL.deletingLastPathComponent()
    while dir.path != "/" {
      for candidate in candidates {
        let url = dir.appendingPathComponent(candidate, isDirectory: true)
                     .appendingPathComponent(self.resourcesPath, isDirectory: true)
        if FileManager.default.fileExists(
             atPath: url.appendingPathComponent("Libraries", isDirectory: true).path) {
          return url
        }
      }
      dir = dir.deletingLastPathComponent()
    }
    return nil
  }

  /// Adds the directory `root` with LispKit's resources to the search paths of `context`:
  /// `root` for files, `root/Libraries` for libraries and `root/Assets` for assets.
  public static func addSearchPaths(for root: URL, to context: Context) {
    _ = context.fileHandler.prependSearchPath(root.path)
    _ = context.fileHandler.prependAssetSearchPath(
          root.appendingPathComponent("Assets", isDirectory: true).path)
    _ = context.fileHandler.prependLibrarySearchPath(
          root.appendingPathComponent("Libraries", isDirectory: true).path)
  }
}
