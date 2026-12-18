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
/// printer [F9] and access to datatype values [F10] to `(lispkit cs runtime)`; library
/// `(lispkit cs)` exports what is meant for users.
///
public final class CSNativeLibrary: NativeLibrary {

  /// The printer used by `cs-write`, `cs-display` and `cs-string`
  public let printer: CSPrinter

  public required init(in context: Context) throws {
    self.printer = CSPrinter(symbols: context.symbols)
    try super.init(in: context)
  }

  public override class var name: [String] {
    return ["lispkit", "cs", "native"]
  }

  public override func declarations() {
    self.define(Procedure("cs-write-string", self.writeString))
    self.define(Procedure("cs-display-string", self.displayString))
    self.define(Procedure("cs-type-id", self.typeId))
    self.define(Procedure("cs-variant-name", self.variantName))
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
}
