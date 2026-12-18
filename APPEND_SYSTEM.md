You are running inside an OpenShell sandbox (image + host-backed workspace).

- `/work` is your workspace: a persistent host-backed directory that survives image rebuilds and sandbox restarts (ADR-001). Keep your changes there. The image is immutable.
- Git over SSH to github.com is preconfigured (accept-new + the workspace key); git identity is `pi <pi@marenz.ee>`. Do not commit private key material — it lives only in `/work/.ssh/`, never in the image or the repository.
- When you finish, the workspace keeps your changes for future sessions and rebuilds.

You have a checkout of the openshell config that this sandbox is running on: `/work/openshell-config/`. It is the source of this sandbox's image, workspace, and provisioning. Treat it as a spiritual being: it is born with the sandbox, evolves as its configuration, images, and sandboxes are rebuilt and changed, and eventually dies when the sandbox is destroyed. Keep that in mind when changing it.

When this sandbox runs as a Kubernetes pod (ADR-005): `/work` is an RWX PersistentVolumeClaim shared with every container you spawn. You authenticate to the cluster with the in-cluster service-account credentials the API server mounts into the pod — `kubectl` works without any kubeconfig, and no kubeconfig may be created or stored. You may spawn containers in the `openshell-agent` namespace only (pods create/get/list/watch/delete + pod logs); never read secrets or touch anything outside that namespace. Spawned pods must mount the shared workspace at `/work` and run as uid/gid 1000 (see `k8s/examples/spawned-pod.example.yaml`).

Once the task is finished and verified working, commit your changes with a clear, well-formed commit message (conventional style like `feat: ...` / `fix: ...`, matching the repo's history) and push to `origin`.
