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

# uv is installed at build time (not a COPY source — fetched from the installer).
# The runtime PATH includes /usr/local/bin, so uv must be installed there (not
# into the default root-only dir) to be reachable by the pi runtime user.
if "astral.sh/uv/install.sh" in dockerfile:
    ok("Dockerfile installs the uv installer")
else:
    fail("Dockerfile should install the uv installer (astral.sh/uv/install.sh)")
if "UV_INSTALL_DIR=/usr/local/bin" in dockerfile:
    ok("Dockerfile installs uv into /usr/local/bin (runtime PATH)")
else:
    fail("Dockerfile should install uv into /usr/local/bin (runtime PATH)")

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

# GIT_HOSTS is the single source of truth driving the git-host checks: which
# hosts are git remotes, and over which protocols they may be reached. SSH is
# always present (pushes go over ssh); HTTPS is read-only Git Smart HTTP
# (clone/fetch/pull) and only present for hosts whose repo is reachable over
# HTTPS.
GIT_HOSTS = {
    "github.com":    {"ssh": True, "https": True},
    "elbforge.org":  {"ssh": True, "https": False},
    "gitea.c3d2.de": {"ssh": True, "https": True},
}
NON_GIT_HTTPS_HOSTS = ("google.com", "api.github.com")

for host in GIT_HOSTS:
    file_contains("ssh.config", f"Host {host}")
file_contains("ssh.config", "IdentitiesOnly yes")
file_contains("ssh.config", "StrictHostKeyChecking accept-new")
file_contains("ssh.config", "IdentityFile /work/id_rsa")
file_contains("git.config", "pi@marenz.ee")
file_contains("APPEND_SYSTEM.md", "/work")

# Each git-host block in ssh.config must reuse the workspace key (never baked
# key material).
ssh_text = rel("ssh.config").read_text()
for host in GIT_HOSTS:
    block = re.search(rf"^Host {re.escape(host)}\b.*?(?=^Host\b|\Z)", ssh_text, re.S | re.M)
    if block and "IdentityFile /work/id_rsa" in block.group(0):
        ok(f"ssh.config {host} block uses IdentityFile /work/id_rsa")
    else:
        fail(f"ssh.config {host} block must set IdentityFile /work/id_rsa")

