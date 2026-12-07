#!/bin/bash
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_DIR="$(mktemp -d)"
trap 'rm -rf "$TEST_DIR"' EXIT

# Execute the production load/error boundary without a decoder or tvOS UI.
# The engine fixture models Aether's documented contract: a failed load keeps
# negotiated display criteria until its owner explicitly stops the engine.
python3 - "$REPO_ROOT" "$TEST_DIR" <<'PY'
from pathlib import Path
import sys

root, output = map(Path, sys.argv[1:])
source = (root / "Sources/SyncnextHybrid/HybridPlaybackSession.swift").read_text()
start = source.index('        do {\n            startupDiagnostics.mark("renderer-load-begin"')
end = source.index('\n\n        if let selected = request.initialAudioTrackID,', start)
template = (root / "Tests/StartupFailure/LoadFailureChecks.swift").read_text()
(output / "LoadFailureChecks.swift").write_text(template.replace("        // PRODUCTION_ENGINE_LOAD", source[start:end]))
PY

xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library \
    -module-cache-path "$TEST_DIR/module-cache" \
    "$TEST_DIR/LoadFailureChecks.swift" -o "$TEST_DIR/load-failure-checks"
"$TEST_DIR/load-failure-checks"
