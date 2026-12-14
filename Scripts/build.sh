#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
if [[ -x .build/go/bin/go ]]; then
    export PATH="$PWD/.build/go/bin:$PATH"
    export GOPATH="$PWD/.build/go-path"
fi
if ! command -v go >/dev/null; then
    echo '构建连接组件需要 Go 1.27.5 或更高版本，详见开发说明。' >&2
    exit 1
fi
arch=$(uname -m)
app="$PWD/Harbor.app"
flags=(-O -whole-module-optimization)
extras=()
arches=("$arch")
if [[ "$*" == *"--universal"* ]]; then arches=(arm64 x86_64); fi
if [[ "$*" == *"--test"* ]]; then
    app="$PWD/.build/HarborCheck.app"
    flags=(-Onone -D HARBOR_TEST)
    extras=(Tests/UITest.swift)
    arches=("$arch")
fi
stage="$(mktemp -d "$PWD/.build/build.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
target="$stage/Harbor.app"
bin="$target/Contents/MacOS"
mkdir -p "$bin"
cp Scripts/Info.plist "$target/Contents/"
if [[ "$*" == *"--test"* ]]; then
    plutil -replace CFBundleIdentifier -string app.harbor.ssh.checks "$target/Contents/Info.plist"
fi
cp -R Resources "$target/Contents/"
find "$target" -name .DS_Store -delete
(cd Engine && go mod download && go mod verify)
compile_arch(){
    local cpu="$1" goarch="$1"
    if [[ "$cpu" == x86_64 ]]; then goarch=amd64; fi
    mkdir -p "$stage/$cpu"
    (cd Engine && GOOS=darwin GOARCH="$goarch" CGO_ENABLED=0 go build -mod=readonly -trimpath -ldflags='-s -w' -o "$stage/$cpu/harbor-engine" .)
    swiftc -swift-version 5 -target "$cpu-apple-macos14.0" "${flags[@]}" Sources/*.swift ${extras[@]+"${extras[@]}"} -o "$stage/$cpu/Harbor"
}
if [[ "${#arches[@]}" == 2 ]]; then
    compile_arch arm64 &
    pid=$!
    compile_arch x86_64
    wait "$pid"
    for name in Harbor harbor-engine; do
        lipo -create "$stage/arm64/$name" "$stage/x86_64/$name" -output "$bin/$name"
        lipo "$bin/$name" -verify_arch arm64
        lipo "$bin/$name" -verify_arch x86_64
    done
else
    compile_arch "$arch"
    mv "$stage/$arch/Harbor" "$stage/$arch/harbor-engine" "$bin/"
fi
codesign --force --sign - --timestamp=none --identifier app.harbor.ssh.engine "$bin/harbor-engine"
codesign --force --sign - --timestamp=none "$target"
codesign --verify --deep --strict "$target"
if [[ -d "$app" ]]; then
    prior=$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")
    [[ "$prior" == "app.harbor.ssh" || "$prior" == "app.harbor.ssh.checks" ]] || { echo "目标文件夹另有用途，构建停止"; exit 1; }
    mv "$app" "$stage/old.app"
fi
if ! mv "$target" "$app"; then
    if [[ -d "$stage/old.app" && ! -e "$app" ]]; then mv "$stage/old.app" "$app"; fi
    exit 1
fi
echo "Built $app"
