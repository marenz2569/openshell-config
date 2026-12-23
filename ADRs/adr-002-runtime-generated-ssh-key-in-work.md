# ADR-002: SSH key generated once at runtime in `/work`; never in the image

**Status:** Accepted

**Decision:** the push key is generated once at sandbox creation (`generate-ssh-key.sh`, RSA 4096) and stored at `/work/.ssh/id_rsa`, exposed as `/work/id_rsa`. The image contains no key material. Because `/work` is the host-backed workspace (ADR-001), the key survives rebuilds and restarts and does not need regeneration.

**Why:** a key baked into the image would be readable by every process in every container and would break the image's immutability.

**Apply / verify:**
1. Start the sandbox with `./create-openshell-container.sh <name>` — the key is generated automatically (`generate-ssh-key.sh`, idempotent, in the host workspace bound at `/work`).
2. Register the printed public key on the remote.
3. Push from `/work` — the baked `.ssh/config` (copied into the image at build time) points ssh at the workspace key, so no `-i` is needed: `ssh git@github.com 'git push origin master'`.
4. After a rebuild or restart, the key and symlink are still present in `/work`.
