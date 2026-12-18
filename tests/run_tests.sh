#!/usr/bin/env bash
#
# run_tests.sh — failure-mode ("should go wrong") tests for the openshell-config
# setup scripts.
#
# The repository's contract is that it fails safe and loud:
#   - create/delete reject an invalid sandbox name BEFORE touching docker,
#     openshell or any workspace path (exit 2),
#   - create aborts if the image build fails and never reaches openshell,
#   - create aborts if `openshell sandbox create` fails,
#   - create aborts if the SSH-key backend fails (and never prints a public key),
#   - delete tolerates a failing `docker rm -f` (best-effort) but not a failing
#     `openshell sandbox delete`,
#   - generate-ssh-key provisions a 4096-bit RSA key with strict permissions,
#     is idempotent, repairs a missing public key, never overwrites an existing
#     SSH config and refuses a workspace that cannot be created,
#   - the Kubernetes scripts (ADR-005) reject invalid names, namespaces and
#     storage classes before anything touches the cluster, abort when the
#     credential secret is missing, abort on apply failures before the key step,
#     and on delete remove only the sandbox pod — never the RWX PVC, namespace,
#     RBAC or quota.
#
# The real scripts are driven with stub `docker`/`openshell`/`kubectl` (and,
# where needed, a stub `ssh-keygen`) so nothing builds an image, touches the
# network, talks to a cluster or writes into a real workspace. Keys live under
# mktemp -d and are removed on exit.
#
# Usage:  bash tests/run_tests.sh
#
# Output contract (shared with tests/test_configs.py):
#   - each check prints one line: `ok   - <check>` / `not ok - <check>`
#     (`skip - <check>` when a check cannot run),
#   - the suite ends with `# N passed, M failed, K skipped`,
#   - exit codes: 0 — every check passed · 1 — at least one check failed ·
#     2 — some checks could not run (skipped).
#     Nothing is ever skipped today (no optional dependencies), so in practice
#     this suite exits 0 or 1.

set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CREATE="$ROOT/create-openshell-container.sh"
DELETE="$ROOT/delete-openshell-container.sh"
GENERATE="$ROOT/generate-ssh-key.sh"

TMP="$(mktemp -d /tmp/openshell-tests.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT
export HOME="$TMP/home"
export WORKSPACE_ROOT="$TMP/workspace-root"

passes=0
failures=0
skipped=0
failed_labels=()

ok()   { passes=$((passes + 1));   printf 'ok   - %s\n' "$1"; }
fail() { failures=$((failures + 1)); failed_labels+=("$1"); printf 'not ok - %s\n' "$1"; }
skip() { skipped=$((skipped + 1));   printf 'skip - %s\n' "$1"; }

# --- assertions ────────────────────────────────────────────────────────────

perms() { stat -c '%a' "$1" 2>/dev/null; }

assert_exit() { # label want actual
    local label="$1" want="$2" actual="$3"
    if [[ "$actual" == "$want" ]]; then ok "$label"; else fail "$label (got $actual, want $want)"; fi
}

assert_not_zero_exit() { # label actual
    local label="$1" actual="$2"
    if [[ "$actual" != "0" ]]; then ok "$label"; else fail "$label (got 0)"; fi
}

assert_perms() { # label file want
    local label="$1" file="$2" want="$3" actual
    actual="$(perms "$file")"
    if [[ "$actual" == "$want" ]]; then ok "$label"; else fail "$label (got $actual, want $want)"; fi
}

assert_contains() { # label haystack needle
    local label="$1" hay="$2" needle="$3"
    if [[ "$hay" == *"$needle"* ]]; then ok "$label"; else
        fail "$label (missing: $needle)"
        # Self-report the actual captured output on failure so the CI log shows
        # what the script really emitted instead of just a bare "missing".
        local n=0
        echo "    ---- actual captured output (first 4 lines) ----"
        while IFS= read -r line; do
            echo "      ${line:0:300}"
            n=$((n+1)); [[ $n -ge 4 ]] && break
        done <<< "$hay"
        echo "    ---- end actual captured output ----"
    fi
}

