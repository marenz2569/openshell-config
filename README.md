# openshell-config

Runtime image + OpenShell sandbox configuration for the Rechenknecht inference API.

## Mental model

- **Image (immutable):** the Dockerfile copies only `rechenknecht-models.json` — never workspace files.
- **Workspace (`/work`):** a host-backed directory declared at sandbox creation; survives image rebuilds and restarts (ADR-001).
- **RSA-4096 SSH key:** generated once at runtime inside the container, never baked into the image, exposed as `/work/id_rsa` (ADR-002).
- The policy (`policy.yaml`) and provider profile (`provider-rechenknecht.yaml`) are repo-level config, deliberately not copied into the image.

## Quick start

1. Build and create the sandbox:
   `./create-openshell-container.sh <sandbox-name>`
2. Generate the key once: `WORK=/work bash generate-ssh-key.sh` (from the host, or inside the sandbox)
3. Register the public key printed by the script on the remote (e.g. GitHub).
4. Push from `/work`:
   `ssh -i /work/id_rsa git@github.com 'git push origin master'`

## Rebuild / restart

`docker build -t openshell-config .` — the workspace is unaffected: it is not part of the image, and the host path is reused (bind-mounted) at the next sandbox creation.

## Deleting a sandbox

`./delete-openshell-container.sh <sandbox-name>`

## References

- ADR-001: workspace lives on the host, never in the image.
- ADR-002: SSH key generated once at runtime in `/work`, never in the image.
- `ADRs/` — the canonical decision records.
