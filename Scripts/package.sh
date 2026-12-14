#!/bin/bash
# Produce a universal, locally signed application and an independently verified ZIP.
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/build.sh --universal
mkdir -p dist
version=$(plutil -extract CFBundleShortVersionString raw Harbor.app/Contents/Info.plist)
archive="Harbor-$version-macOS-universal.zip"
stage=$(mktemp -d "$PWD/.build/package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
ditto -c -k --norsrc --noextattr --noqtn --keepParent Harbor.app "$stage/$archive"
unzip -tq "$stage/$archive"
ditto -x -k "$stage/$archive" "$stage/check"
codesign --verify --deep --strict --all-architectures "$stage/check/Harbor.app"
for name in Harbor harbor-engine; do
    lipo "$stage/check/Harbor.app/Contents/MacOS/$name" -verify_arch arm64
    lipo "$stage/check/Harbor.app/Contents/MacOS/$name" -verify_arch x86_64
    cmp "Harbor.app/Contents/MacOS/$name" "$stage/check/Harbor.app/Contents/MacOS/$name"
done
mv "$stage/$archive" "dist/$archive"
(cd dist; shasum -a 256 "$archive" > SHA256SUMS.txt; shasum -a 256 -c SHA256SUMS.txt)
