# ADR-004: What should be tested — the failure contract

**Status:** Accepted

**Decision:** the repository's behavior contract is tested, not just the happy path. `tests/test_configs.py` validates the config offline; `tests/run_tests.sh` drives the real `create-openshell-container.sh`, `delete-openshell-container.sh` and `generate-ssh-key.sh` with stubbed `docker`/`openshell` binaries (plus a failing `ssh-keygen` where needed). Every run lives under `mktemp -d` with cleanup on exit; no test builds an image or touches the network. CI runs the same suite in `.github/workflows/tests.yml` and adds a smoke build of the runtime image.

**What should be tested:**
- **Static config validation** — `rechenknecht-models.json` and `settings.json` parse; `defaultProvider`/`defaultModel` exist and match the provider id and the baked image; model ids are unique; entries carry sane `contextWindow`/`maxTokens`; the provider references `$OPENAI_API_KEY`. The Dockerfile bakes only non-secret config (never key material, never the `policy.yaml`/`provider-rechenknecht.yaml` files), runs non-root (`USER 1000:1000`) and `.gitignore` ignores key material. `ssh.config`/`git.config`/`APPEND_SYSTEM.md` contain the expected wiring. Strict YAML schema checks (version/process/filesystem/network policies and provider schema) run unconditionally via the repo's committed uv project (`uv sync` + `uv run python tests/test_configs.py`); PyYAML is a hard requirement — the suite fails loudly instead of silently skipping.
- **Script failure contract** — every "should go wrong" path, asserted against the real scripts: invalid sandbox names rejected (exit 2) before docker/openshell run; create aborts on build failure / `openshell sandbox create` failure / SSH-key backend failure (never reaching openshell after a build failure, never printing a public key on failure); delete tolerates a failing `docker rm -f` (best-effort) but not a failing `openshell sandbox delete`, and works with docker absent entirely; `generate-ssh-key` is idempotent, derives a missing public key, never overwrites an existing SSH config and refuses an uncreatable workspace; `create` refuses an uncreatable workspace root. The broken path is asserted to appear in the error output — not the exact wording of a platform-specific message.
- **The happy path** — create binds the host workspace read-write at `/work` with `--detach --no-tty`, and provisioning yields an RSA-4096 key with 700/400/644 permissions, a relative symlink and the expected SSH config. Configuration must be verified as well-formed, not just happy.

**Why:** the dangerous failure modes are silent ones — a key leaking into the image, a workspace landing outside the root, a script aborting at the wrong step — that a happy-path-only suite would never catch. Testing the real scripts (not copies) makes the assertions match the shipped behavior.

**Apply / verify:**
1. Run the suite: `uv run python tests/test_configs.py`, then `bash tests/run_tests.sh`. No image builds; `uv run` syncs the committed uv project (needs PyPI, see `pypi_https` in `policy.yaml`).
2. Every new failure mode introduced by a script or config change needs a test — a failure mode without a test is an untested guarantee.
3. The suite never builds an image, never touches the network and never leaves key material behind; it is the safety net for the ADR-001/002/003 invariants.
