#!/usr/bin/env python3
"""Static validation of the openshell-config repository.

These checks run offline, with no tools beyond the Python 3 stdlib. PyYAML is
used for the strict YAML schema checks when it is available; those checks are
then skipped with an explicit note when PyYAML is missing (CI installs it).

They exercise the repo's "should go wrong" failure modes: a Dockerfile that
bakes key material or workspace files, a settings.json pointing at a model
that does not exist, malformed config, or a policy/provider that cannot be
parsed.

Usage:  python3 tests/test_configs.py

Output contract (shared with tests/run_tests.sh):
  - each check prints one line: `ok   - <check>` / `not ok - <check>`
    (`skip - <check>` when a check cannot run),
  - the suite ends with `# N passed, M failed, K skipped`,
  - exit codes: 0 — every check passed · 1 — at least one check failed ·
    2 — some checks could not run (skipped).
"""

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
failures = []
passes = []
skipped = []


def ok(msg):
    passes.append(msg)
    print(f"ok   - {msg}")


def fail(msg):
    failures.append(msg)
    print(f"not ok - {msg}")


def skip(msg):
    skipped.append(msg)
    print(f"skip - {msg}")


def rel(name):
    return ROOT / name


# --------------------------------------------------------------------------
# JSON files must parse and cross-validate with each other.
# --------------------------------------------------------------------------
models = json.loads(rel("rechenknecht-models.json").read_text())
ok("rechenknecht-models.json is valid JSON")
settings = json.loads(rel("settings.json").read_text())
ok("settings.json is valid JSON")

models_by_provider = models.get("providers") or {}
default_provider = settings.get("defaultProvider")
if default_provider not in models_by_provider:
    fail(f"settings.json defaultProvider {default_provider!r} is not defined in models.json ({sorted(models_by_provider)})")
else:
    provider = models_by_provider[default_provider]
    model_ids = [m.get("id") for m in provider.get("models", [])]
    dupes = {mid for i, mid in enumerate(model_ids) if mid in model_ids[:i]}
    if dupes:
        fail(f"model ids must be unique; duplicates: {sorted(dupes)}")
    else:
        ok("model ids are unique")

    default_model = settings.get("defaultModel")
    if default_model not in model_ids:
        fail(f"settings.json defaultModel {default_model!r} is not in providers[{default_provider!r}].models ({model_ids})")
    else:
        ok(f"settings.json defaultModel {default_model!r} exists in models.json")

    weak = []
    for model in provider.get("models", []):
        label = model.get("id", "?")
        for field in ("id", "name", "input", "contextWindow", "maxTokens"):
            if field not in model:
                weak.append(f"{label}: missing {field}")
        if not isinstance(model.get("input"), list) or not model.get("input"):
            weak.append(f"{label}: input should be a non-empty list, got {model.get('input')!r}")
        if not isinstance(model.get("contextWindow"), int) or isinstance(model.get("contextWindow"), bool) or model.get("contextWindow", 0) <= 0:
            weak.append(f"{label}: contextWindow should be a positive int, got {model.get('contextWindow')!r}")
        if not isinstance(model.get("maxTokens"), int) or isinstance(model.get("maxTokens"), bool) or model.get("maxTokens", 0) <= 0:
            weak.append(f"{label}: maxTokens should be a positive int, got {model.get('maxTokens')!r}")
    if weak:
        fail("model entries are malformed: " + "; ".join(weak))
    else:
        ok("every model entry has id/name/input/contextWindow/maxTokens and sane sizes")

    # The default provider is the one pi will actually use — it must reference
    # the OPENAI_API_KEY secret, not a literal.
    api_key = provider.get("apiKey")
    if api_key != "$OPENAI_API_KEY":
        fail(f"providers[{default_provider!r}].apiKey should be '$OPENAI_API_KEY', got {api_key!r}")
    else:
        ok(f"providers[{default_provider!r}].apiKey references $OPENAI_API_KEY")

# --------------------------------------------------------------------------
# provider-rechenknecht.yaml id must match the baked default provider.
# --------------------------------------------------------------------------
provider_text = rel("provider-rechenknecht.yaml").read_text()
match = re.search(r"^id:\s*(\S+)", provider_text, re.MULTILINE)
provider_id = match.group(1).strip("'\"") if match else None
if provider_id == default_provider:
    ok(f"provider yaml id {provider_id!r} matches settings.json defaultProvider")
