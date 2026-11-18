# ADR-002: Generate the SSH key once at runtime in the container and expose it via a symlink in /work; never bake the key into the image

**Status:** Proposed

**Decision:**
The OpenShell sandbox is pushed to the remote over SSH. The private SSH key is **not baked into the container image** — the image remains immutable and contains only configuration (`rechenknecht-models.json`). Instead, the key is generated **once at runtime inside the running container** by a small script (`generate-ssh-key.sh`), and the resulting key pair is exposed in the workspace at `/work` via a symlink. The key is then used for the push. Because `/work` is the persistent host-backed workspace (declared as a named volume per ADR-001), the generated key lives in `/work` and persists across container rebuilds and restarts — it does not need to be regenerated or re-provisioned on every restart.

**Context:**
We need to push commits to the upstream repository over SSH across container restarts. The repository is pushed from the host (`~/openshell-config`), but the sandbox container is rebuilt and restarted frequently. If the SSH private key were stored anywhere in the image or its layers (e.g., via a `COPY` in the `Dockerfile`), any process running the container — or anyone reading the image — could read the key, and every rebuilt image would contain it. The requirement is that the key must not be in the image.

**Options Considered:**

1. **COPY the SSH private key into the image.** Rejected. The image is the immutable artifact; storing a private key inside it means any process running the container can obtain it. It also couples the image to one host's key, breaks portability, and violates the requirement that the key never be stored in the image.
2. **Generate the key at runtime inside the container via a script.** Chosen. The `Dockerfile` stays clean (only immutable config). A script runs once when the sandbox is provisioned inside the running container to generate an elliptic-curve key (ed25519) into `/work` and create a symlink to the private key in `/work`. The key is then used for pushes.
3. **Store the key on the host only and push from the host agent.** Considered, but does not give the sandbox its own key available from within `/work`, which is what the sandbox workflow needs.
4. **Use a hardcoded credential / HTTPS.** Rejected; the workflow must use SSH with a generated key.

**Consequences:**

*Positive*
- The image contains no key material and remains small, portable, and clean.
- The key is generated once; from then on it persists in the persistent `/work` (host-backed named volume), so pushes work across container rebuilds and restarts without regeneration.
- The sandbox can push from within `/work` using the generated key.
- The key pair (private + derived public) stays together in `/work`; the public key is read to upload, the private key authenticates the push.
- The public key is never stored in the image; only the private key material is generated at runtime and used for the push.

*Negative / Trade-offs*
- The key is generated when the container is first set up; the script must be run once inside the running container (documented in the README). The user runs `generate-ssh-key.sh` once when provisioning the sandbox.
- The generated key lives in the writable `/work` workspace; it is accessible to whoever has access to the workspace/container. This is acceptable because the workspace is user-owned and the key is never transmitted through the image.
- The script must be run before the first push; the procedure is documented in the README.

**Implementation:**
- Add `generate-ssh-key.sh`: when executed inside the running container, it ensures `/work` exists, checks whether a key already exists (so it can be run once and reused), otherwise generates an ed25519 key at `/work/.ssh/id_ed25519`, and creates a symlink in `/work` (e.g. `/work/id_ed25519` → `/work/.ssh/id_ed25519`) so the private key is conveniently reachable from `/work`. The script is not part of the image build; it runs after the sandbox is up.
- Document the procedure in the README: after the sandbox is created, run the script once inside the container to generate the key and create the symlink in `/work`, then push using the key from `/work`.
- Verify: confirm the `Dockerfile` has no key `COPY` and only carries `rechenknecht-models.json`. Confirm the generated key is present in `/work` with a symlink. Confirm a push succeeds using the `/work` key and that the key remains after a rebuild/restart (because `/work` persists on the host).

**References:**
- ADR-001: `/work` is the persistent host-backed workspace (named volume), which is why the generated key survives restarts.
- `generate-ssh-key.sh`: the runtime script that generates the elliptic-curve key and the `/work` symlink.