assert_not_contains() { # label haystack needle
    local label="$1" hay="$2" needle="$3"
    if [[ "$hay" != *"$needle"* ]]; then ok "$label"; else fail "$label (unexpected: $needle)"; fi
}

assert_absent() { # label path
    local label="$1" path="$2"
    if [[ ! -e "$path" ]]; then ok "$label"; else fail "$label (unexpected $path)"; fi
}

assert_file() { # label path
    local label="$1" path="$2"
    if [[ -f "$path" ]]; then ok "$label"; else fail "$label (missing file $path)"; fi
}

assert_order() { # label hay needle_before needle_after
    local label="$1" hay="$2" a="$3" b="$4"
    local ia ib
    ia="$(grep -bo -- "$a" <<< "$hay" | head -1 | cut -d: -f1)"
    ib="$(grep -bo -- "$b" <<< "$hay" | head -1 | cut -d: -f1)"
    if [[ -n "$ia" && -n "$ib" && "$ia" -lt "$ib" ]]; then ok "$label"; else fail "$label ($a must precede $b)"; fi
}

# --- stubs ────────────────────────────────────────────────────────----------

STUB="$TMP/bin"
mkdir -p "$STUB"
LOG_DOCKER="$TMP/log.docker"
LOG_OPENSHELL="$TMP/log.openshell"
LOG_KEY="$TMP/log.ssh-keygen"

cat > "$STUB/docker" <<EOF
#!/bin/bash
echo "docker \$*" >> "$LOG_DOCKER"
exit "\${DOCKER_STUB_EXIT:-0}"
EOF

cat > "$STUB/openshell" <<EOF
#!/bin/bash
echo "openshell \$*" >> "$LOG_OPENSHELL"
exit "\${OPENSHELL_STUB_EXIT:-0}"
EOF

LOG_KUBECTL="$TMP/log.kubectl"
cat > "$STUB/kubectl" <<EOF
#!/bin/bash
echo "kubectl \$*" >> "$LOG_KUBECTL"
if [[ -n "\${KUBECTL_FAIL_ON:-}" && "\$*" == *"\${KUBECTL_FAIL_ON:-}"* ]]; then
  echo "kubectl stub: simulated failure on: \$*" >&2
  exit 1
fi
if [[ "\${KUBECTL_STUB_EXIT:-0}" != "0" ]]; then exit "\${KUBECTL_STUB_EXIT:-0}"; fi
# The SSH-key step pipes generate-ssh-key.sh into the sandbox pod; pretend the
# key lands on the PVC and print a stub public key so the create script prints it.
if [[ "\$*" == *"bash -s"* ]]; then
  echo "==> Generating RSA-4096 SSH key — run once"
  echo "==> Public key (register this with the remote before pushing):"
  echo "ssh-rsa AAAAstubkey openshell-tests"
fi
EOF

chmod +x "$STUB/docker" "$STUB/openshell" "$STUB/kubectl"

STUB_NO_KUBE="$TMP/bin-nokubectl"
mkdir -p "$STUB_NO_KUBE"

STUB_KEY_FAIL="$TMP/bin-keyfail"
mkdir -p "$STUB_KEY_FAIL"
cat > "$STUB_KEY_FAIL/ssh-keygen" <<EOF
#!/bin/bash
echo "ssh-keygen stub \$*" >> "$LOG_KEY"
exit 1
EOF
chmod +x "$STUB_KEY_FAIL/ssh-keygen"

HAPPY_PATH="$STUB:/usr/bin:/bin"
KEY_FAIL_PATH="$STUB_KEY_FAIL:$STUB:/usr/bin:/bin"

reset_logs() { rm -f "$LOG_DOCKER" "$LOG_OPENSHELL" "$LOG_KEY" "$LOG_KUBECTL"; }

fresh_workspace_root() {
    rm -rf "$WORKSPACE_ROOT"
    mkdir -p "$WORKSPACE_ROOT"
}

write_key_pub_bits() { # path -> prints RSA key size in bits, or NOT-SSH-RSA
    ssh-keygen -l -f "$1" 2>/dev/null | awk '$NF == "(RSA)" {print $1}'
}

# Staging dirs ────────────────────────────────────────────────────────────────
# Homes/workspaces are created per test so runs are order-independent.

