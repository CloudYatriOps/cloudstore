#!/usr/bin/env python3
"""Universal Python entrypoint for cloudstore-macos.

Orchestrates the existing Bash 3.2 scripts (bin/cloudstore and scripts/*.sh)
without duplicating their logic. Uses only the Python standard library.
"""

from __future__ import annotations

import argparse
import datetime
import json
import os
import platform
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path
from typing import Dict, List, Optional, Tuple

REPO_NAME = "cloudstore"
DEFAULT_REPO_DESC = (
    "Cross-platform cloud storage toolkit using rclone, with on-demand access, "
    "caching, safe offloading and provider-independent migration."
)
TOOLKIT_ROOT = Path(__file__).resolve().parent
CLI_BIN = TOOLKIT_ROOT / "bin" / "cloudstore"
SCRIPTS_DIR = TOOLKIT_ROOT / "scripts"
EXAMPLE_CONF = TOOLKIT_ROOT / "config" / "cloud-storage.conf.example"
DEFAULT_USER_CONF = Path.home() / ".config" / "cloudstore" / "cloud-storage.conf"
DEFAULT_RCLONE_BIN = Path.home() / ".local" / "bin" / "rclone"
DEFAULT_LAUNCHAGENT = (
    Path.home() / "Library" / "LaunchAgents" / "com.local.cloudstorage.mount.plist"
)
DEFAULT_SYSTEMD_UNIT = (
    Path.home() / ".config" / "systemd" / "user" / "cloudstore-mount.service"
)

SIZE_RE = re.compile(r"^\d+(\.\d+)?[KMGTP]i?[B]?$", re.IGNORECASE)
ALLOWED_PR_PREFIXES = ("feature/", "fix/", "docs/", "chore/", "refactor/", "test/")
PASSTHROUGH_COMMANDS = (
    "mount",
    "unmount",
    "remount",
    "copy",
    "verify",
    "offload",
    "restore",
    "migrate",
    "switch-provider",
    "cache",
    "logs",
    "service",
    "launchagent",
    "test",
)


def active_conf_path(override: Optional[str] = None) -> Path:
    if override:
        return Path(override).expanduser()
    env_conf = os.environ.get("CLOUDSTORE_CONF")
    if env_conf:
        return Path(env_conf).expanduser()
    if DEFAULT_USER_CONF.is_file():
        return DEFAULT_USER_CONF
    local_conf = TOOLKIT_ROOT / "config" / "cloud-storage.conf"
    if local_conf.is_file():
        return local_conf
    return EXAMPLE_CONF


def parse_conf(path: Path) -> Dict[str, str]:
    """Parse simple KEY=\"VALUE\" shell config safely (no eval) and expand ${HOME}/${VAR}."""
    values: Dict[str, str] = {"HOME": str(Path.home())}
    if not path.is_file():
        return values
    line_re = re.compile(r'^([A-Z0-9_]+)=(.*)$')
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        m = line_re.match(line)
        if not m:
            continue
        key, val = m.group(1), m.group(2).strip()
        # Strip inline comments only outside quotes
        if val.startswith('"'):
            end_q = val.find('"', 1)
            val = val[1:end_q] if end_q != -1 else val.strip('"')
        elif val.startswith("'"):
            end_q = val.find("'", 1)
            val = val[1:end_q] if end_q != -1 else val.strip("'")
        else:
            val = val.split("#", 1)[0].strip()

        def repl(match: re.Match[str]) -> str:
            var = match.group(1) or match.group(2)
            return values.get(var, os.environ.get(var, ""))

        val = re.sub(r"\$\{([A-Za-z0-9_]+)\}|\$([A-Za-z0-9_]+)", repl, val)
        values[key] = val
    return values


def update_conf_keys(path: Path, updates: Dict[str, str]) -> None:
    """Update or append KEY=\"VALUE\" entries in a config file cleanly."""
    if not path.is_file():
        path.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(EXAMPLE_CONF, path)
    text = path.read_text(encoding="utf-8")
    for key, val in updates.items():
        if re.search(rf"^{re.escape(key)}=", text, flags=re.M):
            if val.isdigit():
                replacement = f"{key}={val}"
            else:
                replacement = f'{key}="{val}"'
            text = re.sub(
                rf"^{re.escape(key)}=.*$",
                lambda _m, r=replacement: r,
                text,
                flags=re.M,
            )
        else:
            line = f"{key}={val}" if val.isdigit() else f'{key}="{val}"'
            if not text.endswith("\n"):
                text += "\n"
            text += line + "\n"
    path.write_text(text, encoding="utf-8")


def run_cmd(
    cmd: List[str],
    env: Optional[Dict[str, str]] = None,
    check: bool = False,
    capture: bool = False,
) -> subprocess.CompletedProcess[str]:
    merged_env = os.environ.copy()
    if env:
        merged_env.update(env)
    return subprocess.run(
        cmd,
        env=merged_env,
        check=check,
        text=True,
        capture_output=capture,
    )


def run_cli(
    args: List[str],
    conf_path: Optional[Path] = None,
    check: bool = False,
    capture: bool = False,
) -> subprocess.CompletedProcess[str]:
    env = {"CLOUDSTORE_CONF": str(conf_path)} if conf_path else None
    return run_cmd([str(CLI_BIN)] + args, env=env, check=check, capture=capture)


