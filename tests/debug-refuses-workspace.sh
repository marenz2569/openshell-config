#!/bin/bash
#
# debug-refuses-workspace.sh — reproduce the "refuses a workspace that cannot
# be created" failure in isolation and print full diagnostics.
#
# The suite (tests/run_tests.sh) checks assertion 69: after a workspace path
# that cannot be created is passed as WORK, generate-ssh-key.sh must exit
# non-zero and its error must mention the broken path.  The suite reports
# "missing: cannot create directory" when the captured message does not
# contain that substring — this reproducer dumps the real message so the
# failure is visible without guessing.
#
# Usage:  bash tests/debug-refuses-workspace.sh

set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GENERATE="$ROOT/generate-ssh-key.sh"

echo "== environment =="
echo "  kernel:   $(uname -srm 2>&1)"
echo "  shell:    $(bash --version 2>&1 | head -1)"
echo "  mkdir:    $(mkdir --version 2>&1 | head -1)"
echo "  env -i available: $(command -v env >/dev/null && echo yes || echo no)"
echo "  TMP dir:  $(mktemp -d /tmp/debug.XXXXXXXX 2>&1)"
echo

TMP="$(mktemp -d /tmp/debug-refuses.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

OUT_DIR="$TMP/not-a-dir"
cat > "$OUT_DIR" <<< "i am a regular file"

WORK="$OUT_DIR/sub"
echo "== reproducing the case =="
echo "  WORK = $WORK  (regular file is the parent of WORK/sub/.ssh)"
echo

echo "--- raw output of generate-ssh-key.sh ---"
output="$(env -i PATH="/usr/bin:/bin" HOME="$TMP/home" WORK="$WORK" bash "$GENERATE" 2>&1)"
code=$?
echo "  exit code: $code"
cat <<< "$output"
echo "--- end raw output ---"

echo
if [[ -z "$output" ]]; then
  echo "RESULT: script produced NO output — the failure is silent (check why mkdir is not erroring, or set -e in the script)."
elif [[ "$output" != *"cannot create directory"* ]]; then
  echo "RESULT: script errored but WITHOUT 'cannot create directory' — message is:"
  echo "  $output"
  echo "  => the suite hard-coded this exact substring; update the expected message"
  echo "     (or the test) to match what the script/mkdir actually emits on this platform."
else
  echo "RESULT: case reproduced as expected — message contains 'cannot create directory'."
  echo "  If the suite still fails on CI, the CI environment differs from this one;"
  echo "  run this script's 'environment ==' section on the runner to compare."
fi
