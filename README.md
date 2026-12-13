# openshell-config

Runtime image + OpenShell sandbox configuration for the Rechenknecht inference API.

## Mental model

- **Image (immutable):** the Dockerfile copies only non-secret runtime config — `rechenknecht-models.json` (as `models.json`), `settings.json`, `ssh.config`, `git.config`, and `APPEND_SYSTEM.md` — plus the base toolchain. Never workspace files or key material (ADR-001, ADR-002, ADR-003).
- **Workspace (`/work`):** a host-backed directory declared at sandbox creation; survives image rebuilds and restarts (ADR-001).
- **RSA-4096 SSH key:** generated once at sandbox creation, never baked into the image, exposed as `/work/id_rsa` (ADR-002).
- The policy (`policy.yaml`) and provider profile (`provider-rechenknecht.yaml`) are repo-level config, deliberately not copied into the image.

## Quick start

Starting the openshell performs **all** steps automatically — build the image, provision the persistent host workspace, create the sandbox and generate the RSA-4096 key. No manual steps are required before the sandbox is usable:

1. `./create-openshell-container.sh <sandbox-name>` — builds the image, provisions `$HOME/openshell-context/<sandbox-name>`, creates the sandbox (detached — no interactive session is opened) and generates the key in `/work`. The script then **prints the public key** for manual registration on the remote. The sandbox is left running in the background; attach with `openshell sandbox exec <sandbox-name> -- <command>` when you want to use it.
2. Copy the printed public key into the remote's SSH-keys settings (e.g. GitHub: https://github.com/settings/keys) — the one human step (no token is used or stored).
3. Push from `/work`:
   `ssh git@github.com 'git push origin master'` — no `-i` needed: `/home/pi/.ssh/config` points github.com at the workspace key.

## Automatic key wiring

These are baked into the image as `/home/pi/.ssh/config` and `/home/pi/.gitconfig`, so every fresh instance carries them on every boot:

- `ssh.config` — github.com → `/work/id_rsa`, `IdentitiesOnly yes`, `StrictHostKeyChecking accept-new`.
- `git.config` — `pi <pi@marenz.ee>` for every commit/push.

No `known_hosts` is baked into the image. The first SSH connection to github.com is trust-on-first-use: the server host key is accepted and recorded in `~/.ssh/known_hosts` on first connect, and all later connections are verified against it (a host key change would fail the connection).

`generate-ssh-key.sh` (run during provisioning, or manually) points github.com at the workspace key when no config exists — inside a sandbox it writes the sandbox config (`/work/id_rsa`); from the host it writes the host config pointing at the host workspace path. It never overwrites an existing config.

Private-key material is pinned to the host workspace via a relative symlink and never enters the image or the git repository (see `.gitignore`, ADR-002).

## Default model

`settings.json` bakes the startup model for pi: `defaultProvider: rechenknecht`,
`defaultModel: Inkling-2-Mini-UD-Q2_K_XL`. Edit the repo-level file and rebuild — it applies on the next boot (ADR-003).

## Adding a system prompt

Pi reads `APPEND_SYSTEM.md` from its agent directory (`/home/pi/.pi/agent/`)
and appends it to the default system prompt. This repo bakes one into the
image (see the Dockerfile) so every fresh instance carries the same
sandbox-context prompt out of the box (ADR-003).

- **Edit it:** change `APPEND_SYSTEM.md` in this repo (non-secret, repo-level
  config, same pattern as `models.json` / `ssh.config` / `git.config`), then
  rebuild the image/sandbox — the change applies on the next boot.
- **Runtime escape hatch:** hand-edit `/home/pi/.pi/agent/APPEND_SYSTEM.md` in
  a running sandbox (or remove it); `/reload` or the next session picks it up.
- **Replace instead of append:** the agent directory also reads `SYSTEM.md`,
  which replaces Pi's default system prompt entirely. Edit the Dockerfile to
  COPY `APPEND_SYSTEM.md` to `SYSTEM.md` instead (rebuild) if you want this behavior.
- **Project-level override:** a trusted `.pi/APPEND_SYSTEM.md` or
  `.pi/SYSTEM.md` in the working directory takes precedence over the baked
  agent-directory file (same name; files are not combined). See
  [Configuration](https://github.com/earendil-works/pi/blob/main/docs/configuration.md)
  for the full file layout.

## Rebuild / restart

`docker build -t openshell-config .` — the workspace is unaffected: it is not part of the image, and the host path is reused (bind-mounted) at the next sandbox creation.

## Deleting a sandbox

`./delete-openshell-container.sh <sandbox-name>` — removes the sandbox and any running container with the same name. The persistent host workspace (and its SSH key) remains intact for reuse.

## References

- ADR-001: workspace lives on the host, never in the image.
- ADR-002: SSH key generated once at runtime in `/work`, never in the image.
- ADR-003: non-secret runtime config is baked into the image, never workspace files.
- `ADRs/` — the canonical decision records.
