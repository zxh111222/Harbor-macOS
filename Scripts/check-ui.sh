#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/build.sh --test
python="$PWD/.build/testenv/bin/python3"
if [[ ! -x "$python" ]]; then echo '请先执行 Scripts/test.sh 以准备测试依赖。'; exit 1; fi
export HARBOR_TEST_HOME="$(mktemp -d "$PWD/.build/review.XXXXXX")"
export HARBOR_FIXTURE="$(mktemp -d /tmp/HarborTest.XXXXXX)"
echo "$HARBOR_TEST_HOME" > .build/review-path
"$python" -W ignore Tests/fixtures.py "$HARBOR_FIXTURE" > "$HARBOR_FIXTURE/log" 2>&1 &
server=$!
cleanup(){
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
    rm -rf "$HARBOR_FIXTURE"
}
trap cleanup EXIT
for ((i=0;i<200;i++)); do
    if [[ -s "$HARBOR_FIXTURE/server.json" ]]; then break; fi
    if ! kill -0 "$server" 2>/dev/null; then cat "$HARBOR_FIXTURE/log"; exit 1; fi
    sleep .1
done
.build/HarborCheck.app/Contents/MacOS/Harbor
echo "Screenshots $HARBOR_TEST_HOME"
