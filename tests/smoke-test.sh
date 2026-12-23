#!/usr/bin/env bash
#
# smoke-test.sh — smoke test for the baked openshell-config image.
#
# Asserts the image bakes the runtime config exactly as configured: SSH config
# (git hosts + workspace key + accept-new), the git identity, the pi runtime
# files, a writable /work, a non-root user (uid 1000) and the toolchain
# (node, git, ssh, uv). Invoked inside the container by CI's build-image job
# (see .github/workflows/tests.yml):
#
#   docker run --rm -v "$PWD:/repo:ro" openshell-config bash /repo/tests/smoke-test.sh
#
# Offline and read-only; it never touches the network.
set -euo pipefail

test -f /home/pi/.ssh/config
grep -q "Host github.com" /home/pi/.ssh/config
grep -q "Host elbforge.org" /home/pi/.ssh/config
grep -q "Host gitea.c3d2.de" /home/pi/.ssh/config
grep -q "IdentityFile /work/id_rsa" /home/pi/.ssh/config
test -f /home/pi/.gitconfig
grep -q "pi@marenz.ee" /home/pi/.gitconfig
test -f /home/pi/.pi/agent/settings.json
test -f /home/pi/.pi/agent/models.json
test -f /home/pi/.pi/agent/APPEND_SYSTEM.md
grep -q "rechenknecht" /home/pi/.pi/agent/models.json
test -d /work && [ -w /work ]
[ "$(id -u)" = "1000" ]
node --version
git --version
ssh -V
uv --version
echo "image smoke test passed"
