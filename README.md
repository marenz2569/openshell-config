# openshell-config

Runtime image + OpenShell sandbox configuration for the Rechenknecht inference API.

## Mental model

- **Image (immutable):** base toolchain + non-secret runtime config baked from this repo — `models.json`, `settings.json`, `ssh.config`, `git.config`, `APPEND_SYSTEM.md`. Never workspace files or key material.
- **Workspace (`/work`):** host-backed directory bind-mounted at sandbox creation; survives rebuilds and restarts.
- **RSA-4096 SSH key:** generated once at sandbox creation, never baked into the image; lives in the workspace as `/work/id_rsa`.
- `policy.yaml` and `provider-rechenknecht.yaml` are repo-level config, used at sandbox creation, never baked into the image.

## Quick start

1. `./create-openshell-container.sh <sandbox-name>` — builds the image, provisions the host workspace, creates the sandbox (detached) and generates the key. It prints the public key; the sandbox stays running in the background (attach: `openshell sandbox exec <sandbox-name> -- <command>`).
2. Register the printed public key on every remote you push to (e.g. GitHub: https://github.com/settings/keys; elbforge.org: user settings → SSH/keys, or a deploy key on `ChaosVibeCoders/rechenknecht.nix`; gitea.c3d2.de: user settings → SSH/keys, or a deploy key on the repo) — the one human step.
3. Push from `/work`: `ssh git@github.com 'git push origin master'` — no `-i` needed.

## Runtime tools

- `uv` — installed at image-build time (latest release, `/usr/local/bin`). The repo ships a committed uv project (`pyproject.toml` in this repo) with PyYAML for the python tests: `uv sync` creates it, `uv run python tests/test_configs.py` runs them inside it. Access to the PyPI index (all packages, GET/read-only; broad enough that any resolvable package downloads, still enforced and uv-binary-only) is granted by `pypi_https` in `policy.yaml` — it takes effect at the next sandbox creation.

## Baked config

Both are baked into the image and picked up on every boot:

- `ssh.config` (`/home/pi/.ssh/config`) — github.com, elbforge.org, gitea.c3d2.de and rechenknecht (the box at the private LAN IPv4 172.22.99.215, logged in as the marenz account over the same workspace key) → `/work/id_rsa`, `IdentitiesOnly yes`, `StrictHostKeyChecking accept-new` (first connect is trust-on-first-use; no `known_hosts` is baked). elbforge.org hosts the rechenknecht.nix git repo; gitea.c3d2.de hosts git repositories. `github_ssh` / `elbforge_ssh` / `gitea_ssh` / `rechenknecht_ssh` in `policy.yaml` allow SSH (port 22/tcp) with the ssh+git binaries, applied at the next sandbox creation, not retroactively.
- `policy.yaml` — one policy per git host, same shape everywhere (shared YAML anchors for the common blocks): one SSH policy (port 22/tcp, ssh + ssh-keyscan [+ git] binaries) per host, and one enforced read-only HTTPS policy (port 443/rest, Git Smart HTTP GET `info/refs*` + POST `git-upload-pack`, pushes disabled, git binary only) per host with HTTPS repo access — github.com and gitea.c3d2.de. elbforge.org is SSH-only. `web_https` is scoped to non-git hosts (google.com, api.github.com) — no git host is allowed through it. Reads are allowed over HTTPS; pushes go over SSH.
- `git.config` (`/home/pi/.gitconfig`) — `pi <pi@marenz.ee>`.
- `settings.json` — `defaultProvider: rechenknecht`, `defaultModel: Dory2.0-4B-BF16`.
- `APPEND_SYSTEM.md` — baked as `/home/pi/.pi/agent/APPEND_SYSTEM.md`, appending to pi's default prompt.

## Rebuild / delete

- Rebuild: `docker build -t openshell-config .` — workspace unaffected, host path reused.
- Delete: `./delete-openshell-container.sh <sandbox-name>` — removes the sandbox and any same-named running container; the host workspace (and key) is retained.

## Tests

See `ADRs/adr-004-failure-mode-tests.md` for what must be tested (and where it lives).

Both suites follow the same contract: one line per check (`ok   -`/`not ok -`), a final `# N passed, M failed` summary, and exit codes 0 (all pass), 1 (at least one failure).

- `uv run python tests/test_configs.py` — offline static validation of the repo config; the strict YAML schema checks run unconditionally (PyYAML comes from the uv environment, so no check is silently skipped).
- `bash tests/run_tests.sh` — drives the real setup scripts with stubbed `docker`/`openshell` (and a failing `ssh-keygen` where needed).

## References

Decision records: `ADRs/`.