else:
    fail(f"provider yaml id {provider_id!r} != settings.json defaultProvider {default_provider!r}")

# --------------------------------------------------------------------------
# The image must bake non-secret config and never key material or workspace
# paths (ADR-001 / ADR-002 / ADR-003).
# --------------------------------------------------------------------------
dockerfile = rel("Dockerfile").read_text()
copy_sources = [
    m.group(1)
    for m in re.finditer(r"^\s*COPY\s+(?:--[^\s]+\s+)*(\S+)\s+(\S+)", dockerfile, re.MULTILINE)
]
if not copy_sources:
    fail("Dockerfile has no COPY instructions")

for src in copy_sources:
    if re.search(r"(^|/)\.ssh/|id_rsa|\.pem|\.ppk|\.pub$|\.key$", src):
        fail(f"Dockerfile must never bake key material: COPY source {src!r}")
    elif not rel(src).is_file():
        fail(f"Dockerfile COPY source {src!r} does not exist in the repo")
    else:
        ok(f"Dockerfile COPY source {src!r} exists")

for cfg in ("rechenknecht-models.json", "settings.json", "ssh.config", "git.config", "APPEND_SYSTEM.md"):
    if cfg in copy_sources:
        ok(f"Dockerfile bakes {cfg}")
    else:
        fail(f"Dockerfile should bake {cfg} into the image (ADR-003)")

for baked in ("policy.yaml", "provider-rechenknecht.yaml"):
    if baked in copy_sources:
        fail(f"{baked} must not be baked into the image (repo-level config)")

if "USER 1000" in dockerfile:
    ok("Dockerfile sets a non-root user (USER 1000:1000)")
else:
    fail("Dockerfile must set a non-root user (USER 1000:1000)")

gitignore = rel(".gitignore").read_text()
for pattern in (".ssh/", "id_rsa", "*.pem", "*.key"):
    if pattern in gitignore:
        ok(f".gitignore ignores {pattern!r}")
    else:
        fail(f".gitignore ignores {pattern!r} key material")


def file_contains(fname, needle):
    text = rel(fname).read_text()
    if needle in text:
        ok(f"{fname} contains {needle!r}")
    else:
        fail(f"{fname} should contain {needle!r}")

file_contains("ssh.config", "Host github.com")
file_contains("ssh.config", "IdentitiesOnly yes")
file_contains("ssh.config", "StrictHostKeyChecking accept-new")
file_contains("ssh.config", "IdentityFile /work/id_rsa")
file_contains("ssh.config", "Host elbforge.org")
file_contains("git.config", "pi@marenz.ee")
file_contains("APPEND_SYSTEM.md", "/work")
file_contains("APPEND_SYSTEM.md", "Kubernetes pod")
file_contains("APPEND_SYSTEM.md", "kubectl")

# --------------------------------------------------------------------------
# Kubernetes scaffolding (ADR-005): own namespace, RWX workspace, least-privilege
# spawn rights. These checks run everywhere (regex); the strict parse is added
# under PyYAML below.
# --------------------------------------------------------------------------
K8S = ROOT / "k8s"
K8S_FILES = [
    "namespace.yaml",
    "pvc.yaml",
    "serviceaccount.yaml",
    "role.yaml",
    "rolebinding.yaml",
    "resourcequota.yaml",
    "sandbox-deployment.yaml",
    "examples/spawned-pod.example.yaml",
]
missing = [f for f in K8S_FILES if not (K8S / f).is_file()]
if missing:
    fail(f"k8s/ is missing manifests: {missing}")
else:
    ok("k8s/ contains the full scaffolding (namespace, RWX PVC, SA, Role, RoleBinding, quota, sandbox pod, spawn example)")

k8s_text = {f: (K8S / f).read_text() for f in K8S_FILES if (K8S / f).is_file()}


def k8s_contains(fname, needle):
    if fname not in k8s_text:
        return
    if needle in k8s_text[fname]:
        ok(f"k8s/{fname} contains {needle!r}")
    else:
        fail(f"k8s/{fname} should contain {needle!r}")


