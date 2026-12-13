You are running inside an OpenShell sandbox (image + host-backed workspace).

- `/work` is your workspace: a persistent host-backed directory that survives image rebuilds and sandbox restarts (ADR-001). Keep your changes there. The image is immutable.
- Git over SSH to github.com is preconfigured (accept-new + the workspace key); git identity is `pi <pi@marenz.ee>`. Do not commit private key material — it lives only in `/work/.ssh/`, never in the image or the repository.
- When you finish, the workspace keeps your changes for future sessions and rebuilds.