# ─────────────────────────────────────────────────────────────────────────────
# create-openshell-container.sh
# ─────────────────────────────────────────────────────────────────────────────

reset_logs
mkdir -p "$HOME"

echo "== create: invalid sandbox name is rejected before anything runs =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" bash "$CREATE" "bad/name" 2>&1)"
code=$?
assert_exit "invalid arg name exits 2" "2" "$code"
assert_contains "invalid arg name: error message names the name" "$out" "invalid sandbox name 'bad/name'"
assert_absent "docker never ran" "$LOG_DOCKER"
assert_absent "openshell never ran" "$LOG_OPENSHELL"

reset_logs
echo "== create: invalid SANDBOX_NAME env var is rejected before anything runs =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" SANDBOX_NAME='bad;name' bash "$CREATE" 2>&1)"
code=$?
assert_exit "invalid env var name exits 2" "2" "$code"
assert_contains "invalid env var name error names the name" "$out" "invalid sandbox name 'bad;name'"
assert_absent "docker never ran (env var)" "$LOG_DOCKER"
assert_absent "openshell never ran (env var)" "$LOG_OPENSHELL"

reset_logs
fresh_workspace_root
mkdir -p "$HOME"
echo "== create: docker build failure aborts before openshell runs =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" WORKSPACE_ROOT="$WORKSPACE_ROOT" DOCKER_STUB_EXIT=1 bash "$CREATE" test-build-fail 2>&1)"
code=$?
assert_not_zero_exit "docker build failure aborts the create" "$code"
assert_contains "docker image-build failure message present" "$out" "Building runtime image"
assert_absent "openshell never ran after docker failure" "$LOG_OPENSHELL"

reset_logs
fresh_workspace_root
mkdir -p "$HOME"
echo "== create: openshell create failure aborts the script =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" WORKSPACE_ROOT="$WORKSPACE_ROOT" OPENSHELL_STUB_EXIT=1 bash "$CREATE" test-create-fail 2>&1)"
code=$?
assert_not_zero_exit "openshell failure aborts the create" "$code"
assert_contains "docker ran (image build step reached)" "$(cat "$LOG_DOCKER" 2>/dev/null)" "docker build"
assert_contains "openshell ran (sandbox creation attempted)" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" "sandbox create"
assert_contains "openshell was called with the sandbox name" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" "--name test-create-fail"
assert_absent "ssh key never generated (openshell failed first)" "$WORKSPACE_ROOT/test-create-fail/.ssh"

reset_logs
fresh_workspace_root
mkdir -p "$HOME"
echo "== create: SSH key backend failure aborts the script and never prints a pub key =="
out="$(env -i PATH="$KEY_FAIL_PATH" HOME="$HOME" WORKSPACE_ROOT="$WORKSPACE_ROOT" bash "$CREATE" test-key-fail 2>&1)"
code=$?
assert_not_zero_exit "key backend failure aborts the create" "$code"
assert_contains "openshell ran" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" "sandbox create"
assert_absent "ssh key never written" "$WORKSPACE_ROOT/test-key-fail/.ssh/id_rsa"
assert_not_contains "no public key printed on failure" "$out" "==> Done"

reset_logs
echo "== create: refuses an uncreatable workspace root =="
ROOT_OUT="$TMP/not-a-root"
cat > "$ROOT_OUT" <<< "i am a regular file"
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" WORKSPACE_ROOT="$ROOT_OUT/sub" SANDBOX_NAME="test-root-fail" bash "$CREATE" 2>&1)"
code=$?
assert_not_zero_exit "workspace root that is a regular file is refused" "$code"
assert_contains "error names the broken path" "$out" "$ROOT_OUT/sub"
assert_absent "openshell never ran" "$LOG_OPENSHELL"

