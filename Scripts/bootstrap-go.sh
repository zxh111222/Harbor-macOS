#!/bin/bash
# Optional local toolchain for machines that have Apple Command Line Tools only.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -x .build/go/bin/go ]]; then .build/go/bin/go version; exit 0; fi
if [[ -e .build/go ]]; then echo ".build/go 已存在，请先检查该路径。"; exit 1; fi
case "$(uname -m)" in
    arm64) arch=arm64; sum=fc3e42ad253316ca380b8c79650e5949a2070035240bcba14020400eef19d2b0 ;;
    x86_64) arch=amd64; sum=830cfc7aa9cac957f03908131bee2a0e0e5d5b22f1596e2b5dcdd8740e1ee597 ;;
    *) echo "需要运行 macOS 的 Mac。"; exit 1 ;;
esac
mkdir -p .build
stage=$(mktemp -d "$PWD/.build/toolchain.XXXXXX")
trap 'rm -rf "$stage"' EXIT
curl -fLSs --retry 2 --proto '=https' --proto-redir '=https' "https://go.dev/dl/go1.27.5.darwin-$arch.tar.gz" -o "$stage/go.tgz"
(cd "$stage" && echo "$sum  go.tgz" | shasum -a 256 -c - && tar -xzf go.tgz)
mv "$stage/go" .build/go
.build/go/bin/go version
