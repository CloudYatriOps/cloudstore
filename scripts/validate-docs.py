#!/usr/bin/env python3
"""Validate documentation completeness, links, personal-path hygiene, and CLI command references."""

from __future__ import annotations

import re
import sys
from pathlib import Path
from typing import List

ROOT = Path(__file__).resolve().parent.parent

REQUIRED_DOCS = [
    "README.md",
    "LICENSE",
    "docs/ARCHITECTURE.md",
    "docs/INSTALLATION.md",
    "docs/OPERATIONS.md",
    "docs/TROUBLESHOOTING.md",
    "docs/MIGRATION.md",
    "docs/SECURITY.md",
    "docs/DATA_RECOVERY.md",
    "docs/MANUAL_INSTALLATION.md",
    "docs/GITHUB_SETUP.md",
    "docs/NEW_DEVICE_SETUP.md",
    "docs/CONFIGURATION_REFERENCE.md",
]

VALID_CLI_SUBCMDS = {
    "install-rclone",
    "setup",
    "mount",
    "unmount",
    "remount",
    "status",
    "health",
    "cache",
    "copy",
    "verify",
    "offload",
    "restore",
    "migrate",
    "switch-provider",
    "service",
    "launchagent",
    "test",
    "logs",
    "help",
}

VALID_PY_SUBCMDS = VALID_CLI_SUBCMDS | {
    "doctor",
    "update",
    "uninstall",
    "github-status",
    "github-init",
    "github-pr",
}

LINK_RE = re.compile(r"\[[^\]]+\]\(([^)#]+)(?:#[^)]+)?\)")
CLOUDSTORE_CMD_RE = re.compile(r"(?:^|[\s`])cloudstore\s+([a-z][a-z0-9-]+)")
PY_CMD_RE = re.compile(r"python3\s+cloudstore\.py\s+([a-z][a-z0-9-]+)")
HARDCODED_USER_RE = re.compile(r"/Users/(?!<|\$|username\b|yourname\b|you\b)[A-Za-z0-9._-]+/")


def main() -> int:
    errors: List[str] = []

    for rel in REQUIRED_DOCS:
        p = ROOT / rel
        if not p.is_file():
            errors.append(f"Missing required document: {rel}")

    doc_files = [ROOT / "README.md"] + sorted((ROOT / "docs").glob("*.md"))
    for doc in doc_files:
        if not doc.is_file():
            continue
        rel = str(doc.relative_to(ROOT))
        text = doc.read_text(encoding="utf-8")

        # 1. Check for file:// or hardcoded /Users/<name> paths
        if "file://" in text:
            errors.append(f"{rel}: contains non-portable file:// link")
        for m in HARDCODED_USER_RE.finditer(text):
            errors.append(f"{rel}: contains hardcoded personal path: {m.group(0)}")

        # 2. Check relative markdown links resolve
        for m in LINK_RE.finditer(text):
            target = m.group(1).strip()
            if target.startswith(("http://", "https://", "mailto:")):
                continue
            resolved = (doc.parent / target).resolve()
            if not resolved.exists():
                errors.append(f"{rel}: broken relative link -> {target}")

        # 3. Validate `cloudstore <cmd>` and `python3 cloudstore.py <cmd>` references
        for m in CLOUDSTORE_CMD_RE.finditer(text):
            cmd = m.group(1)
            if cmd not in VALID_CLI_SUBCMDS:
                errors.append(f"{rel}: unknown 'cloudstore {cmd}' command reference")
        for m in PY_CMD_RE.finditer(text):
            cmd = m.group(1)
            if cmd not in VALID_PY_SUBCMDS:
                errors.append(f"{rel}: unknown 'python3 cloudstore.py {cmd}' command reference")

    if errors:
        print("DOCUMENTATION VALIDATION FAILED:", file=sys.stderr)
        for e in errors:
            print(f"  - {e}", file=sys.stderr)
        return 1

    print(f"[PASS] Documentation validation passed ({len(doc_files)} markdown file(s), {len(REQUIRED_DOCS)} required files verified).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
