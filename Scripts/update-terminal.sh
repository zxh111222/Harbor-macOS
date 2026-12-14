#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
(cd Scripts/terminal && npm ci --ignore-scripts)
src=Scripts/terminal/node_modules/@xterm
for package in xterm addon-fit addon-search; do
    cp "$src/$package/lib/$package.js" Resources/Terminal/
    cp "$src/$package/LICENSE" "Resources/Licenses/$package.txt"
done
cp "$src/xterm/css/xterm.css" Resources/Terminal/