def free_disk_mb(target: Path) -> int:
    p = target
    while not p.exists() and p != p.parent:
        p = p.parent
    usage = shutil.disk_usage(str(p))
    return int(usage.free // (1024 * 1024))


def is_loopback(addr: str) -> bool:
    return (
        addr.startswith("127.0.0.1:")
        or addr.startswith("localhost:")
        or addr.startswith("[::1]:")
    )


def file_mode_octal(path: Path) -> str:
    return oct(stat.S_IMODE(path.stat().st_mode))[2:]


def detect_platform() -> Tuple[str, str, str]:
    sys_name = platform.system()
    arch = platform.machine()
    if sys_name == "Darwin":
        return sys_name, platform.mac_ver()[0], arch
    if sys_name == "Linux":
        os_release = Path("/etc/os-release")
        distro = "Linux"
        if os_release.is_file():
            for line in os_release.read_text(encoding="utf-8", errors="ignore").splitlines():
                if line.startswith("PRETTY_NAME="):
                    distro = line.split("=", 1)[1].strip().strip('"')
                    break
        return sys_name, distro, arch
    return sys_name, "", arch


def effective_mount_mode(cfg: Dict[str, str], sys_name: str) -> str:
    raw = cfg.get("MOUNT_MODE", "auto").strip().lower()
    if raw == "auto":
        return "nfsmount" if sys_name == "Darwin" else "fuse"
    return raw


def check_system_prereqs(sys_name: str) -> Tuple[List[str], List[str]]:
    """Return (missing_required, install_hints) for the current OS."""
    missing: List[str] = []
    hints: List[str] = []
    common = ["bash", "curl", "unzip"]
    for t in common:
        if shutil.which(t) is None:
            missing.append(t)
    if shutil.which("sha256sum") is None and shutil.which("shasum") is None:
        missing.append("sha256sum/shasum")

    if sys_name == "Darwin":
        for t in ("plutil", "/sbin/mount_nfs", "/sbin/umount"):
            if shutil.which(t) is None and not Path(t).is_file():
                missing.append(t)
        if missing:
            hints.append("macOS built-in tools should already be present; verify PATH includes /sbin and /usr/bin.")
    elif sys_name == "Linux":
        if shutil.which("fusermount3") is None and shutil.which("fusermount") is None:
            missing.append("fuse3 (fusermount3)")
            hints.append("Ubuntu/Debian: sudo apt update && sudo apt install -y fuse3 curl unzip")
            hints.append("Fedora/RHEL:   sudo dnf install -y fuse3 curl unzip")
            hints.append("Arch Linux:    sudo pacman -S fuse3 curl unzip")
    return missing, hints


def is_valid_size_suffix(value: str) -> bool:
    return bool(SIZE_RE.match(value.strip()))


def prompt_with_default(question: str, default: str, non_interactive: bool) -> str:
    if non_interactive or not sys.stdin.isatty():
        return default
    ans = input(f"{question} [{default}]: ").strip()
    return ans if ans else default


def prompt_yes_no(question: str, default: bool, non_interactive: bool) -> bool:
    if non_interactive or not sys.stdin.isatty():
        return default
    hint = "Y/n" if default else "y/N"
    ans = input(f"{question} [{hint}]: ").strip().lower()
    if not ans:
        return default
    return ans in ("y", "yes")


def remote_exists(rclone_bin: Path, rclone_conf: Path, name: str) -> bool:
    if not rclone_bin.is_file() or not rclone_conf.is_file():
        return False
    res = run_cmd(
        [str(rclone_bin), "--config", str(rclone_conf), "listremotes"],
        capture=True,
    )
    if res.returncode != 0:
        return False
    return f"{name.rstrip(':')}:" in [line.strip() for line in res.stdout.splitlines()]


def sample_verify_remote(rclone_bin: Path, rclone_conf: Path, target_spec: str) -> bool:
    """Upload a tiny temp sample file, verify checksum/size, download back, verify bytes, clean up."""
    ts = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    fname = f".cloudstore-setup-verify-{ts}.txt"
    payload = f"cloudstore-verify {ts} ok\n".encode("utf-8")
    with tempfile.TemporaryDirectory(prefix="cloudstore-verify-") as tmp:
        local_up = Path(tmp) / fname
        local_dn = Path(tmp) / f"dl-{fname}"
        local_up.write_bytes(payload)
        remote_file = f"{target_spec}{fname}" if target_spec.endswith(":") else f"{target_spec}/{fname}"
        try:
            up = run_cmd(
                [str(rclone_bin), "--config", str(rclone_conf), "copyto", str(local_up), remote_file],
                capture=True,
            )
            if up.returncode != 0:
                print(f"  [FAIL] Sample upload failed: {up.stderr.strip()}")
                return False
            dn = run_cmd(
                [str(rclone_bin), "--config", str(rclone_conf), "copyto", remote_file, str(local_dn)],
                capture=True,
            )
            if dn.returncode != 0:
                print(f"  [FAIL] Sample download failed: {dn.stderr.strip()}")
                return False
            if local_dn.read_bytes() != payload:
                print("  [FAIL] Downloaded sample bytes did not match uploaded payload!")
                return False
            print("  [OK] Sample upload/download round-trip verified byte-for-byte.")
            return True
        finally:
            run_cmd(
                [str(rclone_bin), "--config", str(rclone_conf), "deletefile", remote_file],
                capture=True,
            )


def cmd_doctor(args: argparse.Namespace) -> int:
    conf_path = active_conf_path(args.config)
    cfg = parse_conf(conf_path)
    checks: List[Dict[str, str]] = []

    def add(name: str, status: str, detail: str) -> None:
        checks.append({"name": name, "status": status, "detail": detail})

    # 1. Platform
    sys_name, os_ver, arch = detect_platform()
    mount_mode = effective_mount_mode(cfg, sys_name)
    if sys_name == "Darwin":
        add("platform", "OK", f"macOS {os_ver} ({arch}) — mount mode: {mount_mode}")
    elif sys_name == "Linux":
        add("platform", "OK", f"{os_ver} ({arch}) — mount mode: {mount_mode}")
    else:
        add("platform", "WARN", f"{sys_name} ({arch}) — unsupported platform (targets macOS & Linux)")

    # 2. Required system tools
    missing, hints = check_system_prereqs(sys_name)
    if missing:
        detail = f"Missing required tools: {', '.join(missing)}"
        if hints:
            detail += f" | Hint: {hints[0]}"
        add("system_tools", "FAIL", detail)
    else:
        extra = "no Homebrew needed" if sys_name == "Darwin" else "FUSE3 + core tools present"
        add("system_tools", "OK", f"All required tools present ({extra})")

    # 3. Bash 3.2 syntax check
    bash_files = [CLI_BIN] + sorted((TOOLKIT_ROOT / "lib").glob("*.sh")) + sorted(SCRIPTS_DIR.glob("*.sh"))
    syntax_errs = []
    for bf in bash_files:
        r = run_cmd(["/bin/bash", "-n", str(bf)], capture=True)
        if r.returncode != 0:
            syntax_errs.append(bf.name)
    if syntax_errs:
        add("bash_syntax", "FAIL", f"Syntax errors in: {', '.join(syntax_errs)}")
    else:
        add("bash_syntax", "OK", f"All {len(bash_files)} shell scripts passed /bin/bash -n")

    # 4. rclone binary
    rclone_bin = Path(cfg.get("RCLONE_BIN", str(DEFAULT_RCLONE_BIN)))
    if rclone_bin.is_file() and os.access(rclone_bin, os.X_OK):
        ver = run_cmd([str(rclone_bin), "version"], capture=True).stdout.splitlines()
        add("rclone", "OK", f"{rclone_bin} ({ver[0] if ver else 'unknown'})")
    else:
        add("rclone", "FAIL", f"Not found at {rclone_bin}. Run: python3 cloudstore.py setup")

    # 5. Config file & values validation
    if conf_path == EXAMPLE_CONF:
        add("user_config", "WARN", f"Using example defaults ({EXAMPLE_CONF}); run setup to create user config")
    else:
        add("user_config", "OK", f"Active config: {conf_path}")

    cache_max = cfg.get("VFS_CACHE_MAX_SIZE", "1G")
    cache_floor = cfg.get("VFS_CACHE_MIN_FREE_SPACE", "2G")
    if is_valid_size_suffix(cache_max) and is_valid_size_suffix(cache_floor):
        add("cache_config", "OK", f"max={cache_max}, min_free_floor={cache_floor}, max_age={cfg.get('VFS_CACHE_MAX_AGE', '1h')}")
    else:
        add("cache_config", "FAIL", f"Invalid size suffix in cache config (max={cache_max}, floor={cache_floor})")

    try:
        min_free_mb = int(cfg.get("MIN_LOCAL_FREE_MB", "1536"))
        add("min_local_free_mb", "OK" if min_free_mb >= 256 else "WARN", f"{min_free_mb} MiB safety reserve")
    except ValueError:
        min_free_mb = 1536
        add("min_local_free_mb", "FAIL", f"Invalid integer: {cfg.get('MIN_LOCAL_FREE_MB')}")

    # 6. Localhost-only bindings (security)
    nfs_addr = cfg.get("NFS_BIND_ADDR", "127.0.0.1:0")
    rc_addr = cfg.get("RC_ADDR", "127.0.0.1:5572")
    if mount_mode == "nfsmount":
        if is_loopback(nfs_addr) and is_loopback(rc_addr):
            add("loopback_binding", "OK", f"NFS={nfs_addr}, RC={rc_addr} (localhost-only)")
        else:
            add("loopback_binding", "FAIL", f"Non-loopback binding detected: NFS={nfs_addr}, RC={rc_addr}")
    else:
        if is_loopback(rc_addr):
            add("loopback_binding", "OK", f"FUSE mount (no NFS socket), RC={rc_addr} (localhost-only)")
        else:
            add("loopback_binding", "FAIL", f"Non-loopback RC binding detected: RC={rc_addr}")

    # 7. Free SSD space
    cache_dir = Path(cfg.get("VFS_CACHE_DIR", str(Path.home() / ".local/state/cloudstore/vfs-cache")))
    avail_mb = free_disk_mb(cache_dir)
    if avail_mb >= min_free_mb:
        add("disk_space", "OK", f"{avail_mb} MiB free (guardrail: {min_free_mb} MiB)")
    else:
        add("disk_space", "WARN", f"Low disk space: {avail_mb} MiB free (guardrail: {min_free_mb} MiB)")

    # 8. Credential file permissions
    rclone_conf = Path(cfg.get("RCLONE_CONFIG", str(Path.home() / ".config/rclone/rclone.conf")))
    if rclone_conf.is_file():
        mode = file_mode_octal(rclone_conf)
        if mode == "600":
            add("rclone_conf_perms", "OK", f"{rclone_conf} (mode 0600)")
        else:
            add("rclone_conf_perms", "WARN", f"{rclone_conf} mode is {mode}; recommend chmod 600")
    else:
        add("rclone_conf_perms", "WARN", f"{rclone_conf} not created yet (remote unconfigured)")

    rc_env = Path(cfg.get("RC_ENV_FILE", str(Path.home() / ".local/state/cloudstore/rc.env")))
    if rc_env.is_file():
        mode = file_mode_octal(rc_env)
        add("rc_env_perms", "OK" if mode == "600" else "WARN", f"{rc_env} (mode {mode})")

    # 9. Remote configured check
    provider_remote = cfg.get("PROVIDER_REMOTE", "gdrive")
    primary_alias = cfg.get("PRIMARY_ALIAS", "cloudprimary")
    if rclone_bin.is_file() and rclone_conf.is_file():
        if remote_exists(rclone_bin, rclone_conf, primary_alias):
            add("primary_remote", "OK", f"Alias '{primary_alias}:' configured")
        elif remote_exists(rclone_bin, rclone_conf, provider_remote):
            add("primary_remote", "OK", f"Remote '{provider_remote}:' configured")
        else:
            add("primary_remote", "WARN", f"Neither '{primary_alias}:' nor '{provider_remote}:' configured yet")
    else:
        add("primary_remote", "WARN", "Cannot inspect remotes until rclone and rclone.conf exist")

    # 10. Dirty cache metadata check
    meta_dir = cache_dir / "vfsMeta"
    dirty_count = 0
    if meta_dir.is_dir():
        for root, _, files in os.walk(meta_dir):
            for fn in files:
                try:
                    data = json.loads((Path(root) / fn).read_text(encoding="utf-8"))
                    if data.get("Dirty") is True:
                        dirty_count += 1
                except Exception:
                    pass
    add("dirty_cache", "OK" if dirty_count == 0 else "WARN", f"{dirty_count} un-uploaded (dirty) cached file(s)")

    # 11. Platform-native startup service check
    if sys_name == "Darwin":
        if DEFAULT_LAUNCHAGENT.is_file():
            lint = run_cmd(["/usr/bin/plutil", "-lint", str(DEFAULT_LAUNCHAGENT)], capture=True)
            add("startup_service", "OK" if lint.returncode == 0 else "FAIL", f"LaunchAgent {DEFAULT_LAUNCHAGENT} ({'valid' if lint.returncode == 0 else 'invalid'})")
        else:
            add("startup_service", "WARN", "macOS LaunchAgent not installed (optional: python3 cloudstore.py service install)")
    elif sys_name == "Linux":
        if DEFAULT_SYSTEMD_UNIT.is_file():
            add("startup_service", "OK", f"systemd user unit {DEFAULT_SYSTEMD_UNIT} installed")
        else:
            add("startup_service", "WARN", "Linux systemd user unit not installed (optional: python3 cloudstore.py service install)")
    else:
        add("startup_service", "WARN", "Startup service check unavailable for this OS")

    has_fail = any(c["status"] == "FAIL" for c in checks)
    if args.json:
        print(json.dumps({"ok": not has_fail, "checks": checks}, indent=2))
    else:
        print("=== cloudstore doctor ===")
        for c in checks:
            print(f"[{c['status']:4s}] {c['name']}: {c['detail']}")
        print("")
        print("Result: FAIL (resolve errors above)" if has_fail else "Result: HEALTHY (review any WARNs above)")
    return 1 if has_fail else 0


def cmd_setup(args: argparse.Namespace) -> int:
    print(f"=== {REPO_NAME} Setup Wizard ===")
    non_int = args.non_interactive
    conf_path = Path(args.config).expanduser() if args.config else DEFAULT_USER_CONF

    # Step 1: Detect OS & CPU
    sys_name, os_ver, arch = detect_platform()
    print(f"[1/11] Platform detected: {sys_name} — {os_ver} ({arch})")
    if sys_name not in ("Darwin", "Linux"):
        print("       WARNING: This toolkit officially targets macOS and Linux.")

    # Step 2: Check disk space & OS-specific prerequisites
    avail_mb = free_disk_mb(Path.home())
    print(f"[2/11] Local free SSD space: {avail_mb} MiB")
    missing, hints = check_system_prereqs(sys_name)
    if missing:
        print(f"ERROR: Missing required prerequisites: {', '.join(missing)}", file=sys.stderr)
        for h in hints:
            print(f"       {h}", file=sys.stderr)
        return 1
    if avail_mb < 256:
        print("ERROR: Less than 256 MiB free SSD space. Free space before setup.", file=sys.stderr)
        return 1

    # Step 3: Install or validate rclone (no Homebrew)
    print("[3/11] Checking rclone binary (Homebrew-free)...")
    if not DEFAULT_RCLONE_BIN.is_file():
        res = run_cmd([str(SCRIPTS_DIR / "install-rclone.sh")])
        if res.returncode != 0:
            return res.returncode
    else:
        ver = run_cmd([str(DEFAULT_RCLONE_BIN), "version"], capture=True).stdout.splitlines()
        print(f"       Already installed: {DEFAULT_RCLONE_BIN} ({ver[0] if ver else 'unknown'})")

    # Step 4: Create required directories and user config (idempotent)
    conf_path.parent.mkdir(parents=True, exist_ok=True)
    if not conf_path.is_file():
        shutil.copy2(EXAMPLE_CONF, conf_path)
        print(f"[4/11] Created user config: {conf_path}")
    else:
        print(f"[4/11] Preserving existing user config: {conf_path}")

    cfg = parse_conf(conf_path)
    cache_dir = Path(cfg.get("VFS_CACHE_DIR", str(Path.home() / ".local/state/cloudstore/vfs-cache")))
    log_dir = Path(cfg.get("LOG_DIR", str(Path.home() / ".local/state/cloudstore/logs")))
    mount_point = Path(cfg.get("MOUNT_POINT", str(Path.home() / "CloudDrive")))
    rclone_conf = Path(cfg.get("RCLONE_CONFIG", str(Path.home() / ".config/rclone/rclone.conf")))
    for d in (cache_dir, log_dir, mount_point, rclone_conf.parent):
        d.mkdir(parents=True, exist_ok=True)

    # Step 8 values collected cleanly before saving config
    provider_remote = args.remote or cfg.get("PROVIDER_REMOTE", "gdrive")
    remote_root = args.remote_root if args.remote_root is not None else cfg.get("REMOTE_ROOT", "MacStorage")
    primary_alias = cfg.get("PRIMARY_ALIAS", "cloudprimary")

    # Step 5 & 6: Guide Google Drive OAuth & configure remote
    print(f"[5/11] Google Drive OAuth remote check: '{provider_remote}'")
    if remote_exists(DEFAULT_RCLONE_BIN, rclone_conf, provider_remote):
        print(f"       Remote '{provider_remote}' already exists in {rclone_conf}.")
    else:
        print("       Tip: For best API speed/quotas, create a personal Google Cloud OAuth Client ID")
        print("       and publish the OAuth screen to Production (see docs/INSTALLATION.md).")
        if prompt_yes_no(f"       Configure remote '{provider_remote}' interactively now?", False, non_int):
            run_cmd([str(DEFAULT_RCLONE_BIN), "--config", str(rclone_conf), "config"])
        else:
            print(f"       Skipped OAuth for now. Run later: {DEFAULT_RCLONE_BIN} config")

    if rclone_conf.is_file():
        os.chmod(rclone_conf, 0o600)

    print(f"[6/11] Configuring provider-agnostic alias '{primary_alias}'...")
    if remote_exists(DEFAULT_RCLONE_BIN, rclone_conf, provider_remote):
        target_spec = f"{provider_remote}:{remote_root}" if remote_root else f"{provider_remote}:"
        if remote_exists(DEFAULT_RCLONE_BIN, rclone_conf, primary_alias):
            run_cmd(
                [str(DEFAULT_RCLONE_BIN), "--config", str(rclone_conf), "config", "update", primary_alias, "remote", target_spec, "--non-interactive"],
                capture=True,
            )
        else:
            run_cmd(
                [str(DEFAULT_RCLONE_BIN), "--config", str(rclone_conf), "config", "create", primary_alias, "alias", f"remote={target_spec}", "--non-interactive"],
                capture=True,
            )
        print(f"       Alias ready: {primary_alias}: -> {target_spec}")
    else:
        print("       Deferred alias creation until remote is configured.")

    # Step 7: Mount path, backend mode & loopback check
    mount_point_str = prompt_with_default("[7/11] Local mount point", str(mount_point), non_int)
    Path(mount_point_str).expanduser().mkdir(parents=True, exist_ok=True)
    mount_mode = effective_mount_mode(cfg, sys_name)
    nfs_addr = cfg.get("NFS_BIND_ADDR", "127.0.0.1:0")
    if not is_loopback(nfs_addr):
        nfs_addr = "127.0.0.1:0"
    if mount_mode == "nfsmount":
        print(f"       Mount point: {mount_point_str} (mode: nfsmount, NFS bind: {nfs_addr} localhost-only)")
    else:
        print(f"       Mount point: {mount_point_str} (mode: fuse / FUSE3)")

    # Step 8: Cache & free-space reserve configuration
    cache_max = args.cache_max_size or prompt_with_default(
        "[8/11] VFS cache soft target (e.g. 512M, 1G, 2G)",
        cfg.get("VFS_CACHE_MAX_SIZE", "1G"),
        non_int,
    )
    min_floor = args.min_free_space or prompt_with_default(
        "       Minimum free disk floor for rclone eviction (e.g. 2G)",
        cfg.get("VFS_CACHE_MIN_FREE_SPACE", "2G"),
        non_int,
    )
    min_free_mb = args.min_local_free_mb or prompt_with_default(
        "       Command safety reserve in MiB (e.g. 1536)",
        cfg.get("MIN_LOCAL_FREE_MB", "1536"),
        non_int,
    )
    if not is_valid_size_suffix(cache_max) or not is_valid_size_suffix(min_floor):
        print(f"ERROR: Invalid size suffix (cache={cache_max}, floor={min_floor}).", file=sys.stderr)
        return 1
    if not str(min_free_mb).isdigit():
        print(f"ERROR: MIN_LOCAL_FREE_MB must be an integer (got {min_free_mb}).", file=sys.stderr)
        return 1

    update_conf_keys(
        conf_path,
        {
            "PROVIDER_REMOTE": provider_remote,
            "REMOTE_ROOT": remote_root,
            "MOUNT_POINT": mount_point_str,
            "NFS_BIND_ADDR": nfs_addr,
            "VFS_CACHE_MAX_SIZE": cache_max,
            "VFS_CACHE_MIN_FREE_SPACE": min_floor,
            "MIN_LOCAL_FREE_MB": str(min_free_mb),
        },
    )
    print(f"       Saved settings to {conf_path}")

    # Step 9: Auto-mount startup service (LaunchAgent on macOS, systemd user unit on Linux)
    svc_label = "macOS LaunchAgent" if sys_name == "Darwin" else "Linux systemd user service"
    print(f"[9/11] Automatic mount at login ({svc_label})")
    if args.skip_launchagent:
        print("       Skipped (--skip-launchagent).")
    elif remote_exists(DEFAULT_RCLONE_BIN, rclone_conf, provider_remote):
        if prompt_yes_no(f"       Install/update {svc_label} now?", False, non_int):
            run_cli(["service", "install"], conf_path=conf_path)
        else:
            print("       Skipped. Install later with: python3 cloudstore.py service install")
    else:
        print("       Deferred until remote is configured.")

    # Step 10: Sample upload/download verification
    print("[10/11] Sample upload/download verification")
    if args.skip_sample_verify:
        print("        Skipped (--skip-sample-verify).")
    elif remote_exists(DEFAULT_RCLONE_BIN, rclone_conf, primary_alias):
        if prompt_yes_no("        Run tiny sample round-trip verification now?", True, non_int):
            sample_verify_remote(DEFAULT_RCLONE_BIN, rclone_conf, f"{primary_alias}:")
        else:
            print("        Skipped.")
    else:
        print("        Skipped (remote not yet configured). Run 'python3 cloudstore.py test' for isolated local tests.")

    # Step 11: Final health & storage status
    print("[11/11] Final health and storage status:")
    print("")
    run_cli(["status"], conf_path=conf_path)
    return 0


def cmd_update(args: argparse.Namespace) -> int:
    conf_path = active_conf_path(args.config)
    cfg = parse_conf(conf_path)
    rclone_bin = Path(cfg.get("RCLONE_BIN", str(DEFAULT_RCLONE_BIN)))
    current = "not installed"
    if rclone_bin.is_file():
        lines = run_cmd([str(rclone_bin), "version"], capture=True).stdout.splitlines()
        if lines:
            current = lines[0].split()[-1]

    print(f"Current rclone version: {current}")
    try:
        with urllib.request.urlopen("https://downloads.rclone.org/version.txt", timeout=10) as resp:
            latest = resp.read().decode("utf-8").strip().split()[-1]
    except Exception as exc:
        print(f"ERROR: Could not check latest rclone version: {exc}", file=sys.stderr)
        return 1

    print(f"Latest rclone version:  {latest}")
    if current == latest:
        print("rclone is already up to date.")
        return 0
    if args.check_only:
        print(f"Update available: {current} -> {latest} (run without --check-only to install).")
        return 0
    print(f"Updating rclone {current} -> {latest} (checksum-verified, no Homebrew)...")
    res = run_cmd(
        [str(SCRIPTS_DIR / "install-rclone.sh")],
        env={"FORCE": "true", "INSTALL_DIR": str(rclone_bin.parent)},
    )
    return res.returncode


def cmd_uninstall(args: argparse.Namespace) -> int:
    """Safe uninstall: NEVER deletes cloud data, rclone.conf, or personal files."""
    conf_path = active_conf_path(args.config)
    cfg = parse_conf(conf_path)
    print("=== cloudstore Safe Uninstall ===")
    print("Cloud data, rclone.conf (OAuth remotes), and personal files will NOT be deleted.")

    if not args.yes and sys.stdin.isatty():
        if not prompt_yes_no("Proceed with removing LaunchAgent and clean VFS cache?", False, False):
            print("Aborted.")
            return 0

    # 1. Safely unmount (blocks if uploads pending!)
    if CLI_BIN.is_file():
        res = run_cli(["unmount"], conf_path=conf_path)
        if res.returncode != 0:
            print("ERROR: Unmount refused (pending uploads?). Wait for uploads to complete first.", file=sys.stderr)
            return res.returncode

    # 2. Remove platform-native startup service (LaunchAgent or systemd user unit)
    sys_name, _, _ = detect_platform()
    if sys_name == "Darwin" and DEFAULT_LAUNCHAGENT.is_file():
        run_cli(["service", "uninstall"], conf_path=conf_path)
    elif sys_name == "Linux" and DEFAULT_SYSTEMD_UNIT.is_file():
        run_cli(["service", "uninstall"], conf_path=conf_path)
    else:
        print("Startup service not installed.")

    # 3. Safely purge clean VFS cache (blocks if dirty files exist!)
    purge_res = run_cli(["cache", "purge"], conf_path=conf_path)
    if purge_res.returncode != 0:
        print("ERROR: Cache purge refused (dirty/un-uploaded files remain). Uninstall stopped safely.", file=sys.stderr)
        return purge_res.returncode

    # 4. Optional config / binary removal (explicit flags only)
    if args.remove_config and conf_path.is_file() and conf_path != EXAMPLE_CONF:
        conf_path.unlink()
        print(f"Removed config file: {conf_path}")
    if args.remove_rclone:
        rclone_bin = Path(cfg.get("RCLONE_BIN", str(DEFAULT_RCLONE_BIN)))
        if rclone_bin.is_file():
            rclone_bin.unlink()
            print(f"Removed rclone binary: {rclone_bin}")

    print("Uninstall complete. Your cloud data and personal files are untouched.")
    return 0


def current_git_branch() -> str:
    res = run_cmd(["git", "-C", str(TOOLKIT_ROOT), "rev-parse", "--abbrev-ref", "HEAD"], capture=True)
    return res.stdout.strip() if res.returncode == 0 else ""


def ensure_gh_available() -> bool:
    if shutil.which("gh") is None:
        print("ERROR: GitHub CLI ('gh') is not installed.", file=sys.stderr)
        return False
    res = run_cmd(["gh", "auth", "status"], capture=True)
    if res.returncode != 0:
        print("ERROR: GitHub CLI is not authenticated. Run: gh auth login", file=sys.stderr)
        return False
    return True


def cmd_github_status(args: argparse.Namespace) -> int:
    if not ensure_gh_available():
        return 1
    repo = args.repo
    if not repo:
        res = run_cmd(["gh", "repo", "view", "--json", "nameWithOwner", "-q", ".nameWithOwner"], capture=True)
        if res.returncode != 0:
            print("ERROR: Specify --repo owner/name or run inside a cloned GitHub repo.", file=sys.stderr)
            return 1
        repo = res.stdout.strip()
    info = run_cmd(
        ["gh", "api", f"repos/{repo}", "--jq", "{name:.full_name,visibility:.visibility,default_branch:.default_branch,topics:.topics,url:.html_url}"],
        capture=True,
    )
    print("=== Repository ===")
    print(info.stdout.strip() if info.returncode == 0 else info.stderr.strip())
    print("=== Main Branch Protection ===")
    prot = run_cmd(["gh", "api", f"repos/{repo}/branches/main/protection"], capture=True)
    print(prot.stdout.strip() if prot.returncode == 0 else prot.stderr.strip())
    print("=== Repository Rulesets ===")
    rules = run_cmd(["gh", "api", f"repos/{repo}/rulesets"], capture=True)
    print(rules.stdout.strip() if rules.returncode == 0 else rules.stderr.strip())
    return 0


def cmd_github_init(args: argparse.Namespace) -> int:
    """Create a PUBLIC GitHub repository safely (no force-push, no secret leaks)."""
    if not ensure_gh_available():
        return 1
    if not args.dry_run:
        # Always run secret scanner before creating/pushing
        scan = run_cmd([sys.executable, str(SCRIPTS_DIR / "scan-secrets.py")], capture=False)
        if scan.returncode != 0:
            print("ERROR: Secret scan failed! Aborting GitHub publication.", file=sys.stderr)
            return 1

    name = args.name or REPO_NAME
    desc = args.description or DEFAULT_REPO_DESC
    topics = [t.strip() for t in (args.topics or "macos,linux,rclone,google-drive,cloud-storage,backup,storage-management").split(",") if t.strip()]

    if args.dry_run:
        print(f"DRY RUN: Would create PUBLIC GitHub repo '{name}'")
        print(f"  Description: {desc}")
        print(f"  Topics: {', '.join(topics)}")
        print("  Would push initial 'main' branch (no --force) and apply branch protection.")
        return 0

    # Check if remote origin already exists
    origin_check = run_cmd(["git", "-C", str(TOOLKIT_ROOT), "remote", "get-url", "origin"], capture=True)
    if origin_check.returncode == 0:
        print(f"ERROR: Git remote 'origin' already configured ({origin_check.stdout.strip()}). Refusing to overwrite.", file=sys.stderr)
        return 1

    create_cmd = [
        "gh", "repo", "create", name,
        "--public",
        "--description", desc,
        "--source", str(TOOLKIT_ROOT),
        "--remote", "origin",
        "--push",
    ]
    res = run_cmd(create_cmd)
    if res.returncode != 0:
        return res.returncode

    # Resolve full owner/name and apply topics
    full_res = run_cmd(["gh", "repo", "view", name, "--json", "nameWithOwner", "-q", ".nameWithOwner"], capture=True)
    full_name = full_res.stdout.strip()
    if full_name and topics:
        topic_args = []
        for t in topics:
            topic_args.extend(["--add-topic", t])
        run_cmd(["gh", "repo", "edit", full_name] + topic_args)
    print(f"Created PUBLIC repo: https://github.com/{full_name}")
    print("Next step: Apply branch protection rules on 'main' (see docs/GITHUB_SETUP.md).")
    return 0


def cmd_github_pr(args: argparse.Namespace) -> int:
    """Enforce feature-branch PR workflow. Never commits to main, force-pushes, approves, or merges."""
    branch = current_git_branch()
    if not branch:
        print("ERROR: Not inside a git repository.", file=sys.stderr)
        return 1
    if branch in ("main", "master"):
        print(f"ERROR: Refusing to open a PR directly from protected branch '{branch}'. Create a feature branch first (e.g. feature/my-change).", file=sys.stderr)
        return 1
    if not branch.startswith(ALLOWED_PR_PREFIXES):
        print(f"ERROR: Branch '{branch}' should start with one of: {', '.join(ALLOWED_PR_PREFIXES)}", file=sys.stderr)
        return 1

    if args.dry_run:
        print(f"DRY RUN: Would scan secrets, push branch '{branch}' (no --force), and create PR '{args.title}'.")
        return 0

    if not ensure_gh_available():
        return 1

    scan = run_cmd([sys.executable, str(SCRIPTS_DIR / "scan-secrets.py")], capture=False)
    if scan.returncode != 0:
        print("ERROR: Secret scan failed! Aborting PR creation.", file=sys.stderr)
        return 1

    push = run_cmd(["git", "-C", str(TOOLKIT_ROOT), "push", "-u", "origin", branch])
    if push.returncode != 0:
        return push.returncode

    pr_cmd = [
        "gh", "pr", "create",
        "--base", "main",
        "--head", branch,
        "--title", args.title,
        "--body", args.body or "Summary of changes.\n\n(Created via `cloudstore.py github-pr`; requires review & passing checks before merge.)",
    ]
    return run_cmd(pr_cmd).returncode


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="cloudstore.py",
        description=f"Universal automation entrypoint for {REPO_NAME}.",
    )
    p.add_argument("--config", help="Override path to cloud-storage.conf")
    sub = p.add_subparsers(dest="command", required=True)

    sp_setup = sub.add_parser("setup", help="Run idempotent 11-step setup wizard")
    sp_setup.add_argument("--non-interactive", action="store_true")
    sp_setup.add_argument("--remote", help="Underlying rclone remote name (default: gdrive)")
    sp_setup.add_argument("--remote-root", help="Remote root subfolder (default: MacStorage)")
    sp_setup.add_argument("--cache-max-size", help="VFS cache soft target (e.g. 1G)")
    sp_setup.add_argument("--min-free-space", help="VFS min free floor (e.g. 2G)")
    sp_setup.add_argument("--min-local-free-mb", help="Command safety reserve in MiB")
    sp_setup.add_argument("--skip-launchagent", action="store_true")
    sp_setup.add_argument("--skip-sample-verify", action="store_true")
    sp_setup.set_defaults(func=cmd_setup)

    sp_status = sub.add_parser("status", help="Show mount, cache, and health status")
    sp_status.set_defaults(func=lambda a: run_cli(["status"], conf_path=active_conf_path(a.config) if a.config else None).returncode)

    sp_doc = sub.add_parser("doctor", help="Run comprehensive health, config, and security diagnostics")
    sp_doc.add_argument("--json", action="store_true", help="Output JSON report")
    sp_doc.set_defaults(func=cmd_doctor)

    sp_upd = sub.add_parser("update", help="Check or update checksum-verified rclone (no Homebrew)")
    sp_upd.add_argument("--check-only", action="store_true")
    sp_upd.set_defaults(func=cmd_update)

    sp_uni = sub.add_parser("uninstall", help="Safely remove LaunchAgent and clean cache (never deletes cloud/personal data)")
    sp_uni.add_argument("--remove-config", action="store_true", help="Also remove local cloud-storage.conf")
    sp_uni.add_argument("--remove-rclone", action="store_true", help="Also remove ~/.local/bin/rclone")
    sp_uni.add_argument("--yes", action="store_true", help="Skip confirmation prompt")
    sp_uni.set_defaults(func=cmd_uninstall)

    sp_ghs = sub.add_parser("github-status", help="Inspect GitHub repository visibility and branch protection")
    sp_ghs.add_argument("--repo", help="GitHub repo (owner/name)")
    sp_ghs.set_defaults(func=cmd_github_status)

    sp_ghi = sub.add_parser("github-init", help="Create PUBLIC GitHub repository safely (with secret scan)")
    sp_ghi.add_argument("--name", default=REPO_NAME)
    sp_ghi.add_argument("--description")
    sp_ghi.add_argument("--topics")
    sp_ghi.add_argument("--dry-run", action="store_true")
    sp_ghi.set_defaults(func=cmd_github_init)

    sp_ghp = sub.add_parser("github-pr", help="Push current feature branch (no force) and open a PR to main")
    sp_ghp.add_argument("--title", required=True)
    sp_ghp.add_argument("--body", default="")
    sp_ghp.add_argument("--dry-run", action="store_true")
    sp_ghp.set_defaults(func=cmd_github_pr)

    return p


def main(argv: Optional[List[str]] = None) -> int:
    raw = list(sys.argv[1:] if argv is None else argv)
    # Forward operational commands directly to bin/cloudstore without re-implementing them
    if raw and raw[0] in PASSTHROUGH_COMMANDS:
        return run_cli(raw).returncode
    parser = build_parser()
    args = parser.parse_args(raw)
    return int(args.func(args))


if __name__ == "__main__":
    sys.exit(main())
