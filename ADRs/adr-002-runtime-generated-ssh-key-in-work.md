# ADR-002: SSH key generated once at runtime in `/work`; never in the image

**Status:** Accepted

**Decision:** the push key is generated once inside the running container (`generate-ssh-key.sh`, ed25519) and stored at `/work/.ssh/id_ed25519`, exposed as `/work/id_ed25519`. The image contains no key material. Because `/work` is the host-backed workspace (ADR-001), the key survives rebuilds and restarts and does not need regeneration.

**Why:** a key baked into the image would be readable by every process in every container and would break the image's immutability.

**Apply / verify:**
1. Start the sandbox; run `WORK=/work bash generate-ssh-key.sh` once.
2. Register the printed public key on the remote.
3. Push from `/work`: `ssh -i /work/id_ed25519 git@github.com 'git push origin master'`.
4. After a rebuild or restart, the key and symlink are still present in `/work`.
