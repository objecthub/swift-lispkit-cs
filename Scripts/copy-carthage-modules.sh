#!/bin/bash
#
# copy-carthage-modules.sh
# LispKitCS
#
# Copies the modules of LispKit's package dependencies into Carthage/Build/Modules, with
# one folder per platform: macOS, iOS and iOS-Simulator.
#
# LispKit.xcframework is built without library evolution, so its compiled module refers to
# the modules of its Swift package dependencies (NumberKit, Atomics, MarkdownKit, ...).
# The compiler needs these modules to compile code that imports LispKit, but Carthage
# leaves them in its build cache. This script copies the Swift modules and the module maps
# of the C modules from that cache into Carthage/Build/Modules/<platform>, which the Xcode
# project adds to the Swift include paths of the matching SDK.
#
# Run this script after every `carthage bootstrap`, `carthage update` or `carthage build`.
# LispKit must have been built from source (`--no-use-binaries`) as XCFrameworks
# (`--use-xcframeworks`) with the current Xcode, so that Carthage's build cache contains
# the modules. Platforms that were not built are skipped.
#
# Usage: Scripts/copy-carthage-modules.sh [<carthage build cache of swift-lispkit>]
#
# Without an argument, the cache folder is derived from the selected Xcode version and the
# swift-lispkit commit in Cartfile.resolved.
#

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODULES="$PROJECT_DIR/Carthage/Build/Modules"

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

ARCHIVES="$CACHE/Build/Intermediates.noindex/ArchiveIntermediates"
CHECKOUTS="$CACHE/SourcePackages/checkouts"

if [ ! -d "$ARCHIVES" ] || [ ! -d "$CHECKOUTS" ]; then
  echo "error: no build of LispKit found in Carthage's build cache:" >&2
  echo "  $CACHE" >&2
  echo "Build LispKit from source with the current Xcode first:" >&2
  echo "  carthage bootstrap --platform macOS,iOS --use-xcframeworks --no-use-binaries" >&2
  exit 1
fi

# Copies the modules built for one platform from the folder of build products `$2` to
# Carthage/Build/Modules/$1.
copy_modules() {
  local platform="$1" products="$2"
  local dest="$MODULES/$platform"
  if [ ! -d "$products" ]; then
    echo "Skipping $platform: LispKit was not built for it"
    return
  fi
  rm -rf "$dest"
  mkdir -p "$dest"
  # Swift modules of the package dependencies
  local count=0
  for module in "$products"/*.swiftmodule; do
    [ -e "$module" ] || continue
    cp -R "$module" "$dest/"
    count=$((count + 1))
  done
  # C modules of the package dependencies: copy the folder of each module map. The
  # compiler finds a module `X` in `<include path>/X/module.modulemap`.
  local cmodules=0
  while IFS= read -r modulemap; do
    local name
    name=$(sed -n 's/^[[:space:]]*\(explicit[[:space:]]*\)\{0,1\}module[[:space:]]\{1,\}\([A-Za-z0-9_]\{1,\}\).*/\2/p' \
             "$modulemap" | head -n 1)
    if [ -n "$name" ] && [ ! -e "$dest/$name" ]; then
      cp -R "$(dirname "$modulemap")" "$dest/$name"
      cmodules=$((cmodules + 1))
    fi
  done < <(find "$CHECKOUTS" -name module.modulemap -not -path "*/Tests/*" -not -path "*/.build/*")
  echo "$platform: copied $count Swift modules and $cmodules C modules to $dest"
}

# Carthage archives the builds for macOS and iOS devices, and builds the iOS Simulator
# slice of the XCFramework without archiving
copy_modules "macOS" "$ARCHIVES/LispKit/BuildProductsPath/Release"
copy_modules "iOS" "$ARCHIVES/LispKit iOS/BuildProductsPath/Release-iphoneos"
copy_modules "iOS-Simulator" "$CACHE/Build/Products/Release-iphonesimulator"
