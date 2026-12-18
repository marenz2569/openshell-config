# openshell-config

Runtime image + OpenShell sandbox configuration for the Rechenknecht inference API.

## Mental model

- **Image (immutable):** base toolchain + non-secret runtime config baked from this repo — `models.json`, `settings.json`, `ssh.config`, `git.config`, `APPEND_SYSTEM.md`. Never workspace files or key material.
- **Workspace (`/work`):** host-backed directory bind-mounted at sandbox creation; survives rebuilds and restarts.
- **RSA-4096 SSH key:** generated once at sandbox creation, never baked into the image; lives in the workspace as `/work/id_rsa`.
- `policy.yaml` and `provider-rechenknecht.yaml` are repo-level config, used at sandbox creation, never baked into the image.
- **Kubernetes path (ADR-005):** on a cluster the sandbox runs as a pod in its own namespace (`openshell-agent`); the workspace is an RWX `PersistentVolumeClaim` mounted at `/work` in the sandbox pod and in every pod the agent spawns. Credentials are Kubernetes-provided objects only (projected service-account token + out-of-band namespace Secret); the agent spawns containers through namespace-scoped RBAC (`k8s/role.yaml`: pods create/get/list/watch/delete, nothing else). The docker path above remains the legacy path until the cluster is deployed. See `PLAN.md` for the change map.

## Quick start

1. `./create-openshell-container.sh <sandbox-name>` — builds the image, provisions the host workspace, creates the sandbox (detached) and generates the key. It prints the public key; the sandbox stays running in the background (attach: `openshell sandbox exec <sandbox-name> -- <command>`).
2. Register the printed public key on every remote you push to (e.g. GitHub: https://github.com/settings/keys; elbforge.org: user settings → SSH/keys, or a deploy key on `ChaosVibeCoders/rechenknecht.nix`) — the one human step.
3. Push from `/work`: `ssh git@github.com 'git push origin master'` — no `-i` needed.

### Kubernetes path (ADR-005)

1. Create the namespace and the inference API secret out of band (the repo never creates the secret):
   `kubectl apply -f k8s/namespace.yaml` and
   `kubectl -n openshell-agent create secret generic rechenknecht-api-key --from-literal=OPENAI_API_KEY=...`.
2. `STORAGE_CLASS=<rwx-capable-class> ./create-openshell-sandbox.sh <sandbox-name>` — applies RBAC + RWX PVC + quota, starts the sandbox pod, generates the SSH key on the PVC, prints the public key for registration.
3. Spawn test from the agent: `kubectl -n openshell-agent apply -f k8s/examples/spawned-pod.example.yaml` — the spawned pod mounts the same RWX workspace at `/work`.
4. `./delete-openshell-sandbox.sh <sandbox-name>` — removes only the sandbox pod; the PVC, namespace, RBAC and quota survive.

## Baked config

Both are baked into the image and picked up on every boot:

- `ssh.config` (`/home/pi/.ssh/config`) — github.com and elbforge.org → `/work/id_rsa`, `IdentitiesOnly yes`, `StrictHostKeyChecking accept-new` (first connect is trust-on-first-use; no `known_hosts` is baked). elbforge.org hosts the rechenknecht.nix git repo; egress is allowed by the `elbforge_ssh` policy in `policy.yaml` (applies at the next sandbox creation, not retroactively).
- `git.config` (`/home/pi/.gitconfig`) — `pi <pi@marenz.ee>`.
- `settings.json` — `defaultProvider: rechenknecht`, `defaultModel: Inkling-2-Mini-UD-Q2_K_XL`.
- `APPEND_SYSTEM.md` — baked as `/home/pi/.pi/agent/APPEND_SYSTEM.md`, appending to pi's default prompt.

## Rebuild / delete

- Rebuild: `docker build -t openshell-config .` — workspace unaffected, host path reused.
- Delete: `./delete-openshell-container.sh <sandbox-name>` — removes the sandbox and any same-named running container; the host workspace (and key) is retained.

## Tests

See `ADRs/adr-004-failure-mode-tests.md` for what must be tested (and where it lives).

Both suites follow the same contract: one line per check (`ok   -`/`not ok -`/`skip -`), a final `# N passed, M failed, K skipped` summary, and exit codes 0 (all pass), 1 (failures), 2 (checks skipped).

- `python3 tests/test_configs.py` — offline static validation of the config (strict YAML schema checks run when PyYAML is available; the rest run everywhere). Includes the `k8s/` manifests (own namespace, RWX access mode, namespace-scoped pod-only RBAC, no `hostPath`, no `Secret` objects, no key material).
- `bash tests/run_tests.sh` — drives the real setup scripts with stubbed `docker`/`openshell`/`kubectl` (and a failing `ssh-keygen` where needed); the Kubernetes scripts are never given a real cluster.

## References

Decision records: `ADRs/`. Architecture plan for the Kubernetes path: `PLAN.md`.
