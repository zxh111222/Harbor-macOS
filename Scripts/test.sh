#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
if [[ -x .build/go/bin/go ]]; then
    export PATH="$PWD/.build/go/bin:$PATH"
    export GOPATH="$PWD/.build/go-path"
fi
if [[ ! -x .build/testenv/bin/python3 ]]; then
    python3 -m venv .build/testenv
    .build/testenv/bin/python3 -m pip install -r Tests/requirements.txt
fi
(cd Engine && go mod download && go mod verify && go vet ./... && go test ./... && go build -trimpath -o ../.build/harbor-engine .)
.build/testenv/bin/python3 Tests/integration.py .build/harbor-engine
./Scripts/check-ui.sh