# Happy path ──────────────────────────────────────────────────────────────────
reset_logs
fresh_workspace_root
mkdir -p "$HOME"
echo "== create: happy path provisions a 4096-bit key and prints it =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" WORKSPACE_ROOT="$WORKSPACE_ROOT" bash "$CREATE" test-happy 2>&1)"
code=$?
assert_exit "happy path exits 0" "0" "$code"
assert_contains "docker built the configured image" "$(cat "$LOG_DOCKER" 2>/dev/null)" "docker build -t openshell-config"
assert_contains "openshell create called" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" "sandbox create"
assert_contains "openshell --detach --no-tty (never blocks)" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" "--detach --no-tty"
assert_contains "openshell --name test-happy" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" "--name test-happy"
assert_contains "openshell --from openshell-config" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" "--from openshell-config"
assert_contains "openshell --provider rechenknecht" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" "--provider rechenknecht"
assert_contains "openshell --restart-policy always" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" "--restart-policy always"
assert_contains "openshell --policy points at the repo policy" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" "--policy $ROOT/policy.yaml"
assert_contains "openshell --driver-config-json binds /work (read-write)" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" 'target":"/work","read_only":false'
assert_contains "openshell binds the host workspace" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" "$WORKSPACE_ROOT/test-happy"
WS="$WORKSPACE_ROOT/test-happy"
assert_file "key file exists" "$WS/.ssh/id_rsa"
assert_perms ".ssh directory is 700" "$WS/.ssh" "700"
assert_perms "private key is 400" "$WS/.ssh/id_rsa" "400"
assert_file "public key exists" "$WS/.ssh/id_rsa.pub"
assert_perms "public key is 644" "$WS/.ssh/id_rsa.pub" "644"
assert_contains "public key is ssh-rsa" "$(cat "$WS/.ssh/id_rsa.pub" 2>/dev/null)" "ssh-rsa"
bits="$(write_key_pub_bits "$WS/.ssh/id_rsa.pub" 2>/dev/null)"
assert_exit "key is RSA-4096" "4096" "$bits"
assert_contains "stdout prints the public key for registration" "$out" "ssh-rsa"
assert_contains "stdout prints the done message" "$out" "==> Done"
assert_contains "stdout prints the workspace path" "$out" "$WS"
assert_contains "ssh config written with the right IdentityFile" "$(cat "$HOME/.ssh/config" 2>/dev/null)" "IdentityFile $WS/id_rsa"
assert_contains "ssh config covers elbforge.org (create)" "$(cat "$HOME/.ssh/config" 2>/dev/null)" "Host elbforge.org"
assert_contains "ssh config grants accept-new" "$(cat "$HOME/.ssh/config" 2>/dev/null)" "StrictHostKeyChecking accept-new"
assert_perms "ssh config is 600" "$HOME/.ssh/config" "600"
if [[ -L "$WS/id_rsa" ]]; then ok "id_rsa symlink exists"; else fail "id_rsa symlink exists"; fi
target="$(readlink "$WS/id_rsa" 2>/dev/null)"
assert_exit "id_rsa symlink is relative" ".ssh/id_rsa" "$target"

# The repo tree must contain no key material (ADR: never in the image).
if find "$ROOT" -not -path '*/.git/*' \( -name 'id_rsa*' -o -name '.ssh' -o -name '*.pem' -o -name '*.key' -o -name '*.ppk' \) -print -quit 2>/dev/null | grep -q .; then
    fail "repo tree contains key material"
else
    ok "repo tree contains no key material"
fi

# ─────────────────────────────────────────────────────────────────────────────
# create-openshell-sandbox.sh (ADR-005 — Kubernetes path, stubbed cluster)
# ─────────────────────────────────────────────────────────────────────────────

SANDBOX_CREATE="$ROOT/create-openshell-sandbox.sh"
SANDBOX_DELETE="$ROOT/delete-openshell-sandbox.sh"

reset_logs
mkdir -p "$HOME"
echo "== k8s create: invalid sandbox name is rejected before anything touches the cluster =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" STORAGE_CLASS=test-rwx NO_IMAGE_BUILD=1 bash "$SANDBOX_CREATE" "Bad/Name" 2>&1)"
code=$?
assert_exit "k8s create invalid name exits 2" "2" "$code"
assert_contains "k8s create invalid name names the name" "$out" "invalid sandbox name 'Bad/Name'"
assert_absent "kubectl never ran (invalid name)" "$LOG_KUBECTL"

