#!/usr/bin/env bash
#
# generate-ssh-key.sh
#
# Generate the SSH key once and expose it in the workspace at /work via a
# symlink. The key is never stored in the container image; it lives in the
# workspace, which is the persistent host-backed workspace per ADR-001, so it
# survives container rebuilds and restarts.
#
# Usage (run from the host against the host workspace, or inside the sandbox):
#   WORK=<host workspace dir> bash generate-ssh-key.sh   # from the host
#   WORK=/work bash generate-ssh-key.sh                    # inside the sandbox
# If WORK is unset, the script defaults to /work (the in-sandbox path).
#
# The script:
#   1. Ensures <workspace>/.ssh exists.
#   2. Generates an RSA-4096 key at <workspace>/.ssh/id_rsa only if it does not
#      already exist (so the script is effectively run once).
#   3. Creates a symlink <workspace>/id_rsa pointing to the private key so the
#      key is conveniently reachable from the workspace by a simple name.
#
# The key is provisioned here; the push itself is then done from within /work
# using the same key (see the README for the push procedure).

set -euo pipefail

WORK="${WORK:-/work}"
ID="${ID_RSA:-id_rsa}"

# Ensure the workspace directory exists, then lock the .ssh directory down:
# a private key lives in it and the directory must not be group/world readable.
# Fail loudly with the broken path named, instead of relying on the raw mkdir
# message (which varies across platforms).
if ! mkdir_out=$(mkdir -p "$WORK/.ssh" 2>&1); then
  echo "error: cannot create workspace $WORK/.ssh ($mkdir_out)" >&2
  exit 1
fi

chmod 700 "$WORK/.ssh"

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

# The public key must exist for the create script to print it for manual
# registration. Add a missing one by deriving it from the private key.
if [ ! -f "$WORK/.ssh/${ID}.pub" ]; then
  echo "==> Public key missing — deriving it from the private key"
  ssh-keygen -y -P "" -f "$KEY_FILE" > "$WORK/.ssh/${ID}.pub"
fi
chmod 644 "$WORK/.ssh/${ID}.pub"

# Expose the private key in /work through a symlink. Use a relative target so
# the symlink resolves inside the sandbox (where the workspace is mounted) as
# well as on the host.
ln -sfn ".ssh/${ID}" "$SYMLINK_NAME"
chmod 400 "$KEY_FILE"

echo "==> SSH key provisioned in /work"
echo "    Private key (via symlink): $WORK/$ID"
echo "    Public key: $WORK/.ssh/${ID}.pub"

# Wire the git remotes (github.com, elbforge.org, gitea.c3d2.de) at the workspace key so
# ssh/git pick it up automatically. Only create the config if it is missing —
# never overwrite an existing one.
CONF="$HOME/.ssh/config"
if [ ! -f "$CONF" ]; then
  mkdir -p "$HOME/.ssh"
  cat > "$CONF" <<EOF
Host github.com
    HostName github.com
    User git
    Port 22
    IdentityFile $WORK/$ID
    IdentitiesOnly yes
    StrictHostKeyChecking accept-new

Host elbforge.org
    HostName elbforge.org
    User git
    Port 22
    IdentityFile $WORK/$ID
    IdentitiesOnly yes
    StrictHostKeyChecking accept-new

Host gitea.c3d2.de
    HostName gitea.c3d2.de
    User git
    Port 22
    IdentityFile $WORK/$ID
    IdentitiesOnly yes
    StrictHostKeyChecking accept-new
EOF
  chmod 600 "$CONF"
  echo "==> Wrote default SSH config: github.com + elbforge.org + gitea.c3d2.de -> $WORK/$ID"
else
  echo "==> SSH config already present at $CONF; leaving it untouched"
fi
echo ""
echo "==> Public key (register this with the remote before pushing):"
cat "$WORK/.ssh/${ID}.pub"

echo ""
echo "==> Example push using the key from /work:"
echo "    ssh -i '$WORK/$ID' git@github.com 'git -C $WORK push origin master'"
echo ""
echo "The key lives in $WORK, the host-backed workspace mounted at sandbox creation."
echo "It survives container rebuilds and restarts and is never stored in the image."
