# openshell-config

Runtime image + OpenShell sandbox configuration for the Rechenknecht inference API.

## Mental model

- **Image (immutable):** base toolchain + non-secret runtime config baked from this repo — `models.json`, `settings.json`, `ssh.config`, `git.config`, `APPEND_SYSTEM.md`. Never workspace files or key material.
- **Workspace (`/work`):** host-backed directory bind-mounted at sandbox creation; survives rebuilds and restarts.
- **RSA-4096 SSH key:** generated once at sandbox creation, never baked into the image; lives in the workspace as `/work/id_rsa`.
- `policy.yaml` and `provider-rechenknecht.yaml` are repo-level config, used at sandbox creation, never baked into the image.

## Quick start

1. `./create-openshell-container.sh <sandbox-name>` — builds the image, provisions the host workspace, creates the sandbox (detached) and generates the key. It prints the public key; the sandbox stays running in the background (attach: `openshell sandbox exec <sandbox-name> -- <command>`).
2. Register the printed public key on every remote you push to (e.g. GitHub: https://github.com/settings/keys; elbforge.org: user settings → SSH/keys, or a deploy key on `ChaosVibeCoders/rechenknecht.nix`) — the one human step.
3. Push from `/work`: `ssh git@github.com 'git push origin master'` — no `-i` needed.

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

- `python3 tests/test_configs.py` — offline static validation of the config (strict YAML schema checks run when PyYAML is available; the rest run everywhere).
- `bash tests/run_tests.sh` — drives the real setup scripts with stubbed `docker`/`openshell` (and a failing `ssh-keygen` where needed).

## References

Decision records: `ADRs/`.
