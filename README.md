# openshell-config

Runtime image configuration for OpenShell sandboxes (the Rechenknecht inference API).

## Purpose

This repository defines the **immutable** runtime image that OpenShell sandboxes use.
The central principle is recorded in **ADR-001**: the workspace/context must
**never live inside the image**. The context is provided on the **host** as a
named volume declared at sandbox *creation* time, so it survives image rebuilds
and container restarts.

## The problem

Rebuilding the image from the `Dockerfile` regenerated the image from scratch,
and anything baked into it was lost. The workspace (the user's project files)
was therefore the most important state to protect.

## Solution (ADR-001)

- The `Dockerfile` carries **only immutable configuration**: the provider
  profile (`provider-rechenknecht.yaml`), the provider models
  (`rechenknecht-models.json`), and the network/filesystem policy
  (`policy.yaml`). It contains **no workspace**.
- The mutable workspace is persisted on the **host** behind a named volume,
  declared at sandbox creation time via OpenShell. The volume is reused across
  rebuilds, so the context is never lost when you rebuild the image.
- The decision, options considered, consequences, and explicit Apply/Verify steps
  are recorded in `ADRs/adr-001-context-persistence-via_host_volume.md`.

## Changes applied

1. `Dockerfile` — added `curl` so the provider's required client binary is
   present in the runtime image (the provider's smoke test uses curl).
2. `rechenknecht-models.json` — normalized to consistent 2-space indentation.
   `input` arrays and `maxTokens` are now clean; `$OPENAI_API_KEY` templating is
   unchanged.
3. `ADRs/adr-001-context-persistence-via_host_volume.md` — added. Codifies the
   boundary: workspace lives on the host as a named volume, never in the image.
4. `ADRs/adr-002-runtime-generated-ssh-key-in-work.md` — added. Documents the
   decision to push via SSH using an SSH key generated once at runtime in the
   container and exposed via a symlink in `/work`; the key is never stored in
   the image and persists in the host-backed `/work` workspace.
5. `provider-rechenknecht.yaml` and `policy.yaml` — retained as a sound
   baseline.

## How to use (per ADR-001)

1. Create a persistent workspace on the host, **outside the image**. Example:
   `mkdir -p ~/openshell-context/<sandbox-name>`
2. Create the sandbox (container) and declare the workspace as a named volume.
   The OpenShell `sandbox create` command does this — see
   `create-openshell-container.sh` for an automated helper.
3. Use the sandbox as normal.
4. Rebuild the image freely:
   `docker build -t openshell-config .`
   The workspace is unaffected: it is not part of the image and is restored
   from the host when you recreate the sandbox.

## Deleting a sandbox

To remove a sandbox safely, first delete any running container/process that has
the sandbox's name, then delete the sandbox via OpenShell. This prevents an
orphaned running process from remaining behind:

1. Remove any running container with the sandbox name (best effort — this is a
   no-op if there is nothing running with that name).
   `docker rm -f <SANDBOX_NAME>`
2. Delete the sandbox via OpenShell.
   `openshell sandbox delete --name <SANDBOX_NAME>`

A companion `delete-openshell-container.sh` helper performs both steps in one go:
   `./delete-openshell-container.sh <SANDBOX_NAME>`

## Generating the SSH key

After the sandbox is created and running, the SSH key used to push to the
remote is generated **once inside the running container** via `generate-ssh-key.sh`.
The key is deliberately not stored in the container image — the image remains
immutable and carries only the configuration (`rechenknecht-models.json`).

Steps:
1. Run the key-generation script once inside the running sandbox. From the host,
execute it in the container (e.g. via `docker exec` or OpenShell's command
feature):
   `WORK=/work bash generate-ssh-key.sh`
   The script (the file `generate-ssh-key.sh` at the repo root, executable) generates an ed25519
   (elliptic-curve) key at `/work/.ssh/id_ed25519` and creates a symlink
   `/work/id_ed25519` pointing to the private key so the key is conveniently
   reachable from `/work`. If a key already exists in `/work/.ssh`, the script
   reuses it, so it only needs to be run once when the sandbox is provisioned.
2. Push to the remote from within `/work` using the generated key:
   `ssh -i '/work/id_ed25519' git@github.com 'git push origin master'`
   (adjust the host part to your actual SSH URL if it differs from
   `git@github.com:marez2569/openshell-config.git`).
3. The key now lives in `/work`, the persistent host-backed workspace (declared as
   a named volume per ADR-001). It survives container rebuilds and restarts
   without being regenerated, and it is never part of the image.

## Container creation script

`create-openshell-container.sh` builds the image, provisions the persistent host
workspace, and then invokes `openshell sandbox create` with the workspace wired
in as a named volume.

Before first use:
- The OpenShell CLI must be installed and on your `PATH` (`openshell`).
- Adjust `WORKSPACE_ROOT`/`SANDBOX_NAME` (via env vars or the script argument)
  if needed.
- OpenShell must be authenticated before creating a sandbox.

The workspace is always declared as a named volume, so it persists across image
rebuilds.

## Verification

- `docker build -t openshell-config .` produces the immutable image.
- The workspace is declared on the host and never appears in the image — the
  only `COPY` is `rechenknecht-models.json`.
- Confirm the workspace is present and writable inside the running sandbox.
- Confirm it survives a rebuild (`docker build` again) and is restored to a new
  sandbox creation via the named volume.

## ADRs

- `ADRs/adr-001-context-persistence-via_host_volume.md` — host-backed volume
  strategy. Persists the workspace context on the host as a named volume declared
  at sandbox creation, so it survives rebuilds and restarts.
- `ADRs/adr-002-runtime-generated-ssh-key-in-work.md` — Push via SSH using an
  SSH key generated once at runtime in the container and exposed via a symlink in
  `/work`; the key is never stored in the image and persists in the host-backed
  `/work` workspace across rebuilds and restarts.

To publish, run `git push origin master` (working tree is clean).
