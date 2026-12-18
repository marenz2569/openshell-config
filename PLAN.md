# Plan: Kubernetes path — sandbox as a pod, agent-spawned containers

Companion to `ADRs/adr-005-kubernetes-sandbox-pod-and-rwx-workspace.md`. This is the change map for the architecture; the scaffolding below is implemented in this repo and gated by the tests (ADR-004), but has never run against a live cluster.

## 1. Runtime boundary: container → pod

| Concern | Docker path (today) | Kubernetes path (ADR-005) |
|---|---|---|
| Sandbox instance | `docker` container from `openshell-config` | `Deployment` (single replica, `Recreate`) in namespace `openshell-agent` |
| Workspace `/work` | host bind mount (`WORKSPACE_ROOT/<name>`) | `PersistentVolumeClaim` `openshell-workspace`, `ReadWriteMany`, mounted at `/work` |
| Persistence across rebuilds | host directory (ADR-001) | PVC — outlives the pod; deleting the sandbox never deletes the PVC |
| Image | immutable, non-secret config baked (ADR-003) | same image; add `kubectl` to the toolchain |
| Credentials | workspace SSH key (ADR-002) + `OPENAI_API_KEY` env | projected service-account token (K8s-provided) + pre-existing namespace `Secret`; no kubeconfig anywhere |
| Enforcement (landlock/network) | `policy.yaml` | pod `securityContext` + RBAC + `ResourceQuota`; `NetworkPolicy` is an open question |
| Lifecycle | `create-openshell-container.sh` / `delete-openshell-container.sh` | `create-openshell-sandbox.sh` / `delete-openshell-sandbox.sh` (legacy scripts retained) |

`policy.yaml` keeps enforcing the legacy docker path unchanged. The docker scripts remain the entry point until the cluster is deployed; the K8s scripts take over after.

## 2. Shared RWX workspace

- `k8s/pvc.yaml`: PVC `openshell-workspace`, `accessModes: [ReadWriteMany]`, `storageClassName: __STORAGE_CLASS__` (injected by the create script; an RWX-capable class is required — the script refuses to run without `STORAGE_CLASS`).
- Mounted read-write at `/work` in the sandbox pod and in every pod the agent spawns. RWX is only needed *because* the agent spawns pods; a sandbox-only workspace could be RWO.
- The SSH key lives on the PVC (generated inside the pod via `generate-ssh-key.sh`, `WORK=/work`) — same ADR-002 rule: never in the image, never in the repo.

## 3. Credentials as Kubernetes objects only

- ServiceAccount `openshell-agent` with `automountServiceAccountToken: true`. The in-cluster config is implicit: `kubectl` resolves the API server, the CA and the token from the mounted SA files — no kubeconfig file exists, so there is nothing to leak, no `-i`-style pointer, nothing to bake.
- `OPENAI_API_KEY` is read from the pre-existing `Secret` `rechenknecht-api-key` via `secretKeyRef` in the pod env. The repo never creates the secret; the create script refuses to apply anything before the secret exists.
- The create script refuses to touch the cluster without a valid name, namespace, RWX storage class, or an existing credential secret — failure contract in ADR-004, tested with a stubbed `kubectl`.

## 4. The agent's spawn rights

`k8s/role.yaml` (namespace-scoped `Role`, bound by `k8s/rolebinding.yaml` to the sandbox SA):

- `pods`: create, get, list, watch, delete (delete so the agent can clean up what it spawns)
- `pods/log`: get
- nothing else — no `secrets`, no `serviceaccounts`, no deployments/jobs, no cluster roles, no other namespace

Resource caps are a namespace `ResourceQuota` (`k8s/resourcequota.yaml`): 10 pods, 2 CPU, 2 Gi. Spawned pods must mount `openshell-workspace` at `/work` and run as uid/gid 1000 — template in `k8s/examples/spawned-pod.example.yaml`.

## 5. Tests (ADR-004 contract, no live cluster)

- `tests/test_configs.py`: static validation of every `k8s/` manifest — own namespace, RWX access mode, namespace-scoped Role only (never a `ClusterRole`), verbs restricted to pods/pods-log with no `secrets`, no `kind: Secret` objects in the repo, no key material, no `hostPath`, sandbox pod runs as 1000 and mounts the PVC at `/work`, `kubectl` installed in the image. Strict YAML parse when PyYAML is available.
- `tests/run_tests.sh`: failure contract of the new scripts against a stubbed `kubectl` — invalid names rejected before anything touches the cluster (exit 2); missing storage class or missing `kubectl` aborts; missing credential secret aborts before provisioning; apply failure aborts before key generation; key-generation exec failure never prints a public key; happy path applies in order namespace → secret check → RBAC → PVC → quota → pod → exec, and delete removes only the sandbox pod (never the PVC/namespace/RBAC).

## 6. Open questions before the cluster is live

1. Concrete RWX storage class (CephFS/NFS-like; the default class is usually RWO, so it must be named explicitly).
2. Image registry/pull policy inside the cluster (`imagePullPolicy: IfNotPresent` assumes the image is present or pushable).
3. Whether the agent gets `pods/exec` on pods it spawned (currently denied).
4. NetworkPolicy for the namespace (OpenShell network enforcement has no cluster equivalent yet).
5. Per-spawn container limits vs. namespace quota only.
