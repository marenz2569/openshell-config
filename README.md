# openshell-config

Runtime image + OpenShell sandbox configuration for the Rechenknecht inference API.

## Mental model

- **Image (immutable):** base toolchain + non-secret runtime config baked from this repo — `models.json`, `settings.json`, `ssh.config`, `git.config`, `APPEND_SYSTEM.md`. Never workspace files or key material.
- **Workspace (`/work`):** host-backed directory bind-mounted at sandbox creation; survives rebuilds and restarts.
- **RSA-4096 SSH key:** generated once at sandbox creation, never baked into the image; lives in the workspace as `/work/id_rsa`.
- `policy.yaml` and `provider-rechenknecht.yaml` are repo-level config, used at sandbox creation, never baked into the image.

## Quick start

1. `./create-openshell-container.sh <sandbox-name>` — builds the image, provisions the host workspace, creates the sandbox (detached) and generates the key. It prints the public key; the sandbox stays running in the background (attach: `openshell sandbox exec <name> -- <command>`).
2. Register the printed public key on the remote (e.g. GitHub: https://github.com/settings/keys) — the one human step.
3. Push from `/work`: `ssh git@github.com 'git push origin master'` — no `-i` needed.

## Baked config

Both are baked into the image and picked up on every boot:

- `ssh.config` (`/home/pi/.ssh/config`) — github.com → `/work/id_rsa`, `IdentitiesOnly yes`, `StrictHostKeyChecking accept-new` (first connect is trust-on-first-use; no `known_hosts` is baked).
- `git.config` (`/home/pi/.gitconfig`) — `pi <pi@marenz.ee>`.
- `settings.json` — `defaultProvider: rechenknecht`, `defaultModel: Inkling-2-Mini-UD-Q2_K_XL`.
- `APPEND_SYSTEM.md` — baked as `/home/pi/.pi/agent/APPEND_SYSTEM.md`, appending to pi's default prompt.

## Rebuild / delete

- Rebuild: `docker build -t openshell-config .` — workspace unaffected, host path reused.
- Delete: `./delete-openshell-container.sh <sandbox-name>` — removes the sandbox and any same-named running container; the host workspace (and key) is retained.

## Tests

Run the full suite locally (needs `bash`, `ssh-keygen`, `stat`, `sha256sum` and
`python3`):

```sh
python3 tests/test_configs.py    # static validation of the repo config
bash tests/run_tests.sh          # failure-mode tests for the scripts
```

`tests/test_configs.py` parses the YAML/JSON files, validates the baked config
against the ones pi actually uses, and asserts no key material is baked into the
image; the strict YAML schema checks are skipped when PyYAML is not installed
(CI installs it). `tests/run_tests.sh` drives the real scripts with stub
`docker`/`openshell` binaries so nothing builds an image or touches the network:

- `create` rejects an invalid sandbox name before anything runs, aborts when the
  build fails and never reaches openshell, aborts when `openshell sandbox
  create` or the SSH-key backend fails, and on success binds the workspace read-
  write at `/work`, sets the GitHub SSH pointer and prints the public key.
- `generate-ssh-key` provisions a 4096-bit RSA key with 700/400/644 permissions,
  is idempotent, derives a missing public key, never overwrites an existing SSH
  config, and refuses a workspace that cannot be created.
- `delete` rejects an invalid sandbox name, tolerates a failing `docker rm -f`
  (best-effort) but not a failing `openshell sandbox delete`, and works with
  docker absent entirely.

All tests live under `$(mktemp -d)` and remove their key material on exit.

## References

Decision records: `ADRs/`.