for fname in K8S_FILES:
    # A manifest must never carry key material or a literal secret (ADR-002).
    if re.search(r"id_rsa|\.pem|\.ppk|\.pub$|ssh-rsa", k8s_text.get(fname, "")):
        fail(f"k8s/{fname} must not contain key material")

k8s_contains("namespace.yaml", "kind: Namespace")
k8s_contains("namespace.yaml", "name: openshell-agent")
if "kind: Namespace" in k8s_text.get("namespace.yaml", "") and re.search(r"name:\s*default", k8s_text.get("namespace.yaml", "")):
    fail("k8s/namespace.yaml must use its own namespace, not default")
else:
    ok("k8s/namespace.yaml declares its own namespace")

k8s_contains("pvc.yaml", "kind: PersistentVolumeClaim")
k8s_contains("pvc.yaml", "ReadWriteMany")
k8s_contains("pvc.yaml", "__STORAGE_CLASS__")
k8s_contains("pvc.yaml", "name: openshell-workspace")

k8s_contains("serviceaccount.yaml", "kind: ServiceAccount")
k8s_contains("serviceaccount.yaml", "automountServiceAccountToken: true")

# The spawn rights are namespace-scoped (Role, never ClusterRole) and cover pods
# only — no secrets, no other workloads.
k8s_contains("role.yaml", "kind: Role")
if re.search(r"kind:\s*Cluster(Role|RoleBinding)", "".join(k8s_text.values())):
    fail("k8s/ must not define any ClusterRole — the agent's rights are namespace-scoped")
else:
    ok("k8s/ has no cluster-wide grants")
role_text = k8s_text.get("role.yaml", "")
if re.search(r"resources:.*secrets", role_text):
    fail("k8s/role.yaml must not grant access to secrets")
else:
    ok("k8s/role.yaml grants no access to secrets")
if "create" not in role_text:
    fail("k8s/role.yaml must allow creating pods (the agent spawns containers)")
else:
    ok("k8s/role.yaml allows pod create")
if not re.search(r"resources:\s*\[\"pods\"\]", role_text):
    fail("k8s/role.yaml should be restricted to pods resources")
else:
    ok("k8s/role.yaml is restricted to pods")

k8s_contains("rolebinding.yaml", "kind: RoleBinding")
k8s_contains("rolebinding.yaml", "kind: Role")
k8s_contains("rolebinding.yaml", "kind: ServiceAccount")
k8s_contains("resourcequota.yaml", "kind: ResourceQuota")
k8s_contains("resourcequota.yaml", "pods")

k8s_contains("sandbox-deployment.yaml", "kind: Deployment")
k8s_contains("sandbox-deployment.yaml", "__SANDBOX_NAME__")
k8s_contains("sandbox-deployment.yaml", "serviceAccountName: openshell-agent")
k8s_contains("sandbox-deployment.yaml", "mountPath: /work")
k8s_contains("sandbox-deployment.yaml", "claimName: openshell-workspace")
k8s_contains("sandbox-deployment.yaml", "runAsUser: 1000")
k8s_contains("sandbox-deployment.yaml", "secretKeyRef")
if "hostPath" in "".join(k8s_text.values()):
    fail("k8s/ manifests must not use hostPath volumes (workspace = RWX PVC, ADR-005)")
else:
    ok("k8s/ manifests use no hostPath volumes")
if "kind: Secret" in "".join(k8s_text.values()):
    fail("k8s/ must not define a Secret object — the credential is created out of band")
else:
    ok("k8s/ defines no Secret object")

k8s_contains("examples/spawned-pod.example.yaml", "kind: Pod")
k8s_contains("examples/spawned-pod.example.yaml", "claimName: openshell-workspace")
k8s_contains("examples/spawned-pod.example.yaml", "runAsUser: 1000")