reset_logs
mkdir -p "$HOME"
echo "== k8s create: invalid namespace is rejected before anything touches the cluster =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" STORAGE_CLASS=test-rwx NO_IMAGE_BUILD=1 K8S_NAMESPACE='BAD;NS' bash "$SANDBOX_CREATE" test-ns-fail 2>&1)"
code=$?
assert_exit "k8s create invalid namespace exits 2" "2" "$code"
assert_contains "k8s create invalid namespace names the namespace" "$out" "invalid namespace 'BAD;NS'"
assert_absent "kubectl never ran (invalid namespace)" "$LOG_KUBECTL"

reset_logs
mkdir -p "$HOME"
echo "== k8s create: a missing RWX storage class aborts before kubectl runs =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" NO_IMAGE_BUILD=1 bash "$SANDBOX_CREATE" test-class-fail 2>&1)"
code=$?
assert_not_zero_exit "k8s create without STORAGE_CLASS aborts" "$code"
assert_contains "storage class error names STORAGE_CLASS" "$out" "STORAGE_CLASS must name an RWX-capable storage class"
assert_absent "kubectl never ran (missing storage class)" "$LOG_KUBECTL"

reset_logs
mkdir -p "$HOME"
echo "== k8s create: missing kubectl aborts before any cluster call =="
out="$(env -i PATH="$STUB_NO_KUBE:/usr/bin:/bin" HOME="$HOME" STORAGE_CLASS=test-rwx NO_IMAGE_BUILD=1 bash "$SANDBOX_CREATE" test-nokubectl 2>&1)"
code=$?
assert_not_zero_exit "k8s create without kubectl aborts" "$code"
assert_contains "missing kubectl error names kubectl" "$out" "kubectl must be installed"
assert_absent "no log written without kubectl" "$LOG_KUBECTL"

reset_logs
mkdir -p "$HOME"
echo "== k8s create: image build failure aborts before the cluster is touched =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" STORAGE_CLASS=test-rwx DOCKER_STUB_EXIT=1 bash "$SANDBOX_CREATE" test-k8s-build-fail 2>&1)"
code=$?
assert_not_zero_exit "k8s create aborts on docker build failure" "$code"
assert_contains "docker build attempted" "$(cat "$LOG_DOCKER" 2>/dev/null)" "docker build"
assert_absent "kubectl never ran after build failure" "$LOG_KUBECTL"

reset_logs
mkdir -p "$HOME"
echo "== k8s create: a missing credential secret aborts before provisioning runs =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" STORAGE_CLASS=test-rwx NO_IMAGE_BUILD=1 KUBECTL_FAIL_ON='get secret' bash "$SANDBOX_CREATE" test-secret-fail 2>&1)"
code=$?
assert_not_zero_exit "k8s create aborts on missing secret" "$code"
assert_contains "secret error names the secret" "$out" "rechenknecht-api-key"
assert_contains "namespace was applied before the secret check" "$(cat "$LOG_KUBECTL" 2>/dev/null)" "apply -f $ROOT/k8s/namespace.yaml"
assert_not_contains "RBAC never applied after missing secret" "$(cat "$LOG_KUBECTL" 2>/dev/null)" "k8s/role.yaml"
assert_not_contains "no exec after missing secret" "$(cat "$LOG_KUBECTL" 2>/dev/null)" "exec deploy/"

reset_logs
mkdir -p "$HOME"
echo "== k8s create: an RBAC apply failure aborts before the pod and key steps =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" STORAGE_CLASS=test-rwx NO_IMAGE_BUILD=1 KUBECTL_FAIL_ON='k8s/role.yaml' bash "$SANDBOX_CREATE" test-apply-fail 2>&1)"
code=$?
assert_not_zero_exit "k8s create aborts on apply failure" "$code"
assert_contains "secret check passed before the failed apply" "$(cat "$LOG_KUBECTL" 2>/dev/null)" "get secret rechenknecht-api-key"
assert_contains "failed apply names role.yaml" "$(cat "$LOG_KUBECTL" 2>/dev/null)" "apply -f $ROOT/k8s/role.yaml"
assert_not_contains "pvc never applied after RBAC failure" "$(cat "$LOG_KUBECTL" 2>/dev/null)" "apply -f -"
assert_not_contains "no exec after apply failure" "$(cat "$LOG_KUBECTL" 2>/dev/null)" "exec deploy/"

