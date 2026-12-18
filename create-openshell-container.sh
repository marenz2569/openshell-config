#!/usr/bin/env bash
#
# create-openshell-container.sh
#
# Builds the immutable openshell-config runtime image and creates an OpenShell
# sandbox/container whose workspace is persisted on the host.
#
# Purpose (ADR-001): the workspace context must not live inside the image, or it
# is lost when the image is rebuilt. This script therefore builds the image
# from the Dockerfile, provisions a persistent host workspace outside the image,
# creates the sandbox with the host workspace wired in, and generates the RSA
# 4096 SSH key in the workspace (ADR-002).
#
# One command starts an openshell — every step happens automatically:
#   (1) build the image
#   (2) provision the persistent host workspace
#   (3) create the sandbox (detached, no interactive session)
#   (4) generate the SSH key in the workspace (idempotent)
#   (5) print the public key for manual registration on the remote
# The sandbox is created with `--detach --no-tty`: without them
# `openshell sandbox create` would attach to an interactive shell and block the
# rest of the script, so the key would never be provisioned and the public
# key never printed. No main process is passed to the sandbox.
# No token is used or stored anywhere, and no network access is needed
# beyond the sandbox creation itself. The one remaining (human) step is
# registering the printed public key on the remote.
#
# Usage:
#   chmod +x create-openshell-container.sh
#   ./create-openshell-container.sh [SANDBOX_NAME]
#
# Before first use:
#   - The OpenShell CLI must be installed and on your PATH (`openshell`).
#   - Adjust WORKSPACE_ROOT / SANDBOX_NAME via environment variables or args
#     if needed.
#   - OpenShell must be authenticated before creating a sandbox.
#
# The workspace is always bind-mounted from the host, so it is reused across
# rebuilds and persists regardless of how often you rebuild the image.

set -euo pipefail

# Resolve the repository root (the directory two levels up from this script).
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

IMAGE_NAME="${OPENSHELL_IMAGE:-openshell-config}"
WORKSPACE_ROOT="${WORKSPACE_ROOT:-$HOME/openshell-context}"
SANDBOX_NAME="${1:-${SANDBOX_NAME:-default}}"

# Validate the sandbox name before touching anything — keep the workspace path
# and the `--name` flag well-formed and easy to clean up later.
if [[ ! "$SANDBOX_NAME" =~ ^[A-Za-z0-9._-]+$ ]]; then
  echo "error: invalid sandbox name '$SANDBOX_NAME' (allowed: A-Z a-z 0-9 . _ -)" >&2
  exit 2
fi

echo "==> 1. Building runtime image: $IMAGE_NAME"
docker build -t "$IMAGE_NAME" "$REPO_DIR"

echo "==> 2. Provisioning persistent host workspace: $WORKSPACE_ROOT/$SANDBOX_NAME"
if ! mkdir_out=$(mkdir -p "$WORKSPACE_ROOT/$SANDBOX_NAME" 2>&1); then
  echo "error: cannot create workspace $WORKSPACE_ROOT/$SANDBOX_NAME ($mkdir_out)" >&2
  exit 1
fi
export WORKSPACE="$WORKSPACE_ROOT/$SANDBOX_NAME"

echo "==> 3. Creating sandbox/container $SANDBOX_NAME with the workspace wired in"
# Wire the host workspace into the container via a bind mount. The workspace
# is reused and persists across rebuilds.
#
# NOTE: `/work` is a convention for the container mount target. If your OpenShell
# version expects a different mount point, adjust the `-v` target to match your
# sandbox definition (e.g. `-v "$WORKSPACE"`). The host path is always the
# workspace directory created above.
#
# The workspace path is interpolated into the JSON value for --driver-config-json,
# so escape backslashes and quotes first.
WORKSPACE_JSON_ESCAPED=$(printf '%s' "$WORKSPACE" | sed 's/\\/\\\\/g; s/"/\\"/g')

openshell sandbox create \
    --name "$SANDBOX_NAME" \
    --from "$IMAGE_NAME" \
    --provider rechenknecht \
    --restart-policy always \
    --policy "$REPO_DIR/policy.yaml" \
    --detach \
    --no-tty \
    --driver-config-json "{\"docker\":{\"mounts\":[{\"type\":\"bind\",\"source\":\"$WORKSPACE_JSON_ESCAPED\",\"target\":\"/work\",\"read_only\":false}]}}"

echo "==> 4. Generating the SSH key (idempotent — reused if already present)"
WORK="$WORKSPACE" bash "$REPO_DIR/generate-ssh-key.sh"

# ----------------------------------------------------------------------
# 5. Print the public key so it can be registered on the remote. No token is
# used or stored; the user adds the key manually (e.g. GitHub account settings).
PUB_KEY_FILE="$WORKSPACE/.ssh/id_rsa.pub"
echo ""
echo "==> 5. Public key for manual registration on the remote"
echo "    (add it at your remote's SSH-keys settings, e.g. GitHub:"
echo "    https://github.com/settings/keys)"
cat "$PUB_KEY_FILE"
echo ""
echo "==> Done. The sandbox is running with its workspace persisted on the host."
echo "    Workspace: $WORKSPACE"
echo "    Rebuild the image later without losing the workspace:"
echo "      docker build -t openshell-config $REPO_DIR"
echo "    The host workspace keeps the key intact across rebuilds."
