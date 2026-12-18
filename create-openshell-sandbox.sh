#!/usr/bin/env bash
#
# create-openshell-sandbox.sh
#
# Kubernetes path (ADR-005): builds the runtime image and creates the OpenShell
# sandbox as a pod in its own namespace, with the workspace persisted on an RWX
# PersistentVolumeClaim mounted at /work. The agent inside the sandbox may
# spawn containers in that namespace through the service-account credentials the
# API server mounts into the pod (see k8s/role.yaml); there is no kubeconfig.
#
# The failure contract (ADR-004):
#   - invalid sandbox names, namespaces, storage classes or secrets are rejected
#     BEFORE anything touches the cluster (exit 2 on name/namespace/class, 1 on
#     missing storage class or missing kubectl);
#   - the credential secret must already exist: the script never creates it and
#     aborts before provisioning anything else when it is missing;
#   - an apply failure aborts before the sandbox pod is created and before the
#     SSH key step runs; the SSH-key exec failure aborts before any public key
#     is printed.
#
# Usage:
#   chmod +x create-openshell-sandbox.sh
#   STORAGE_CLASS=<rwx-capable-class> ./create-openshell-sandbox.sh [SANDBOX_NAME]
#
# Before first use:
#   - kubectl must be installed and configured against the cluster (the only
#     credential this script uses is the human's own kubectl context).
#   - The namespace must be created (kubectl apply -f k8s/namespace.yaml) and
#     the inference API secret must be created out-of-band by the operator:
#       kubectl -n openshell-agent create secret generic rechenknecht-api-key \
#         --from-literal=OPENAI_API_KEY=...
#   - STORAGE_CLASS must name an RWX-capable storage class; the default class is
#     usually RWO, so it must be named explicitly.
#
# Environment overrides:
#   OPENSHELL_IMAGE   image name (default openshell-config)
#   K8S_NAMESPACE     sandbox namespace (default openshell-agent)
#   K8S_SECRET        inference API secret (default rechenknecht-api-key)
#   KUBECONTEXT       optional kubectl --context
#   NO_IMAGE_BUILD    set to 1 to skip the docker build (push the image to the
#                     cluster registry separately)

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
K8S_DIR="$REPO_DIR/k8s"

IMAGE_NAME="${OPENSHELL_IMAGE:-openshell-config}"
NAMESPACE="${K8S_NAMESPACE:-openshell-agent}"
SECRET="${K8S_SECRET:-rechenknecht-api-key}"
STORAGE_CLASS="${STORAGE_CLASS:-}"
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
if [[ ! "$SECRET" =~ $K8S_NAME_RE ]]; then
  echo "error: invalid secret name '$SECRET' (must be a lowercase DNS label)" >&2
  exit 2
fi

# An RWX PVC needs an RWX-capable class; refusing an unset or malformed class
# here keeps the failure loud and named before the first kubectl call.
if [[ -z "$STORAGE_CLASS" ]]; then
  echo "error: STORAGE_CLASS must name an RWX-capable storage class (ADR-005)" >&2
  exit 1
fi
if [[ ! "$STORAGE_CLASS" =~ ^[A-Za-z0-9._-]+$ ]]; then
  echo "error: invalid storage class '$STORAGE_CLASS' (allowed: A-Z a-z 0-9 . _ -)" >&2
  exit 2
fi

if ! command -v kubectl >/dev/null 2>&1; then
  echo "error: kubectl must be installed before creating a sandbox pod" >&2
  exit 1
fi

KCTL_ARGS=()
if [[ -n "${KUBECONTEXT:-}" ]]; then
  KCTL_ARGS=(--context "$KUBECONTEXT")
fi

# Substitute the placeholders in the manifest templates. The name and storage
# class are regex-validated above, so the sed is injection-safe.
render() { # manifest file -> substituted manifest on stdout
  sed "s/__SANDBOX_NAME__/$SANDBOX_NAME/g; s/__STORAGE_CLASS__/$STORAGE_CLASS/g" "$K8S_DIR/$1"
}

echo "==> 0. Building runtime image: $IMAGE_NAME"
if [[ "${NO_IMAGE_BUILD:-0}" != "1" ]]; then
  docker build -t "$IMAGE_NAME" "$REPO_DIR"
else
  echo "    skipped (NO_IMAGE_BUILD=1) — the image must already be in the cluster registry"
fi

echo "==> 1. Namespace: $NAMESPACE"
kubectl "${KCTL_ARGS[@]}" apply -f "$K8S_DIR/namespace.yaml"

echo "==> 2. Credential secret '$SECRET' must already exist (never created here, never committed)"
if ! kubectl "${KCTL_ARGS[@]}" -n "$NAMESPACE" get secret "$SECRET" >/dev/null; then
  echo "error: secret '$SECRET' not found in namespace $NAMESPACE — create it out-of-band before running this script" >&2
  exit 1
fi

echo "==> 3. Provisioning RBAC, the RWX workspace PVC, and the quota"
kubectl "${KCTL_ARGS[@]}" apply -f "$K8S_DIR/serviceaccount.yaml"
kubectl "${KCTL_ARGS[@]}" apply -f "$K8S_DIR/role.yaml"
kubectl "${KCTL_ARGS[@]}" apply -f "$K8S_DIR/rolebinding.yaml"
render pvc.yaml | kubectl "${KCTL_ARGS[@]}" apply -f -
kubectl "${KCTL_ARGS[@]}" apply -f "$K8S_DIR/resourcequota.yaml"

echo "==> 4. Sandbox pod (deployment $SANDBOX_NAME in $NAMESPACE)"
render sandbox-deployment.yaml | kubectl "${KCTL_ARGS[@]}" apply -f -

echo "==> 5. SSH key (idempotent — reused if already present on the PVC)"
# Pipe the repo script into the pod; the key lands on the RWX workspace and
# survives pod rebuilds (ADR-001/002). The baked ssh.config already points at
# /work/id_rsa, so no config is written here.
kubectl "${KCTL_ARGS[@]}" -n "$NAMESPACE" exec "deploy/$SANDBOX_NAME" -- env WORK=/work bash -s < "$REPO_DIR/generate-ssh-key.sh"

echo ""
echo "==> Done. The sandbox pod is running with its workspace on the RWX PVC."
echo "    Namespace: $NAMESPACE"
echo "    PVC:       openshell-workspace (ReadWriteMany, class $STORAGE_CLASS)"
echo "    Attach:    kubectl -n $NAMESPACE exec -it deploy/$SANDBOX_NAME -- bash"
echo "    Spawn test: kubectl -n $NAMESPACE apply -f k8s/examples/spawned-pod.example.yaml"
echo "    The agent authenticates with the mounted service-account token; the"
echo "    Role allows pods create/get/list/watch/delete in $NAMESPACE only."
