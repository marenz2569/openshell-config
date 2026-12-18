#!/bin/bash
#
# debug-refuses-workspace.sh — reproduce the "refuses a workspace that cannot
# be created" failure in isolation and print full diagnostics.
#
# The suite (tests/run_tests.sh) checks the workspace-refuse case: after a workspace path
# that cannot be created is passed as WORK, generate-ssh-key.sh must exit
# non-zero and its error must mention the broken path.  The suite reports
# "not ok" when the captured message does not contain the broken path —
# this reproducer dumps the real message so the failure is visible without guessing.
#
# Usage:  bash tests/debug-refuses-workspace.sh
#
# NOTE (added in 0663630; keep this script — do not delete or merge it):
#   The workspace-refuse assertion failed on CI because the CI runner
#   ships uutils coreutils 0.10.0, whose mkdir prints "mkdir: Not a directory"
#   (no path, no "cannot create directory") — unlike GNU coreutils' wording.
#   The suite therefore checks the broken path appears in the captured
#   output, and generate-ssh-key.sh fails loud with its own path-named
#   message instead of the raw mkdir output. This script reproduces the case
#   in isolation and dumps environment + raw message so the failure is visible
#   without guessing. Kept for manual use — it is intentionally NOT wired
#   into CI (the suite in tests/run_tests.sh is the gate, and the
#   workspace-refuse asserts already fail loud with the path in the output).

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
  echo "RESULT: script produced NO output — the failure is silent."
elif [[ "$output" != *"cannot create workspace"* ]]; then
  echo "RESULT: script errored but WITHOUT the expected loud failure — message is:"
  echo "  $output"
  echo "  => the DEBUG method is what found the CI-only wording difference in the first place;"
  echo "     look closely at the real message in the captured output and compare it with the"
  echo "     current assertion needle ($WORK) — the fix is in generate-ssh-key.sh."
else
  echo "RESULT: case reproduced as expected — output contains 'cannot create workspace'."
  echo "  If the suite still fails on CI, the runner differs from this host; run this"
  echo "  script on the runner and compare its environment section and raw output."
fi