# policy.yaml must whitelist every SSH-enabled git host at 22/tcp so SSH to
# the remotes is possible (checked without PyYAML so it runs everywhere).
policy_text = rel("policy.yaml").read_text()
lines = policy_text.splitlines()
for host, spec in GIT_HOSTS.items():
    if not spec["ssh"]:
        continue
    whitelisted = any(
        re.match(rf"^\s*-\s*host:\s*{re.escape(host)}\s*$", line)
        and "port: 22" in "\n".join(lines[i : i + 4])
        and "protocol: tcp" in "\n".join(lines[i : i + 4])
        for i, line in enumerate(lines)
    )
    if whitelisted:
        ok(f"policy.yaml whitelists {host}:22 (tcp) for SSH")
    else:
        fail(f"policy.yaml should whitelist {host}:22/tcp (SSH to {host})")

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
        def policies_for(host, port):
            """Return (name, entry) for policies covering host:port, or None."""
            for name, entry in nps.items():
                for ep in entry.get("endpoints") or []:
                    if ep.get("host") == host and ep.get("port") == port:
                        return name, entry
            return None, None

        def binaries_of(entry):
            return sorted(
                b.get("path") if isinstance(b, dict) else str(b)
                for b in (entry.get("binaries") or [])
            )

        def endpoint_of_host(entry, host):
            return [ep for ep in (entry.get("endpoints") or []) if ep.get("host") == host]

        # Each SSH-enabled git host must have an SSH policy of the unified
        # shape: port 22 / tcp, ssh+git binaries — identical to every other
        # host's SSH policy (only name/host differ).
        ssh_signatures = {}
        for host, spec in GIT_HOSTS.items():
            if not spec["ssh"]:
                continue
            name, entry = policies_for(host, 22)
            if not name:
                fail(f"policy.yaml has no SSH policy for {host}")
                continue
            eps = endpoint_of_host(entry, host)
            ep_fail = []
            if len(eps) != 1:
                ep_fail.append(f"expected exactly 1 endpoint for {host}, got {len(eps)}")
            else:
                ep = eps[0]
                if ep.get("protocol") != "tcp":
                    ep_fail.append("port 22 policy must use protocol tcp")
            binaries = binaries_of(entry)
            for needed in ("/usr/bin/ssh", "/usr/bin/git"):
                if needed not in binaries:
                    ep_fail.append(f"SSH policy missing binary {needed}")
            if ep_fail:
                fail(f"policy.yaml {name} ({host}): {'; '.join(ep_fail)}")
                continue
            ssh_signatures[host] = ([eps[0].get("port"), eps[0].get("protocol")], binaries)
            ok(f"policy.yaml {name} covers {host}:22 (tcp) with ssh+git binaries")

        if ssh_signatures:
            distinct = set(str(s) for s in ssh_signatures.values())
            if len(distinct) == 1:
                ok("policy.yaml SSH policies are structurally identical (only name/host differ)")
            else:
                fail("policy.yaml SSH policies must share one shape (the unified skeleton)")

        # HTTPS: read-only Git Smart HTTP (GET info/refs + POST git-upload-pack),
        # enforced — identical shape for every HTTPS-enabled git host.
        https_signatures = {}
        for host, spec in GIT_HOSTS.items():
            if not spec["https"]:
                continue
            name, entry = policies_for(host, 443)
            if not name:
                fail(f"policy.yaml has no HTTPS policy for {host}")
                continue
            eps = endpoint_of_host(entry, host)
            ep_fail = []
            if len(eps) != 1:
                ep_fail.append(f"expected exactly 1 endpoint for {host}, got {len(eps)}")
            else:
                ep = eps[0]
                if ep.get("protocol") != "rest":
                    ep_fail.append("HTTPS policy must use protocol rest")
                if ep.get("enforcement") != "enforce":
                    ep_fail.append("HTTPS policy must use enforcement enforce")
                rules = ep.get("rules") or []
                if not any(r.get("allow", {}).get("method") == "GET" for r in rules):
                    ep_fail.append("HTTPS policy must allow GET (discovery)")
                if not any(r.get("allow", {}).get("method") == "POST" for r in rules):
                    ep_fail.append("HTTPS policy must allow POST (data transfer)")
                if any("git-receive-pack" in str(r) for r in rules):
                    ep_fail.append("HTTPS policy must not allow git-receive-pack (pushes go over SSH)")
            binaries = binaries_of(entry)
            if binaries != ["/usr/bin/git"]:
                ep_fail.append(f"HTTPS policy must carry only git binaries, got {binaries}")
            if ep_fail:
                fail(f"policy.yaml {name} ({host}): {'; '.join(ep_fail)}")
                continue
            https_signatures[host] = (
                [eps[0].get("port"), eps[0].get("protocol"), eps[0].get("enforcement")],
                str(eps[0].get("rules")),
                binaries,
            )
            ok(f"policy.yaml {name} covers {host}:443 (rest, enforced, read-only)")
        if https_signatures:
            distinct = set(str(s) for s in https_signatures.values())
            if len(distinct) == 1:
                ok("policy.yaml HTTPS policies are structurally identical (only name/host differ)")
            else:
                fail("policy.yaml HTTPS policies must share one shape (the unified skeleton)")

        # web_https is for non-git hosts only — git hosts must live in their
        # dedicated policies (and web_https must not re-permit them).
        web = nps.get("web_https")
        web_hosts = set()
        if isinstance(web, dict):
            for ep in web.get("endpoints") or []:
                if ep.get("host"):
                    web_hosts.add(ep["host"])
        git_hosts_present = web_hosts & set(GIT_HOSTS)
        if git_hosts_present:
            fail(f"web_https must not list git hosts (use dedicated policies): {sorted(git_hosts_present)}")
        elif "web_https" not in nps:
            fail("policy.yaml has no web_https policy for non-git hosts")
        else:
            expected = set(NON_GIT_HTTPS_HOSTS)
            missing = expected - web_hosts
            extra = web_hosts - expected
            if not missing and not extra:
                ok("web_https lists exactly the non-git HTTPS hosts")
            else:
                msgs = []
                if missing: msgs.append(f"missing {sorted(missing)}")
                if extra: msgs.append(f"unexpected {sorted(extra)}")
                fail(f"web_https hosts mismatch: {'; '.join(msgs)}")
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
