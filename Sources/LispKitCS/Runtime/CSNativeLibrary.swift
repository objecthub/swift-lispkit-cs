//
//  CSNativeLibrary.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import LispKit

///
/// The native part of the CS prelude, library `(lispkit cs native)`. It provides the CS
/// printer [F9], access to datatype values [F10] and the loading of CS files to
/// `(lispkit cs runtime)`; library `(lispkit cs)` exports what is meant for users.
///
/// LispKit creates one instance of this library per LispKit context, so it owns the CS
/// context of the LispKit context (see `CSContext.shared(in:)`).
///
public final class CSNativeLibrary: NativeLibrary {

  /// The printer used by `cs-write`, `cs-display` and `cs-string`
  public let printer: CSPrinter

  /// The CS context of the LispKit context; created on first request by `csContext()`.
  /// It cannot be created by the initializer: creating its core environment imports
  /// `(lispkit cs runtime)`, which imports this library.
  private var cs: CSContext? = nil

  public required init(in context: Context) throws {
    self.printer = CSPrinter(symbols: context.symbols)
    try super.init(in: context)
  }

  public override class var name: [String] {
    return ["lispkit", "cs", "native"]
  }

  /// Returns the CS context of the LispKit context, creating it on first request.
  public func csContext() throws -> CSContext {
    if let cs = self.cs {
      return cs
    }
    let cs = try CSContext(native: self)
    self.cs = cs
    return cs
  }

  public override func declarations() {
    self.define(Procedure("cs-write-string", self.writeString))
    self.define(Procedure("cs-display-string", self.displayString))
    self.define(Procedure("cs-type-id", self.typeId))
    self.define(Procedure("cs-variant-name", self.variantName))
    self.define(Procedure("cs-load", self.load))
  }

  /// Returns the written form of `expr` as a string.
  private func writeString(_ expr: Expr) -> Expr {
    return .makeString(self.printer.write(expr))
  }

  /// Returns the display form of `expr` as a string.
  private func displayString(_ expr: Expr) -> Expr {
    return .makeString(self.printer.display(expr))
  }

  /// Returns the type id of a value created by a type of `make-type`, such as a datatype
  /// value, or `#f` for other values. The type id is the first value that `make-type`
  /// returns, e.g. `<Tree>` for `define-datatype <Tree>`; the tag of a value is the pair
  /// of the type id and the id of its supertype.
  private func typeId(_ expr: Expr) -> Expr {
    guard case .tagged(.pair(let id, _), _) = expr else {
      return .false
    }
    return id
  }

  /// Returns the name of the variant of a datatype value, or `#f` if `expr` is not a
  /// datatype value.
  private func variantName(_ expr: Expr) -> Expr {
    guard case .tagged(_, .pair(.symbol(let name), _)) = expr else {
      return .false
    }
    return .symbol(name)
  }

  // MARK: - Loading CS files

  /// `cs-load(path [, env])` evaluates the CS program in file `path` in environment `env`
  /// and returns the value of its last top-level item, or void if that item is a
  /// definition or an import. A relative path is resolved against the current directory;
  /// if there is no such file, `.lcs` is appended. Without `env`, the program is evaluated in
  /// the environment of the CS code that calls `cs-load` (e.g. the environment of the
  /// REPL), and outside of CS code in LispKit's interaction environment, like `load`. The
  /// file is parsed with the options of the calling CS code, so spreadsheet references are
  /// enabled in it if they are enabled in the code that loads it. Within the loaded
  /// program, `source-directory()` returns the directory of the file.
  /// Loading ends with the first syntax error or uncaught exception.
  private func load(args: Arguments) throws -> (Procedure, Exprs) {
    guard args.count == 1 || args.count == 2 else {
      throw RuntimeError.argumentCount(of: "cs-load", min: 1, max: 2, args: .makeList(args))
    }
    let cs = try self.csContext()
    let filename = self.resolve(try args.first!.asPath())
    let environment: Environment
    if args.count == 2 {
      environment = try args[args.startIndex + 1].asEnvironment()
    } else if let current = cs.currentEnvironment?.environment {
      environment = current
    } else {
      environment = self.context.environment
    }
    guard self.context.fileHandler.isFile(atPath: filename) else {
      throw RuntimeError.custom("error", "cs-load: cannot find file $0",
                                [args.first!])
    }
    let url = URL(fileURLWithPath: filename)
    let source: String
    do {
      source = try String(contentsOf: url, encoding: .utf8)
    } catch {
      throw RuntimeError.os(error)
    }
    let parsed = cs.parse(program: source, options: cs.currentOptions ?? .program)
    let (exprs, diagnostics) = cs.translate(parsed)
    if let error = diagnostics.first(where: { $0.isError }) {
      throw error.runtimeError(sourceId: self.context.sources.obtainSourceId(for: url))
    }
    var items = exprs[...]
    switch parsed.statements.last {
      case .none, .definition(_), .importDecl(_, _):
        items.append(.makeList(.procedure(CSNativeLibrary.void)))
      case .expression(_):
        break
    }
    return try self.loadNext(items,
                             directory: self.context.fileHandler.directory(filename),
                             in: environment)
  }

  /// A procedure that returns void
  private static let void = Procedure("void", { () -> Expr in .void })

  /// Returns the absolute path of the CS file `path`
  private func resolve(_ path: String) -> String {
    let fileHandler = self.context.fileHandler
    let directory = self.context.evaluator.currentDirectoryPath
    let suffix = "." + CSContext.fileExtension
    if !fileHandler.isFile(atPath: path, relativeTo: directory) && !path.hasSuffix(suffix) &&
       fileHandler.isFile(atPath: path + suffix, relativeTo: directory) {
      return fileHandler.path(path + suffix, relativeTo: directory)
    }
    return fileHandler.path(path, relativeTo: directory)
  }

  /// Compiles the first of the top-level expressions `exprs` of a loaded file, followed by
  /// a tail call of a procedure that continues with the remaining expressions, as LispKit's
  /// `load` does. Every top-level item is compiled only after the previous ones were
  /// evaluated, so that imports and definitions are in effect for the items after them.
  private func loadNext(_ exprs: ArraySlice<Expr>,
                        directory: String,
                        in environment: Environment) throws -> (Procedure, Exprs) {
    guard let expr = exprs.first else {
      return (CSNativeLibrary.void, [])
    }
    var body = Expr.pair(expr, .null)
    let rest = exprs.dropFirst()
    if !rest.isEmpty {
      let next = Procedure("<cs-loader>", { [unowned self] (_: Arguments) in
        try self.loadNext(rest, directory: directory, in: environment)
      })
      body = .pair(expr, .pair(.makeList(.procedure(next)), .null))
    }
    let code = try Compiler.compile(expr: body,
                                    in: .global(environment),
                                    optimize: true,
                                    inDirectory: directory)
    return (Procedure(CSContext.topLevelName, code), [])
  }
}