reset_logs
mkdir -p "$HOME"
echo "== k8s create: SSH key exec failure aborts before any public key is printed =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" STORAGE_CLASS=test-rwx NO_IMAGE_BUILD=1 KUBECTL_FAIL_ON='exec deploy' bash "$SANDBOX_CREATE" test-exec-fail 2>&1)"
code=$?
assert_not_zero_exit "k8s create aborts on key exec failure" "$code"
assert_contains "exec was attempted" "$(cat "$LOG_KUBECTL" 2>/dev/null)" "exec deploy/test-exec-fail"
assert_not_contains "no done message on key failure" "$out" "==> Done"

reset_logs
mkdir -p "$HOME"
echo "== k8s create: happy path applies in order and prints the public key =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" STORAGE_CLASS=test-rwx NO_IMAGE_BUILD=1 bash "$SANDBOX_CREATE" test-k8s-happy 2>&1)"
code=$?
assert_exit "k8s happy path exits 0" "0" "$code"
log="$(cat "$LOG_KUBECTL" 2>/dev/null)"
assert_contains "k8s happy applies its own namespace" "$log" "apply -f $ROOT/k8s/namespace.yaml"
assert_contains "k8s happy checks the credential secret" "$log" "get secret rechenknecht-api-key"
assert_order "namespace applied before the secret check" "$log" "k8s/namespace.yaml" "get secret"
assert_contains "k8s happy applies the service account" "$log" "apply -f $ROOT/k8s/serviceaccount.yaml"
assert_contains "k8s happy applies the Role" "$log" "apply -f $ROOT/k8s/role.yaml"
assert_contains "k8s happy applies the RoleBinding" "$log" "apply -f $ROOT/k8s/rolebinding.yaml"
assert_contains "k8s happy applies the rendered PVC manifest" "$log" "apply -f -"
assert_order "secret check precedes RBAC apply" "$log" "get secret" "apply -f $ROOT/k8s/role.yaml"
assert_contains "k8s happy applies the quota" "$log" "apply -f $ROOT/k8s/resourcequota.yaml"
assert_contains "k8s happy applies the sandbox pod" "$log" "apply -f -"
assert_order "pod apply precedes the key exec" "$log" "resourcequota.yaml" "exec deploy/test-k8s-happy"
assert_contains "key exec pipes generate-ssh-key.sh with WORK=/work" "$log" "exec deploy/test-k8s-happy"
assert_contains "key exec runs as WORK=/work on the PVC" "$log" "WORK=/work"
assert_contains "k8s happy prints the public key" "$out" "ssh-rsa"
assert_contains "k8s happy prints the done message" "$out" "==> Done"
assert_contains "k8s happy names the RWX storage class" "$out" "class test-rwx"
assert_contains "k8s happy names the namespace" "$out" "openshell-agent"

# ─────────────────────────────────────────────────────────────────────────────
# delete-openshell-sandbox.sh
# ─────────────────────────────────────────────────────────────────────────────

reset_logs
mkdir -p "$HOME"
echo "== k8s delete: invalid sandbox name is rejected before anything touches the cluster =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" bash "$SANDBOX_DELETE" "bad/NAME" 2>&1)"
code=$?
assert_exit "k8s delete invalid name exits 2" "2" "$code"
assert_contains "k8s delete invalid name names the name" "$out" "invalid sandbox name 'bad/NAME'"
assert_absent "kubectl never ran (invalid name)" "$LOG_KUBECTL"

reset_logs
mkdir -p "$HOME"
echo "== k8s delete: missing kubectl aborts before any cluster call =="
out="$(env -i PATH="$STUB_NO_KUBE:/usr/bin:/bin" HOME="$HOME" bash "$SANDBOX_DELETE" test-k8s-nodocker 2>&1)"
code=$?
assert_not_zero_exit "k8s delete without kubectl aborts" "$code"
assert_contains "k8s delete missing kubectl error names kubectl" "$out" "kubectl must be installed"
assert_absent "no log written without kubectl (delete)" "$LOG_KUBECTL"

