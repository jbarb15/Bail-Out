#!/bin/bash
# The parts that need no iPad, tested on a Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
port="${PORT:-8765}"
out="${TMPDIR:-/tmp}/bail-out-tests"
swiftc -swift-version 5 App/Logic/*.swift Tests/*.swift -o "$out"
python3 Tests/mock.py "$port" & mock=$!
trap 'kill $mock' EXIT
for _ in $(seq 50); do curl -s -o /dev/null http://127.0.0.1:$port/ && break; sleep 0.1; done
MOCK_PORT=$port "$out"
