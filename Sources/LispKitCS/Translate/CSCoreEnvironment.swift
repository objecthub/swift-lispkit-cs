//
//  CSCoreEnvironment.swift
//  LispKitCS
//
//  Created by Matthias Zenger on 18/12/2026.
//

import Foundation
import LispKit

///
/// The CS core environment [D12]. All names that the translation of CS syntax introduces
/// (`define`, `lambda`, `list`, `cs-equal?`, ...) are emitted as symbols that are lexically
/// qualified with this environment. User definitions therefore cannot change the meaning
/// of CS syntax.
///
public final class CSCoreEnvironment {

  /// The libraries imported into the core environment
  public static let libraries: [[String]] = [
    ["lispkit", "base"],
    ["lispkit", "iterate"],
    ["lispkit", "hashtable"],
    ["lispkit", "record"],
    ["lispkit", "gvector"],
    ["lispkit", "dynamic"],
    ["lispkit", "datatype"],
    ["lispkit", "internal"],
    ["lispkit", "date-time"],
    ["lispkit", "cs", "runtime"]
  ]

  public unowned let context: Context
  public let environment: Environment
  public let env: Env
  /// Core-qualified symbols by name. Translations may run concurrently, e.g. formulas that
  /// are compiled on different threads, so the cache is guarded by `cacheLock`.
  private var cache: [String: Symbol] = [:]
  private let cacheLock = NSLock()

  /// Creates the core environment; registers the `(lispkit cs)` prelude first if it is not
  /// yet known to the library manager.
  public init(context: Context) throws {
    self.context = context
    try CSCoreEnvironment.registerPrelude(in: context)
    let environment = Environment(in: context)
    let result = context.evaluator.execute { _ in
      for library in CSCoreEnvironment.libraries {
        try environment.import(library)
      }
      return .void
    }
    if case .error(let error) = result {
      throw error
    }
    self.environment = environment
    self.env = Env(environment)
  }

  /// Returns the core-qualified symbol for `name`.
  public func symbol(_ name: String) -> Symbol {
    return self.cacheLock.withLock {
      if let sym = self.cache[name] {
        return sym
      }
      let sym = Symbol(self.context.symbols.intern(name), self.env)
      self.cache[name] = sym
      return sym
    }
  }

  /// Returns the core-qualified symbol for `name` as an expression.
  public func expr(_ name: String) -> Expr {
    return .symbol(self.symbol(name))
  }

  // MARK: - Prelude

  /// The URL of the prelude library `(lispkit cs)` in the bundle of this framework.
  public static var preludeURL: URL? {
    #if SWIFT_PACKAGE
    return Bundle.module.url(forResource: "cs", withExtension: "sld")
    #else
    return Bundle(for: CSCoreEnvironment.self).url(forResource: "cs", withExtension: "sld")
    #endif
  }

  /// Registers the prelude libraries `(lispkit cs runtime)` and `(lispkit cs)`, which are
  /// defined in `cs.sld`, and the native part `(lispkit cs native)` with the library manager
  /// of `context`.
  public static func registerPrelude(in context: Context) throws {
    if (try? context.libraries.lookup(CSNativeLibrary.self)) == nil {
      try context.libraries.register(libraryType: CSNativeLibrary.self)
    }
    let name = context.libraries.name("lispkit", "cs")
    // `lookup` throws if the library is neither registered nor found on disk; `try?`
    // flattens its optional result
    if (try? context.libraries.lookup(name)) != nil {
      return
    }
    guard let url = CSCoreEnvironment.preludeURL else {
      throw RuntimeError.custom("error", "cannot find the CS prelude library (lispkit cs)", [])
    }
    let source = try String(contentsOf: url, encoding: .utf8)
    let parser = Parser(symbols: context.symbols, input: TextInput(string: source))
    while !parser.finished {
      let library = try parser.parse().datum
      guard case .pair(_, .pair(let libName, let declarations)) = library else {
        throw RuntimeError.custom("error", "malformed CS prelude library", [])
      }
      try context.libraries.register(name: libName,
                                     declarations: declarations,
                                     origin: url.path)
    }
  }
}
