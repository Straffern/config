"""Check that every secret is covered by a generated sops rule, with that rule's recipients.

Usage: sops-check.py RULES_JSON REPO_ROOT YQ
The first rule whose regex matches a file decides its recipients, as sops does.
Reads only encrypted metadata (sops.age recipients); never decrypts.
"""

import json
import os
import re
import subprocess
import sys

rules_path, root, yq = sys.argv[1], sys.argv[2], sys.argv[3]
with open(rules_path) as f:
    data = json.load(f)
rules = data["rules"]
dirs = set(data["dirs"])
errors = []


def fix(path):
    return f"fix: nix run .#sops-config && sops updatekeys {path}"


def recipients_of(path):
    out = subprocess.run(
        [yq, "-o", "json", ".sops.age", path],
        capture_output=True,
        text=True,
        check=True,
    ).stdout
    entries = json.loads(out) or []
    return sorted({e["recipient"] for e in entries})


secrets_root = os.path.join(root, "secrets")
for d in sorted(os.listdir(secrets_root)):
    if os.path.isdir(os.path.join(secrets_root, d)) and d not in dirs:
        errors.append(f"secrets/{d}/: not a live entity or shared; remove it or declare the entity")

for dirpath, _, names in os.walk(secrets_root):
    for name in names:
        rel = os.path.relpath(os.path.join(dirpath, name), root)
        rule = next((r for r in rules if re.fullmatch(r["regex"], rel)), None)
        if rule is None:
            errors.append(f"{rel}: no sops rule matches; declare its entity or remove the file")
            continue
        expected = sorted({r["key"] for r in rule["recipients"]})
        try:
            actual = recipients_of(os.path.join(root, rel))
        except subprocess.CalledProcessError:
            errors.append(f"{rel}: not a sops file (no sops.age metadata)")
            continue
        if actual != expected:
            missing = sorted(set(expected) - set(actual))
            extra = sorted(set(actual) - set(expected))
            errors.append(
                f"{rel}: recipients differ from the rule; missing {missing}, extra {extra}. {fix(rel)}"
            )

if errors:
    for e in errors:
        print(f"sops-recipients: {e}", file=sys.stderr)
    sys.exit(1)
