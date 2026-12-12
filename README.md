# openshell-config

Runtime image + OpenShell sandbox configuration for the Rechenknecht inference API.

## Mental model

- **Image (immutable):** the Dockerfile copies only `rechenknecht-models.json` — never workspace files.
- **Workspace (`/work`):** a host-backed directory declared at sandbox creation; survives image rebuilds and restarts (ADR-001).
- **RSA-4096 SSH key:** generated once at sandbox creation, never baked into the image, exposed as `/work/id_rsa` (ADR-002).
- The policy (`policy.yaml`) and provider profile (`provider-rechenknecht.yaml`) are repo-level config, deliberately not copied into the image.

## Quick start

Starting the openshell performs **all** steps automatically — build the image, provision the persistent host workspace, create the sandbox and generate the RSA-4096 key. No manual steps are required before the sandbox is usable:

1. `./create-openshell-container.sh <sandbox-name>` — builds the image, provisions `$HOME/openshell-context/<sandbox-name>`, creates the sandbox and generates the key in `/work`.
2. Register the public key printed by the script on the remote (e.g. GitHub) — the one human step, since the key cannot be registered by hand automatically.
3. Push from `/work`:
   `ssh -i /work/id_rsa git@github.com 'git push origin master'`

## Rebuild / restart

`docker build -t openshell-config .` — the workspace is unaffected: it is not part of the image, and the host path is reused (bind-mounted) at the next sandbox creation.

## Deleting a sandbox

`./delete-openshell-container.sh <sandbox-name>`

## References

- ADR-001: workspace lives on the host, never in the image.
- ADR-002: SSH key generated once at runtime in `/work`, never in the image.
- `ADRs/` — the canonical decision records.
