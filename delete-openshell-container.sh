#!/usr/bin/env bash
#
# delete-openshell-container.sh
#
# Safely removes an OpenShell sandbox. Per the ADR-001 workspace boundary the
# sandbox's runtime container (the running image/container of the same name)
# is removed first so no orphaned process remains; only then is the sandbox
# deleted via OpenShell.
#
# Usage:
#   chmod +x delete-openshell-container.sh
#   ./delete-openshell-container.sh [SANDBOX_NAME]
#
# Before first use:
#   - The OpenShell CLI must be installed and on your PATH (`openshell`).
#   - OpenShell must be authenticated before deleting a sandbox.
#
# This removes any running Docker container named after the sandbox, then runs
# `openshell sandbox delete`. The persistent host workspace (bind-mounted to the sandbox)
# is unaffected and remains on the host for reuse.

set -euo pipefail

SANDBOX_NAME="${1:-${SANDBOX_NAME:-default}}"

# Validate the sandbox name before touching anything — keep the name well-formed
# so the safety step and the sandbox reference stay well-formed.
if [[ ! "$SANDBOX_NAME" =~ ^[A-Za-z0-9._-]+$ ]]; then
  echo "error: invalid sandbox name '$SANDBOX_NAME' (allowed: A-Z a-z 0-9 . _ -)" >&2
  exit 2
fi

echo "==> Removing any running container with the same name ($SANDBOX_NAME) first..."
# Delete a running container whose name matches the sandbox name. This is a
# safety step so `openshell sandbox delete` has nothing orphaned to clean up.
# It is best-effort: if docker is unavailable or no such container is running,
# the command is a no-op.
if command -v docker >/dev/null 2>&1; then
  docker rm -f "$SANDBOX_NAME" 2>/dev/null || true
fi

echo "==> Deleting sandbox $SANDBOX_NAME via OpenShell"
openshell sandbox delete "$SANDBOX_NAME"

echo "==> Done. The running container and the sandbox $SANDBOX_NAME have been removed."
echo "    The persistent host workspace (bind-mounted to the sandbox) remains intact for reuse."
