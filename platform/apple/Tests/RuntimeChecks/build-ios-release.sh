#!/usr/bin/env bash
set -euo pipefail

package_path=$(cd "$(dirname "$0")/../.." && pwd)
arch=$(uname -m)
sdk=$(xcrun --sdk iphonesimulator --show-sdk-path)

build() {
  swift build --build-system native --package-path "$package_path" --configuration release \
    --disable-sandbox --disable-keychain --product LUIAppleBackendStatic \
    --triple ${arch}-apple-ios17.0-simulator --sdk "$sdk" -Xswiftc -enable-testing "$@"
}

if [ "${1:-}" != --artifacts-only ]; then
  build
  exit
fi

# Cold CI runs use the same isolated files that cache hits restore.
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
build --scratch-path "$scratch"
release=${arch}-apple-ios-simulator/release
artifact_dir="$package_path/.build/$release"
mkdir -p "$artifact_dir"
cp -R "$scratch/$release/Modules" "$artifact_dir/"
cp "$scratch/$release/libLUIAppleBackendStatic.a" "$artifact_dir/"
