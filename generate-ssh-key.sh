#!/usr/bin/env bash
#
# generate-ssh-key.sh
#
# Generate the SSH key once inside the running container and expose it in the
# workspace at /work via a symlink. This script is run once after the sandbox is
# created (documented in the README). The key is never stored in the container
# image; it lives in /work, which is the persistent host-backed workspace per
# ADR-001, so it survives container rebuilds and restarts.
#
# Usage (run inside the running container):
#   WORK=/work bash generate-ssh-key.sh
# If WORK is unset, the script defaults to /work.
#
# The script:
#   1. Ensures /work/.ssh exists.
#   2. Generates an RSA-4096 key at /work/.ssh/id_rsa only if it does not
#      already exist (so the script is effectively run once).
#   3. Creates a symlink /work/id_rsa pointing to the private key so the
#      key is conveniently reachable from /work by a simple name.
#
# The key is provisioned here; the push itself is then done from within /work
# using the same key (see the README for the push procedure).

set -euo pipefail

WORK="${WORK:-/work}"
ID="${ID_RSA:-id_rsa}"

# Ensure the workspace directory exists.
if [ ! -d "$WORK/.ssh" ]; then
  mkdir -p "$WORK/.ssh"
fi

KEY_FILE="$WORK/.ssh/${ID}"
SYMLINK_NAME="$WORK/${ID}"

# Generate the key only if it is not already present; otherwise reuse it so the
# script does not regenerate the key on every invocation.
if [ ! -f "$KEY_FILE" ]; then
  echo "==> Generating RSA-4096 SSH key — run once"
  ssh-keygen -t rsa -b 4096 -f "$KEY_FILE" -N ""
else
  echo "==> Key already present at $KEY_FILE; reusing existing key"
fi

# Expose the private key in /work through a symlink.
ln -sfn "$KEY_FILE" "$SYMLINK_NAME"
chmod 400 "$KEY_FILE"

echo "==> SSH key provisioned in /work"
echo "    Private key (via symlink): $WORK/$ID"
echo "    Public key: $WORK/.ssh/${ID}.pub"
echo ""
echo "==> Public key (register this with the remote before pushing):"
cat "$WORK/.ssh/${ID}.pub"

echo ""
echo "==> Example push using the key from /work:"
echo "    ssh -i '$WORK/$ID' git@github.com 'git -C $WORK push origin master'"
echo ""
echo "The key lives in $WORK, the host-backed workspace mounted at sandbox creation."
echo "It survives container rebuilds and restarts and is never stored in the image."
