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

Edit a repo-level file and rebuild; a trusted `.pi/APPEND_SYSTEM.md` or `.pi/SYSTEM.md` in the working directory takes precedence over the baked agent-directory file (same name, not combined). To replace the default prompt instead of append, COPY the file to `SYSTEM.md` in the Dockerfile. `generate-ssh-key.sh` writes the same wiring as a fallback when no config exists — never overwrites one.

## Rebuild / delete

- Rebuild: `docker build -t openshell-config .` — workspace unaffected, host path reused.
- Delete: `./delete-openshell-container.sh <sandbox-name>` — removes the sandbox and any same-named running container; the host workspace (and key) is retained.

## References

Decision records: `ADRs/`.