# The Kubernetes lifecycle scripts must enforce the failure contract (ADR-004).
create_k8s = rel("create-openshell-sandbox.sh")
delete_k8s = rel("delete-openshell-sandbox.sh")
if create_k8s.is_file() and delete_k8s.is_file():
    ok("create-openshell-sandbox.sh and delete-openshell-sandbox.sh exist")
    ct = create_k8s.read_text()
    dt = delete_k8s.read_text()
    for needle, label in [
        ("STORAGE_CLASS must name an RWX-capable storage class", "create refuses a missing RWX storage class"),
        ("get secret", "create checks the credential secret before provisioning"),
        ("generate-ssh-key.sh", "create generates the SSH key inside the pod"),
        ("WORK=/work", "create runs key generation on the PVC workspace"),
    ]:
        if needle in ct:
            ok(label)
        else:
            fail(f"create-openshell-sandbox.sh should contain {needle!r} ({label})")
    for needle, label in [
        ("delete deployment", "delete removes the sandbox pod"),
        ("--ignore-not-found", "delete is a no-op when the pod is already gone"),
    ]:
        if needle in dt:
            ok(label)
        else:
            fail(f"delete-openshell-sandbox.sh should contain {needle!r} ({label})")
    for needle in ("delete pvc", "delete namespace", "delete role", "delete rolebinding", "delete resourcequota"):
        if needle in dt:
            fail(f"delete-openshell-sandbox.sh must never run {needle!r} (workspace persistence, ADR-005)")
            break
    else:
        ok("delete-openshell-sandbox.sh never deletes the workspace or its RBAC")
    # The create script must never create the credential secret itself.
    if re.search(r"^\s*kubectl[^\n]*create secret", ct, re.M):
        fail("create-openshell-sandbox.sh must not create the credential secret (it is pre-existing)")
    else:
        ok("create-openshell-sandbox.sh never creates the credential secret")
else:
    fail("Kubernetes lifecycle scripts missing")

if "kubectl" in dockerfile:
    ok("Dockerfile installs kubectl for the Kubernetes path (ADR-005)")
else:
    fail("Dockerfile must install kubectl (the agent needs it inside the pod)")

ci = rel(".github/workflows/tests.yml").read_text()
for script in ("create-openshell-sandbox.sh", "delete-openshell-sandbox.sh"):
    if script in ci:
        ok(f"CI lints {script}")
    else:
        fail(f"CI should shellcheck {script}")
if not rel("PLAN.md").is_file():
    fail("PLAN.md (Kubernetes architecture plan) is missing")
else:
    ok("PLAN.md exists")
    file_contains("README.md", "PLAN.md")
    if "ADR-005" in rel("README.md").read_text():
        ok("README.md references ADR-005")
    else:
        fail("README.md should reference ADR-005")
    if "kubectl version --client" in ci:
        ok("CI smoke-tests kubectl in the image")
    else:
        fail("CI smoke test should verify kubectl in the image")

# The elbforge.org block must reuse the workspace key (never baked key material).
ssh_text = rel("ssh.config").read_text()
elb_block = re.search(r"^Host elbforge\.org\b.*?(?=^Host\b|\Z)", ssh_text, re.S | re.M)
if elb_block and "IdentityFile /work/id_rsa" in elb_block.group(0):
    ok("ssh.config elbforge.org block uses IdentityFile /work/id_rsa")
else:
    fail("ssh.config elbforge.org block must set IdentityFile /work/id_rsa")

# policy.yaml must whitelist elbforge.org:22/tcp so SSH to the rechenknecht
# git remote is possible (checked without PyYAML so it runs everywhere).
policy_text = rel("policy.yaml").read_text()
lines = policy_text.splitlines()
elb_whitelisted = any(
    re.match(r"^\s*-\s*host:\s*elbforge\.org\s*$", line)
    and "port: 22" in "\n".join(lines[i : i + 4])
    and "protocol: tcp" in "\n".join(lines[i : i + 4])
    for i, line in enumerate(lines)
)
if elb_whitelisted:
    ok("policy.yaml whitelists elbforge.org:22 (tcp) for SSH")
else:
    fail("policy.yaml should whitelist elbforge.org:22/tcp (SSH to the rechenknecht git remote)")

# --------------------------------------------------------------------------
# YAML files: strict schema checks when PyYAML is available (CI).
# --------------------------------------------------------------------------
try:
    import yaml
except ImportError:
    skip("PyYAML not available; strict YAML schema checks skipped (install PyYAML or run in CI)")
    yaml = None

