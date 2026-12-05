#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Never run the unfiltered suite here. Tests written for other environments may use the general pasteboard.
# Match Foundation's temporaryDirectory (normally TMPDIR), even when called from a different shell.
tmp="$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)"
root="$(mktemp -d "${tmp%/}/Edison-IsolatedQA.XXXXXX")"
trap 'rm -rf -- "$root"' EXIT
export TMPDIR="$tmp"
export EDISON_QA_DATA_CONTAINER="$root"
swift test -Xswiftc -DEDISON_QA_ISOLATION --filter IsolatedAcceptanceTests
