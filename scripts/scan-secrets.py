#!/usr/bin/env python3
"""Scan repository files for accidental secrets, OAuth tokens, and personal Mac paths."""

from __future__ import annotations

import os
import re
import subprocess
import sys
from pathlib import Path
from typing import List, Tuple

ROOT = Path(__file__).resolve().parent.parent

# High-confidence secret & personal-info patterns
PATTERNS: List[Tuple[str, re.Pattern[str]]] = [
    ("Google OAuth Client Secret", re.compile(r"GOCSPX-[A-Za-z0-9_\-]{20,}")),
    ("Google API Key", re.compile(r"AIza[0-9A-Za-z_\-]{35}")),
    ("Google OAuth Token", re.compile(r"ya29\.[0-9A-Za-z_\-]{20,}")),
    ("GitHub PAT", re.compile(r"\b(ghp_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|gho_[A-Za-z0-9]{30,})\b")),
    ("AWS Access Key", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("Private Key Block", re.compile(r"-----BEGIN (RSA |EC |OPENSSH |PRIVATE )?KEY-----")),
    ("rclone OAuth token JSON", re.compile(r'"refresh_token"\s*:\s*"[^"]{10,}"')),
    ("Hardcoded personal /Users/<name> path", re.compile(r"/Users/(?!<|\$|username\b|yourname\b|you\b)[A-Za-z0-9._-]+/")),
]

# Files exempt from scanning (scanner itself + binary/git internals)
SKIP_FILES = {"scripts/scan-secrets.py"}
SKIP_DIRS = {".git", "__pycache__", ".tmp-test", ".state"}


def candidate_files() -> List[Path]:
    # Prefer git-tracked + untracked-but-not-ignored files when inside a git repo
    if (ROOT / ".git").exists():
        res = subprocess.run(
            ["git", "-C", str(ROOT), "ls-files", "--cached", "--others", "--exclude-standard"],
            text=True,
            capture_output=True,
        )
        if res.returncode == 0:
            return [ROOT / p for p in res.stdout.splitlines() if p and (ROOT / p).is_file()]
    files: List[Path] = []
    for dirpath, dirnames, filenames in os.walk(ROOT):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for fn in filenames:
            files.append(Path(dirpath) / fn)
    return files


def scan() -> int:
    findings: List[str] = []
    files = candidate_files()
    for path in files:
        rel = str(path.relative_to(ROOT))
        if rel in SKIP_FILES:
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        for lineno, line in enumerate(text.splitlines(), 1):
            for label, rx in PATTERNS:
                if rx.search(line):
                    findings.append(f"{rel}:{lineno}: [{label}] {line.strip()[:120]}")
    if findings:
        print("SECRET / PERSONAL-PATH SCAN FAILED:", file=sys.stderr)
        for f in findings:
            print(f"  - {f}", file=sys.stderr)
        return 1
    print(f"[PASS] Secret & personal-path scan clean ({len(files)} file(s) scanned).")
    return 0


if __name__ == "__main__":
    sys.exit(scan())