reset_logs
mkdir -p "$HOME"
echo "== k8s delete: a failing delete aborts the script =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" KUBECTL_FAIL_ON='delete deployment' bash "$SANDBOX_DELETE" test-k8s-del-fail 2>&1)"
code=$?
assert_not_zero_exit "k8s delete aborts on cluster failure" "$code"
assert_contains "delete was attempted" "$(cat "$LOG_KUBECTL" 2>/dev/null)" "delete deployment test-k8s-del-fail"
assert_not_contains "no done message on delete failure" "$out" "==> Done"

reset_logs
mkdir -p "$HOME"
echo "== k8s delete: removes only the sandbox pod, never the persistent workspace =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" bash "$SANDBOX_DELETE" test-k8s-happy-del 2>&1)"
code=$?
assert_exit "k8s delete happy path exits 0" "0" "$code"
log="$(cat "$LOG_KUBECTL" 2>/dev/null)"
assert_contains "k8s delete targets the sandbox deployment" "$log" "delete deployment test-k8s-happy-del"
assert_contains "k8s delete is no-op when the pod is already gone" "$log" "--ignore-not-found"
assert_not_contains "k8s delete never deletes the PVC" "$log" "delete pvc"
assert_not_contains "k8s delete never deletes the namespace" "$log" "delete namespace"
assert_not_contains "k8s delete never deletes the Role" "$log" "delete role"
assert_contains "k8s delete reports the retained workspace" "$out" "openshell-workspace"
assert_contains "k8s delete names the namespace" "$out" "openshell-agent"

# ─────────────────────────────────────────────────────────────────────────────
# generate-ssh-key.sh
# ─────────────────────────────────────────────────────────────────────────────

echo "== generate: provisions key + strict permissions + derived public key =="
reset_logs
GHOME="$TMP/home-g"
GWS="$TMP/ws-g"
mkdir -p "$GHOME"
out="$(env -i PATH="$HAPPY_PATH" HOME="$GHOME" WORK="$GWS" bash "$GENERATE" 2>&1)"
code=$?
assert_exit "generate exits 0" "0" "$code"
assert_perms ".ssh is 700" "$GWS/.ssh" "700"
assert_perms "private key is 400" "$GWS/.ssh/id_rsa" "400"
assert_perms "public key is 644" "$GWS/.ssh/id_rsa.pub" "644"
assert_file "symlink exists" "$GWS/id_rsa"
if [[ "$(readlink "$GWS/id_rsa")" == ".ssh/id_rsa" ]]; then ok "symlink is relative"; else fail "symlink is relative"; fi
assert_contains "public key is ssh-rsa" "$(cat "$GWS/.ssh/id_rsa.pub")" "ssh-rsa"
bits="$(write_key_pub_bits "$GWS/.ssh/id_rsa.pub" 2>/dev/null)"
assert_exit "key is RSA-4096" "4096" "$bits"
assert_contains "ssh config written" "$(cat "$GHOME/.ssh/config" 2>/dev/null)" "Host github.com"
assert_contains "ssh config covers elbforge.org (generate)" "$(cat "$GHOME/.ssh/config" 2>/dev/null)" "Host elbforge.org"
assert_contains "ssh config uses the workspace key" "$(cat "$GHOME/.ssh/config" 2>/dev/null)" "IdentityFile $GWS/id_rsa"
assert_perms "ssh config is 600" "$GHOME/.ssh/config" "600"

echo "== generate: idempotent — does not regenerate the key =="
before="$(sha256sum "$GWS/.ssh/id_rsa")"
out="$(env -i PATH="$HAPPY_PATH" HOME="$GHOME" WORK="$GWS" bash "$GENERATE" 2>&1)"
code=$?
assert_exit "second run exits 0" "0" "$code"
assert_contains "second run reuses the key" "$out" "reusing existing key"
after="$(sha256sum "$GWS/.ssh/id_rsa")"
if [[ "$before" == "$after" ]]; then ok "key unchanged across re-runs"; else fail "key unchanged across re-runs"; fi

