# ADR: Persist the workspace context on the host via a named volume

**Status:** Proposed

**Decision:**
The OpenShell workspace context (the user's project files provided to a sandbox) is persisted on the **host filesystem** behind a named volume (or a bind mount) that is declared at sandbox *creation* time. The runtime image is rebuilt from an immutable `Dockerfile` that contains only configuration — specifically the immutable model definitions (`rechenknecht-models.json`) — and **never** the user's workspace. As a result, rebuilding the image does not affect, reset, or lose the persisted context.

**Context:**
When an operator rebuilds the OpenShell runtime image from the `Dockerfile`, any state baked into the image is regenerated from the build. The workspace is the most important mutable state for the user; it must survive image rebuilds and container restarts. The prior configuration did not make the persistence boundary explicit, so workspace data could be accidentally included in the image (e.g., via a `COPY` of a workspace directory), causing exactly the reported problem: rebuilding the image loses the entire context. The configuration cleanup already removed mutable workspace material from the `Dockerfile`, but the boundary is now codified into an architectural record so it cannot be re-introduced by a future change.

**Options Considered:**

1. **Bake the context into the image with a `COPY` of the workspace.** Rejected. The workspace is mutable and user-owned; rebuilding the `Dockerfile` wipes it. This also makes the image host-dependent and non-portable.
2. **Persist the context on the host behind a named volume, declared at sandbox creation.** Chosen. The context lives on the host backend store and the container accesses it as a volume. Because the host retains the directory, the context survives image rebuilds. The `Dockerfile` contains no workspace path, so `docker build` is a pure function of the immutable config only.
3. **Persist the context behind a bind mount (direct host path -> container).** Considered and aligned with OpenShell's typical writable-context model. Suitable for known host paths, but a named volume is preferred for reusable contexts because it decouples the sandbox definition from a concrete host directory.
4. **Serialise or snapshot the context into the image.** Rejected. Same loss-on-rebuild problem as option 1.

**Consequences:**

*Positive*
- Rebuilding the image (or rolling it out to new sandbox instances) never loses or resets the user's workspace.
- The runtime image stays small, reproducible, and portable; only immutable configuration is baked in.
- The image never contains user data, improving least privilege.

*Negative / Trade-offs*
- The workspace must be declared as a volume when each sandbox is created (via the OpenShell `sandbox create` options); it is not supplied automatically by the image alone. The operator/automation must wire the named volume (or bind mount) into the sandbox definition.
- Creation fails fast if the context directory is missing or mis-specified — a clear error rather than silent data loss.
- If the host filesystem itself is wiped, the context is lost too; that is a host-level concern distinct from an image rebuild.

**How to Apply / Verify**

*1. Set up a persistent workspace on the host (outside the image).* Before creating any sandbox, create a context directory on the host that will hold the workspace. It must live outside the runtime image — the `Dockerfile` contains only the immutable `rechenknecht-models.json`, so there is no workspace path in it. Example host location: `<host>/openshell-context/<sandbox-name>/`. The directory is created once and is the only place the workspace lives; the OpenShell backend persists it under the named volume below.

*2. Declare the workspace as a named volume at sandbox creation.* When you create the sandbox, wire the host context directory in as a named volume via the OpenShell `sandbox create` options. A named volume is preferred because it is reusable and survives image rebuilds; a bind mount is acceptable when a specific, fixed host path is intended. Do not bake the workspace into the image or the build path — the image by design carries no workspace.

*3. Verify the workspace is present and writable inside the container.* After the sandbox is running, confirm the workspace directory exists and is writable from inside the container. Creation should fail fast if the host directory is missing or mis-specified.

*4. Verify the context survives a rebuild.* Rebuild the runtime image (`docker build -t openshell-config .`). Because the workspace lives on the host and is not part of the image, it is completely unaffected by the rebuild. Re-create the sandbox; the named volume is re-used and the workspace is restored from the host intact.

- Reference this ADR to prevent workspace data from ever being baked into the image again.
