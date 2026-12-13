# ADR-003: Non-secret runtime config is baked into the image

**Status:** Accepted

**Decision:** the image carries non-secret runtime configuration baked from this repository under `/home/pi` — `rechenknecht-models.json` (as `models.json`), `settings.json`, `ssh.config` (as `.ssh/config`), `git.config`, and `APPEND_SYSTEM.md`. The image contains no workspace files, no key material, and no policy/provider files (`policy.yaml`, `provider-rechenknecht.yaml`), which are repo-level config used at sandbox creation.

**Why:** a fresh sandbox created from this image should behave identically out of the box — same models, startup model, git identity, SSH pointer, and system prompt — without any manual setup. Config baked into the repo and re-copied on each build keeps the image immutable and rebuild-safe; only non-secret, environment-independent files may live there. Workspace files never enter the image (ADR-001) and key material never enters the image (ADR-002).

**Apply / verify:**
1. Edit the repo-level file (e.g. `APPEND_SYSTEM.md`, `settings.json`) — never the baked `/home/pi` copy.
2. Rebuild the image (`docker build -t openshell-config .`).
3. The change applies on the next boot — existing sandboxes keep running with their current config until rebuilt or restarted.
