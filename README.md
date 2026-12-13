# openshell-config

Runtime image + OpenShell sandbox config for the Rechenknecht inference API.

- Image (immutable): toolchain + non-secret config baked here — `models.json`, `settings.json`, `ssh.config`, `git.config`, `APPEND_SYSTEM.md`. Never workspace files or key material (ADR-001/002/003).
- Workspace (`/work`): host-backed, bind-mounted at creation, survives rebuilds (ADR-001).
- SSH key (ADR-002): RSA-4096, generated once at creation, lives as `/work/id_rsa`, never baked in.
- `policy.yaml` / `provider-rechenknecht.yaml`: repo-level, used at creation, never baked.

## Quick start

1. `./create-openshell-container.sh <name>` — builds the image, provisions the host workspace, creates the sandbox (detached) and generates the key. Prints the public key; sandbox stays running (attach: `openshell sandbox exec <name> -- <command>`).
2. Register the printed public key at the remote (e.g. GitHub: https://github.com/settings/keys) — the one human step.
3. Push from `/work`: `ssh git@github.com 'git push origin master'` — no `-i` needed.

## Baked config — edit repo files, rebuild (ADR-003)

- `ssh.config` — github.com → `/work/id_rsa`, `IdentitiesOnly yes`, accept-new.
- `git.config` — `pi <pi@marenz.ee>`.
- `settings.json` — `rechenknecht` / `Inkling-2-Mini-UD-Q2_K_XL`.
- `APPEND_SYSTEM.md` — `/home/pi/.pi/agent/`, appends to pi's prompt. To replace the prompt, COPY it to `SYSTEM.md` instead. A trusted `.pi/APPEND_SYSTEM.md` in the working dir wins over the baked file (not combined).

## Lifecycle

- Rebuild: `docker build -t openshell-config .` — workspace untouched.
- Delete: `./delete-openshell-container.sh <name>` — removes sandbox and same-named container; workspace + key retained.

## References

ADR-001 (host workspace) · ADR-002 (runtime key) · ADR-003 (baked config) — `ADRs/`.
