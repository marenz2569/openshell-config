# ADR-001: Workspace context lives on the host, never in the image

**Status:** Accepted

**Decision:** the workspace (`/work`) is stored on the host — a directory declared at sandbox *creation* time (bind mount of a host path; an OpenShell named volume is an equivalent option). The runtime image contains only immutable configuration (`rechenknecht-models.json`) and never workspace files.

**Why:** rebuilding the image regenerates anything inside it; user workspace data must not live there. The Dockerfile therefore contains no workspace path.

**Apply / verify:**
1. Create the host directory outside the image (e.g. `$HOME/openshell-context/<sandbox-name>`).
2. Create the sandbox and wire the directory in (`create-openshell-container.sh <name>`).
3. Verify `/work` exists and is writable inside the running sandbox.
4. Rebuild the image — the workspace is unaffected; recreate the sandbox from the same host path.
