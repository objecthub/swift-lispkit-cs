#!/bin/bash
#
# copy-carthage-modules.sh
# LispKitCS
#
# Copies the modules of LispKit's package dependencies into Carthage/Build/Mac/Modules.
#
# LispKit.framework is built without library evolution, so its compiled module refers to
# the modules of its Swift package dependencies (NumberKit, Atomics, MarkdownKit, ...).
# The compiler needs these modules to compile code that imports LispKit, but Carthage
# leaves them in its build cache. This script copies the Swift modules and the module maps
# of the C modules from that cache into Carthage/Build/Mac/Modules, which the Xcode project
# adds to the Swift include paths.
#
# Run this script after every `carthage update` or `carthage build` for macOS. LispKit
# must have been built from source (`--no-use-binaries`) with the current Xcode, so that
# Carthage's build cache contains the modules.
#
# Usage: Scripts/copy-carthage-modules.sh [<carthage build cache of swift-lispkit>]
#
# Without an argument, the cache folder is derived from the selected Xcode version and the
# swift-lispkit commit in Cartfile.resolved.
#

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="$PROJECT_DIR/Carthage/Build/Mac/Modules"

if [ $# -ge 1 ]; then
  CACHE="$1"
else
  # The commit of swift-lispkit that Carthage resolved
  COMMIT=$(sed -n 's/^github "objecthub\/swift-lispkit" "\(.*\)"$/\1/p' \
             "$PROJECT_DIR/Cartfile.resolved")
  if [ -z "$COMMIT" ]; then
    echo "error: cannot find swift-lispkit in Cartfile.resolved" >&2
    exit 1
  fi
  # Carthage names its cache folders after the Xcode version and build, e.g. 27.3_27C47
  XCODE_VERSION=$(xcodebuild -version | sed -n 's/^Xcode \(.*\)$/\1/p')
  XCODE_BUILD=$(xcodebuild -version | sed -n 's/^Build version \(.*\)$/\1/p')
  CACHE="$HOME/Library/Caches/org.carthage.CarthageKit/DerivedData/${XCODE_VERSION}_${XCODE_BUILD}/swift-lispkit/$COMMIT"
fi

PRODUCTS="$CACHE/Build/Intermediates.noindex/ArchiveIntermediates/LispKit/BuildProductsPath/Release"
CHECKOUTS="$CACHE/SourcePackages/checkouts"

if [ ! -d "$PRODUCTS" ] || [ ! -d "$CHECKOUTS" ]; then
  echo "error: no macOS build of LispKit found in Carthage's build cache:" >&2
  echo "  $CACHE" >&2
  echo "Build LispKit from source with the current Xcode first:" >&2
  echo "  carthage update --platform macOS --no-use-binaries" >&2
  exit 1
fi

rm -rf "$DEST"
mkdir -p "$DEST"

# Swift modules of the package dependencies
count=0
for module in "$PRODUCTS"/*.swiftmodule; do
  cp -R "$module" "$DEST/"
  count=$((count + 1))
done
echo "Copied $count Swift modules"

# C modules of the package dependencies: copy the folder of each module map. The compiler
# finds a module `X` in `<include path>/X/module.modulemap`.
while IFS= read -r modulemap; do
  name=$(sed -n 's/^[[:space:]]*\(explicit[[:space:]]*\)\{0,1\}module[[:space:]]\{1,\}\([A-Za-z0-9_]\{1,\}\).*/\2/p' \
           "$modulemap" | head -n 1)
  if [ -n "$name" ] && [ ! -e "$DEST/$name" ]; then
    cp -R "$(dirname "$modulemap")" "$DEST/$name"
    echo "Copied C module $name"
  fi
done < <(find "$CHECKOUTS" -name module.modulemap -not -path "*/Tests/*" -not -path "*/.build/*")

echo "Modules are in $DEST"