echo "== generate: derives a missing public key from the private key =="
before_pub="$(cat "$GWS/.ssh/id_rsa.pub")"
rm -f "$GWS/.ssh/id_rsa.pub"
out="$(env -i PATH="$HAPPY_PATH" HOME="$GHOME" WORK="$GWS" bash "$GENERATE" 2>&1)"
code=$?
assert_exit "repair exits 0" "0" "$code"
after_pub="$(cat "$GWS/.ssh/id_rsa.pub" 2>/dev/null)"
if [[ "$before_pub" == "$after_pub" ]]; then ok "public key re-derived identically"; else fail "public key re-derived identically"; fi
assert_contains "public key repair message" "$out" "deriving it from the private key"

echo "== generate: never overwrites an existing ssh config =="
cat > "$GHOME/.ssh/config" <<'EOF'
Host github.com
    HostName github.com
    User git
    IdentityFile /tmp/marker
    IdentitiesOnly yes
    StrictHostKeyChecking accept-new
EOF
out="$(env -i PATH="$HAPPY_PATH" HOME="$GHOME" WORK="$GWS" bash "$GENERATE" 2>&1)"
code=$?
assert_exit "re-run with config present exits 0" "0" "$code"
assert_contains "existing config left untouched" "$(cat "$GHOME/.ssh/config" 2>/dev/null)" "IdentityFile /tmp/marker"
assert_contains "message reports the config was kept" "$out" "leaving it untouched"

echo "== generate: refuses a workspace that cannot be created =="
OUT_DIR="$TMP/not-a-dir"
cat > "$OUT_DIR" <<< "i am a regular file"
out="$(env -i PATH="$HAPPY_PATH" HOME="$GHOME" WORK="$OUT_DIR/sub" bash "$GENERATE" 2>&1)"
code=$?
assert_not_zero_exit "workspace that is a regular file is refused" "$code"
assert_contains "error names the broken path" "$out" "$OUT_DIR"

# ─────────────────────────────────────────────────────────────────────────────
# delete-openshell-container.sh
# ─────────────────────────────────────────────────────────────────────────────

reset_logs
echo "== delete: invalid sandbox name is rejected before anything runs =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" bash "$DELETE" "bad/name" 2>&1)"
code=$?
assert_exit "invalid arg name exits 2" "2" "$code"
assert_contains "invalid arg name error message" "$out" "invalid sandbox name 'bad/name'"
assert_absent "docker never ran" "$LOG_DOCKER"
assert_absent "openshell never ran" "$LOG_OPENSHELL"

reset_logs
echo "== delete: best-effort docker rm, then openshell delete =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" DOCKER_STUB_EXIT=1 bash "$DELETE" test-delete 2>&1)"
code=$?
assert_exit "docker rm failure is tolerated" "0" "$code"
assert_contains "docker rm was attempted" "$(cat "$LOG_DOCKER" 2>/dev/null)" "docker rm -f test-delete"
assert_contains "openshell delete was attempted" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" "sandbox delete test-delete"
assert_contains "done message printed" "$out" "sandbox test-delete"

reset_logs
echo "== delete: failing openshell delete aborts the delete =="
out="$(env -i PATH="$HAPPY_PATH" HOME="$HOME" OPENSHELL_STUB_EXIT=1 bash "$DELETE" test-delete-fail 2>&1)"
code=$?
assert_not_zero_exit "openshell delete failure aborts" "$code"

reset_logs
echo "== delete: works with no docker at all (command -v guard) =="
STUB_NODOCKER="$TMP/bin-nod"
mkdir -p "$STUB_NODOCKER"
cp "$STUB/openshell" "$STUB_NODOCKER/openshell"
out="$(env -i PATH="$STUB_NODOCKER" HOME="$HOME" /bin/bash "$DELETE" test-nodocker 2>&1)"
code=$?
assert_exit "delete works without docker installed" "0" "$code"
assert_contains "openshell was called" "$(cat "$LOG_OPENSHELL" 2>/dev/null)" "sandbox delete test-nodocker"

# ─────────────────────────────────────────────────────────────────────────────

echo
echo "# $passes passed, $failures failed, $skipped skipped"
if [[ "$failures" != "0" ]]; then
    echo "# failures:"
    for m in "${failed_labels[@]}"; do echo "#   - $m"; done
    exit 1
fi
if [[ "$skipped" != "0" ]]; then
    echo "# note: some checks were skipped"
    exit 2
fi
