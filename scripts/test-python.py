#!/usr/bin/env python3
"""Unit and integration tests for cloudstore.py (stdlib unittest, fully isolated)."""

from __future__ import annotations

import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

import cloudstore  # noqa: E402


class TestCloudstoreHelpers(unittest.TestCase):
    def test_size_suffix_validation(self) -> None:
        for ok in ("512M", "1G", "2GiB", "1.5G", "100K", "10T"):
            self.assertTrue(cloudstore.is_valid_size_suffix(ok), ok)
        for bad in ("", "10", "abc", "-1G", "1X", "1 G"):
            self.assertFalse(cloudstore.is_valid_size_suffix(bad), bad)

    def test_loopback_validation(self) -> None:
        self.assertTrue(cloudstore.is_loopback("127.0.0.1:0"))
        self.assertTrue(cloudstore.is_loopback("127.0.0.1:5572"))
        self.assertTrue(cloudstore.is_loopback("localhost:5572"))
        self.assertTrue(cloudstore.is_loopback("[::1]:5572"))
        self.assertFalse(cloudstore.is_loopback("0.0.0.0:5572"))
        self.assertFalse(cloudstore.is_loopback(":5572"))
        self.assertFalse(cloudstore.is_loopback("192.168.1.10:2049"))

    def test_parse_and_update_conf(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            conf = Path(tmp) / "cloud-storage.conf"
            shutil.copy2(cloudstore.EXAMPLE_CONF, conf)
            cfg = cloudstore.parse_conf(conf)
            self.assertEqual(cfg["PROVIDER_REMOTE"], "gdrive")
            self.assertEqual(cfg["VFS_CACHE_MAX_SIZE"], "1G")
            self.assertEqual(cfg["NFS_BIND_ADDR"], "127.0.0.1:0")
            self.assertEqual(cfg["MIN_LOCAL_FREE_MB"], "1536")

            cloudstore.update_conf_keys(
                conf,
                {"VFS_CACHE_MAX_SIZE": "2G", "MIN_LOCAL_FREE_MB": "2048", "NEW_KEY": "ok"},
            )
            cfg2 = cloudstore.parse_conf(conf)
            self.assertEqual(cfg2["VFS_CACHE_MAX_SIZE"], "2G")
            self.assertEqual(cfg2["MIN_LOCAL_FREE_MB"], "2048")
            self.assertEqual(cfg2["NEW_KEY"], "ok")


class TestCloudstoreCLI(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp(prefix="cloudstore-py-test-"))
        self.conf = self.tmp / "cloud-storage.conf"
        self.state = self.tmp / "state"
        self.cache = self.state / "vfs-cache"
        self.logs = self.state / "logs"
        self.mount = self.tmp / "CloudDrive"
        self.rclone_conf = self.tmp / "rclone.conf"
        self.mock_remote = self.tmp / "mock-remote"
        for d in (self.cache, self.logs, self.mount, self.mock_remote):
            d.mkdir(parents=True, exist_ok=True)
        self.rclone_conf.write_text(
            f"[mock_gd]\ntype = local\n\n[cloudprimary]\ntype = alias\nremote = mock_gd:{self.mock_remote}\n",
            encoding="utf-8",
        )
        os.chmod(self.rclone_conf, 0o600)
        shutil.copy2(cloudstore.EXAMPLE_CONF, self.conf)
        cloudstore.update_conf_keys(
            self.conf,
            {
                "PROVIDER_REMOTE": "mock_gd",
                "REMOTE_ROOT": str(self.mock_remote),
                "MOUNT_POINT": str(self.mount),
                "RCLONE_CONFIG": str(self.rclone_conf),
                "STATE_DIR": str(self.state),
                "VFS_CACHE_DIR": str(self.cache),
                "LOG_DIR": str(self.logs),
                "LOG_FILE": str(self.logs / "cloudstore.log"),
                "MOUNT_LOG_FILE": str(self.logs / "mount.log"),
                "RC_ENV_FILE": str(self.state / "rc.env"),
                "MIN_LOCAL_FREE_MB": "64",
            },
        )

    def tearDown(self) -> None:
        shutil.rmtree(self.tmp, ignore_errors=True)

    def run_py(self, *args: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            [sys.executable, str(ROOT / "cloudstore.py")] + list(args),
            text=True,
            capture_output=True,
            env={**os.environ, "CLOUDSTORE_CONF": str(self.conf)},
        )

    def test_doctor_json_healthy_and_detects_bad_bind(self) -> None:
        res = self.run_py("--config", str(self.conf), "doctor", "--json")
        self.assertEqual(res.returncode, 0, res.stdout + res.stderr)
        data = json.loads(res.stdout)
        self.assertTrue(data["ok"])
        names = {c["name"]: c["status"] for c in data["checks"]}
        self.assertEqual(names["loopback_binding"], "OK")
        self.assertEqual(names["rclone_conf_perms"], "OK")
        self.assertEqual(names["bash_syntax"], "OK")

        # Tamper RC_ADDR (checked on ALL platforms) -> doctor MUST fail
        cloudstore.update_conf_keys(self.conf, {"RC_ADDR": "0.0.0.0:5572"})
        res_bad = self.run_py("--config", str(self.conf), "doctor", "--json")
        self.assertNotEqual(res_bad.returncode, 0)
        data_bad = json.loads(res_bad.stdout)
        self.assertFalse(data_bad["ok"])
        names_bad = {c["name"]: c["status"] for c in data_bad["checks"]}
        self.assertEqual(names_bad["loopback_binding"], "FAIL")

        # Tamper NFS_BIND_ADDR with nfsmount mode -> doctor MUST fail on ALL platforms
        cloudstore.update_conf_keys(
            self.conf,
            {"RC_ADDR": "127.0.0.1:5572", "MOUNT_MODE": "nfsmount", "NFS_BIND_ADDR": "0.0.0.0:2049"},
        )
        res_nfs = self.run_py("--config", str(self.conf), "doctor", "--json")
        self.assertNotEqual(res_nfs.returncode, 0)
        data_nfs = json.loads(res_nfs.stdout)
        self.assertEqual({c["name"]: c["status"] for c in data_nfs["checks"]}["loopback_binding"], "FAIL")

    def test_setup_idempotency_and_sample_verify(self) -> None:
        r1 = self.run_py(
            "--config", str(self.conf),
            "setup", "--non-interactive",
            "--remote", "mock_gd",
            "--remote-root", str(self.mock_remote),
            "--cache-max-size", "1G",
            "--min-free-space", "2G",
            "--min-local-free-mb", "64",
            "--skip-launchagent",
        )
        self.assertEqual(r1.returncode, 0, r1.stdout + r1.stderr)
        self.assertIn("Sample upload/download round-trip verified", r1.stdout)
        # Re-run setup to prove idempotency
        r2 = self.run_py(
            "--config", str(self.conf),
            "setup", "--non-interactive",
            "--remote", "mock_gd",
            "--remote-root", str(self.mock_remote),
            "--cache-max-size", "1G",
            "--min-free-space", "2G",
            "--min-local-free-mb", "64",
            "--skip-launchagent",
        )
        self.assertEqual(r2.returncode, 0, r2.stdout + r2.stderr)
        self.assertIn("Preserving existing user config", r2.stdout)
        self.assertEqual(oct(stat.S_IMODE(self.rclone_conf.stat().st_mode))[2:], "600")

    def test_setup_rejects_invalid_cache_size(self) -> None:
        res = self.run_py(
            "--config", str(self.conf),
            "setup", "--non-interactive",
            "--cache-max-size", "INVALID",
            "--skip-launchagent", "--skip-sample-verify",
        )
        self.assertNotEqual(res.returncode, 0)

    def test_uninstall_preserves_remote_data_and_blocks_dirty_cache(self) -> None:
        sentinel = self.mock_remote / "important-user-file.txt"
        sentinel.write_text("do not delete me", encoding="utf-8")

        meta = self.cache / "vfsMeta" / "test"
        vfs = self.cache / "vfs" / "test"
        meta.mkdir(parents=True, exist_ok=True)
        vfs.mkdir(parents=True, exist_ok=True)
        (meta / "dirty.txt").write_text('{"Dirty": true}', encoding="utf-8")
        (vfs / "dirty.txt").write_text("pending", encoding="utf-8")

        res_dirty = self.run_py("--config", str(self.conf), "uninstall", "--yes")
        self.assertNotEqual(res_dirty.returncode, 0)
        self.assertTrue((vfs / "dirty.txt").exists())
        self.assertTrue(sentinel.exists())

        # Clear dirty marker -> uninstall succeeds and still preserves remote data & rclone.conf
        (meta / "dirty.txt").write_text('{"Dirty": false}', encoding="utf-8")
        res_ok = self.run_py("--config", str(self.conf), "uninstall", "--yes")
        self.assertEqual(res_ok.returncode, 0, res_ok.stdout + res_ok.stderr)
        self.assertTrue(sentinel.exists())
        self.assertTrue(self.rclone_conf.exists())

    def test_github_pr_refuses_main_branch(self) -> None:
        # Test deterministically regardless of which branch CI is running on
        from unittest import mock
        import argparse
        ns = argparse.Namespace(title="test", body="", dry_run=True)
        with mock.patch.object(cloudstore, "current_git_branch", return_value="main"):
            rc = cloudstore.cmd_github_pr(ns)
        self.assertNotEqual(rc, 0)
        with mock.patch.object(cloudstore, "current_git_branch", return_value="feature/valid-name"):
            rc_ok = cloudstore.cmd_github_pr(ns)
        self.assertEqual(rc_ok, 0)
        with mock.patch.object(cloudstore, "current_git_branch", return_value="random-branch"):
            rc_bad_prefix = cloudstore.cmd_github_pr(ns)
        self.assertNotEqual(rc_bad_prefix, 0)

    def test_cross_platform_mount_mode_detection(self) -> None:
        self.assertEqual(cloudstore.effective_mount_mode({"MOUNT_MODE": "auto"}, "Darwin"), "nfsmount")
        self.assertEqual(cloudstore.effective_mount_mode({"MOUNT_MODE": "auto"}, "Linux"), "fuse")
        self.assertEqual(cloudstore.effective_mount_mode({"MOUNT_MODE": "fuse"}, "Darwin"), "fuse")
        self.assertEqual(cloudstore.effective_mount_mode({"MOUNT_MODE": "nfsmount"}, "Linux"), "nfsmount")


if __name__ == "__main__":
    unittest.main(verbosity=2)
