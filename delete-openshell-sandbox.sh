#!/usr/bin/env bash
#
# delete-openshell-sandbox.sh
#
# Removes the sandbox pod (the Deployment and its pod) created by
# create-openshell-sandbox.sh. Per the ADR-001 workspace boundary, the RWX
# PersistentVolumeClaim — and the namespace, RBAC and quota that own it — is
# never deleted by this script. The workspace and its key survive for reuse.
#
# The failure contract (ADR-004):
#   - invalid sandbox names and namespaces are rejected BEFORE anything touches
#     the cluster (exit 2);
#   - kubectl must be installed (exit 1);
#   - a failing delete aborts the script.
#
# Usage:
#   chmod +x delete-openshell-sandbox.sh
#   ./delete-openshell-sandbox.sh [SANDBOX_NAME]
#
# Environment overrides:
#   K8S_NAMESPACE  sandbox namespace (default openshell-agent)
#   KUBECONTEXT    optional kubectl --context

set -euo pipefail

NAMESPACE="${K8S_NAMESPACE:-openshell-agent}"
SANDBOX_NAME="${1:-${SANDBOX_NAME:-default}}"

# Kubernetes object names are lowercase DNS labels (RFC 1123). Validate before
# touching anything — the same contract as the docker scripts (exit 2).
K8S_NAME_RE='^[a-z0-9]([-a-z0-9.]*[a-z0-9])?$'
if [[ ! "$SANDBOX_NAME" =~ $K8S_NAME_RE ]]; then
  echo "error: invalid sandbox name '$SANDBOX_NAME' (kubernetes names must be lowercase: a-z 0-9 . -)" >&2
  exit 2
fi
if [[ ! "$NAMESPACE" =~ $K8S_NAME_RE ]]; then
  echo "error: invalid namespace '$NAMESPACE' (must be a lowercase DNS label)" >&2
  exit 2
fi

if ! command -v kubectl >/dev/null 2>&1; then
  echo "error: kubectl must be installed before deleting a sandbox pod" >&2
  exit 1
fi

KCTL_ARGS=()
if [[ -n "${KUBECONTEXT:-}" ]]; then
  KCTL_ARGS=(--context "$KUBECONTEXT")
fi

echo "==> Deleting sandbox pod (deployment $SANDBOX_NAME in $NAMESPACE)"
# Only the sandbox workload is removed. PVC, namespace, RBAC and quota are
# retained on purpose — they own the persistent workspace (ADR-001/005).
# --ignore-not-found makes this a no-op when the pod is already gone, so the
# retained workspace is never mistaken for cleanup.
if ! kubectl "${KCTL_ARGS[@]}" -n "$NAMESPACE" delete deployment "$SANDBOX_NAME" --ignore-not-found; then
  echo "error: cannot delete deployment '$SANDBOX_NAME' in namespace $NAMESPACE" >&2
  exit 1
fi

echo "==> Done. The sandbox pod $SANDBOX_NAME has been removed."
echo "    Retained in namespace $NAMESPACE (workspace persistence, ADR-005):"
echo "      PVC openshell-workspace (RWX), namespace, service account, Role, quota"
echo "    Recreate the sandbox with ./create-openshell-sandbox.sh — the key on the"
echo "    PVC is still there and is reused."
