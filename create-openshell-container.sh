#!/usr/bin/env bash
#
# create-openshell-container.sh
#
# Builds the immutable openshell-config runtime image and creates an OpenShell
# sandbox/container whose workspace is persisted on the host as a named volume.
#
# Purpose (ADR-001): the workspace context must not live inside the image, or it
# is lost when the image is rebuilt. This script therefore (1) builds the image
# from the Dockerfile, (2) provisions a persistent host workspace outside the
# image, and (3) creates the sandbox declaring the workspace as a named volume.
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
# The workspace is always declared as a named volume, so it is reused across
# rebuilds and persists regardless of how often you rebuild the image.

set -euo pipefail

# Resolve the repository root (the directory two levels up from this script).
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

IMAGE_NAME="${OPENSHELL_IMAGE:-openshell-config}"
WORKSPACE_ROOT="${WORKSPACE_ROOT:-$HOME/openshell-context}"
SANDBOX_NAME="${1:-default}"

echo "==> 1. Building runtime image: $IMAGE_NAME"
docker build -t "$IMAGE_NAME" "$REPO_DIR"

echo "==> 2. Provisioning persistent host workspace: $WORKSPACE_ROOT/$SANDBOX_NAME"
mkdir -p "$WORKSPACE_ROOT/$SANDBOX_NAME"
export WORKSPACE="$WORKSPACE_ROOT/$SANDBOX_NAME"

echo "==> 3. Creating sandbox/container $SANDBOX_NAME with workspace as a named volume"
# Wire the host workspace into the container. Declaring it as a named volume
# means the workspace is reused and persists across rebuilds.
#
# NOTE: `/work` is a convention for the container mount target. If your OpenShell
# version expects a different mount point, adjust the `-v` target to match your
# sandbox definition (e.g. `-v "$WORKSPACE"`). The host path is always the
# workspace directory created above.
openshell sandbox create \
    --name "$SANDBOX_NAME" \
    --image "$IMAGE_NAME" \
    -v "$WORKSPACE:/work" \
    --workspace "$WORKSPACE"

echo "==> Done. The sandbox is running with its workspace persisted on the host."
echo "    Workspace: $WORKSPACE"
echo "    Rebuild the image later without losing the workspace:"
echo "      docker build -t openshell-config $REPO_DIR"
echo "    The named volume keeps the workspace intact across rebuilds."