if yaml:
    policy = yaml.safe_load(rel("policy.yaml").read_text())
    provider_yaml = yaml.safe_load(rel("provider-rechenknecht.yaml").read_text())

    if policy.get("version") != 1:
        fail("policy.yaml version should be 1")
    else:
        ok("policy.yaml version is 1")

    process = policy.get("process", {})
    if str(process.get("run_as_user")) == "1000" and str(process.get("run_as_group")) == "1000":
        ok("policy.yaml process runs as user/group 1000")
    else:
        fail(f"policy.yaml process should run as user/group 1000, got {process!r}")

    fs = policy.get("filesystem_policy", {})
    if fs.get("include_workdir") is True:
        ok("policy.yaml filesystem_policy.include_workdir is true")
    else:
        fail("policy.yaml filesystem_policy.include_workdir should be true")
    rw = fs.get("read_write", []) or []
    for needed in ("/work", "/tmp"):
        if needed in rw:
            ok(f"policy.yaml filesystem_policy.read_write contains {needed}")
        else:
            fail(f"policy.yaml filesystem_policy.read_write should contain {needed}")

    nps = policy.get("network_policies", {})
    if not isinstance(nps, dict) or not nps:
        fail("policy.yaml network_policies must be a non-empty mapping")
    else:
        ok(f"policy.yaml network_policies has {len(nps)} policies")
        elb_policies = [
            name for name, entry in nps.items()
            if any(ep.get("host") == "elbforge.org" for ep in (entry.get("endpoints") or []))
        ]
        if elb_policies:
            ok(f"policy.yaml has an elbforge.org network policy: {elb_policies}")
        else:
            fail("policy.yaml network_policies should include an elbforge.org endpoint")
        for name, policy_entry in nps.items():
            entry_fail = []
            if not policy_entry.get("name"):
                entry_fail.append("missing name")
            binaries = policy_entry.get("binaries") or []
            for b in binaries:
                # Policy binaries are `- path: /abs/path` dicts; provider binaries
                # are plain absolute path strings. Accept both.
                path = b.get("path") if isinstance(b, dict) else b
                if not path or not str(path).startswith("/"):
                    entry_fail.append(f"non-absolute binary {b!r}")
            endpoints = policy_entry.get("endpoints") or []
            if not endpoints:
                entry_fail.append("no endpoints")
            for ep in endpoints:
                for field in ("host", "port", "protocol"):
                    if ep.get(field) is None:
                        entry_fail.append(f"endpoint missing {field}: {ep!r}")
            if entry_fail:
                fail(f"network policy {name}: {'; '.join(entry_fail)}")
            else:
                ok(f"network policy {name} is well-formed")

    if provider_yaml.get("id") != settings.get("defaultProvider"):
        fail("provider-rechenknecht.yaml id must match settings.json defaultProvider")
    else:
        ok("provider yaml id matches settings.json defaultProvider")

    if provider_yaml.get("resource_version") == 4:
        ok("provider-rechenknecht.yaml resource_version is 4")
    else:
        fail(f"provider-rechenknecht.yaml resource_version should be 4, got {provider_yaml.get('resource_version')!r}")

    if provider_yaml.get("display_name"):
        ok("provider-rechenknecht.yaml has a display_name")
    else:
        fail("provider-rechenknecht.yaml should have a display_name")

    creds = provider_yaml.get("credentials") or []
    env_vars = []
    for cred in creds:
        env_vars.extend(cred.get("env_vars", []))
    if "OPENAI_API_KEY" in env_vars:
        ok("provider-rechenknecht.yaml credentials reference OPENAI_API_KEY")
    else:
        fail(f"provider-rechenknecht.yaml credentials should reference OPENAI_API_KEY (got {env_vars!r})")

    binaries = provider_yaml.get("binaries") or []
    bad = [b for b in binaries if not str(b).startswith("/")]
    if bad:
        fail(f"provider-rechenknecht.yaml has non-absolute binaries: {bad}")
    else:
        ok("provider-rechenknecht.yaml binaries are absolute paths")

    endpoints = provider_yaml.get("endpoints") or []
    if endpoints and endpoints[0].get("host") == "rechenknecht.c3d2.zentralwerk.org":
        ok("provider-rechenknecht.yaml endpoint is the rechenknecht host")
    else:
        fail("provider-rechenknecht.yaml endpoint host should be rechenknecht.c3d2.zentralwerk.org")

    # Strict k8s checks (ADR-005): every manifest parses, and the values that
    # the regex checks above assert as text are validated as data.
    k8s_docs = {}
    for fname in K8S_FILES:
        try:
            k8s_docs[fname] = yaml.safe_load(k8s_text[fname])
        except Exception as exc:  # noqa: BLE001 — the point is to report any parse error
            fail(f"k8s/{fname} does not parse as YAML: {exc}")
    if len(k8s_docs) == len(K8S_FILES):
        ok("every k8s manifest parses as YAML")

    if "pvc.yaml" in k8s_docs:
        pvc = k8s_docs["pvc.yaml"]
        access = ((pvc.get("spec") or {}).get("accessModes") or [])
        if access == ["ReadWriteMany"]:
            ok("k8s/pvc.yaml accessModes is exactly ReadWriteMany (RWX)")
        else:
            fail(f"k8s/pvc.yaml accessModes should be [ReadWriteMany], got {access!r}")
        if (pvc.get("spec") or {}).get("storageClassName") == "__STORAGE_CLASS__":
            ok("k8s/pvc.yaml keeps the storage class as an injected placeholder (never hardcoded)")
        else:
            fail("k8s/pvc.yaml storageClassName must be the __STORAGE_CLASS__ placeholder")

    if "role.yaml" in k8s_docs:
        role = k8s_docs["role.yaml"]
        rules = role.get("rules") or []
        resources = sorted({r for rule in rules for r in (rule.get("resources") or [])})
        verbs = sorted({v for rule in rules for v in (rule.get("verbs") or [])})
        if resources == ["pods", "pods/log"]:
            ok("k8s/role.yaml grants pods and pods/log only")
        else:
            fail(f"k8s/role.yaml should grant pods/pods-log only, got {resources}")
        if "create" in verbs:
            ok("k8s/role.yaml verbs include create (agent may spawn containers)")
        else:
            fail(f"k8s/role.yaml verbs must include create, got {verbs}")
        if role.get("kind") == "Role":
            ok("k8s/role.yaml is namespace-scoped (kind Role)")
        else:
            fail("k8s/role.yaml must be a namespace-scoped Role")

    if "sandbox-deployment.yaml" in k8s_docs:
        dep = k8s_docs["sandbox-deployment.yaml"]
        pod = ((dep.get("spec") or {}).get("template") or {}).get("spec") or {}
        if pod.get("runAsUser") == 1000 and pod.get("runAsGroup") == 1000:
            ok("sandbox pod runs as uid/gid 1000 (same identity as the docker path)")
        else:
            fail(f"sandbox pod must run as uid/gid 1000, got {pod.get('runAsUser')}/{pod.get('runAsGroup')}")
        containers = pod.get("containers") or []
        mounts = [m for c in containers for m in (c.get("volumeMounts") or [])]
        if any(m.get("mountPath") == "/work" for m in mounts):
            ok("sandbox pod mounts the RWX PVC at /work")
        else:
            fail("sandbox pod must mount the workspace PVC at /work")
        envs = [e for c in containers for e in (c.get("env") or [])]
        secret_refs = [e.get("valueFrom", {}).get("secretKeyRef") for e in envs]
        if any(ref and ref.get("name") == "rechenknecht-api-key" for ref in secret_refs):
            ok("sandbox pod reads OPENAI_API_KEY from the out-of-band namespace Secret (never baked)")
        else:
            fail("sandbox pod must read OPENAI_API_KEY from secretKeyRef rechenknecht-api-key")
        if "hostPath" in json.dumps(pod.get("volumes") or []):
            fail("sandbox pod volumes must be the PVC, not a hostPath")
        else:
            ok("sandbox pod workspace volume is the PVC")

print()
print(f"# {len(passes)} passed, {len(failures)} failed, {len(skipped)} skipped")
if failures:
    print("# failures:")
    for m in failures:
        print(f"#   - {m}")
    sys.exit(1)
if skipped:
    print("# note: some PyYAML-dependent checks were skipped (install PyYAML or run in CI)")
    sys.exit(2)
sys.exit(0)
