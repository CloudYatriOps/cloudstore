# Troubleshooting Guide

## Mount Fails or Appears Stale After Sleep/Wake

1. Run diagnostics and check logs:
   ```bash
   python3 cloudstore.py doctor
   ./bin/cloudstore status
   ./bin/cloudstore logs mount 80
   ```
2. Force-unmount a stale mount and remount:
   ```bash
   ./bin/cloudstore unmount --force
   ./bin/cloudstore mount
   ```
3. If using the LaunchAgent:
   ```bash
   ./bin/cloudstore launchagent restart
   ```

## `mount_nfs: Operation not permitted`

This happens inside restricted sandboxes or environments without mount privileges. Run `./bin/cloudstore mount` or `./bin/cloudstore test` directly in Terminal.app / iTerm.

## Finder Copy Shows Slow Progress or "Processing"

A known macOS `mount_nfs` + `rclone nfsmount` quirk during Finder writes. The file is buffering in `~/.local/state/cloudstore/vfs-cache` before uploading. For large files or folders, use `./bin/cloudstore offload` instead.

## Google Drive Rate Limits (`403 Rate Limit Exceeded`)

You are likely using rclone's shared default OAuth Client ID. Create your own personal Google Cloud OAuth Client ID following [INSTALLATION.md](INSTALLATION.md#step-2-create-a-personal-google-cloud-oauth-client-id-strongly-recommended), then run:

```bash
~/.local/bin/rclone config reconnect gdrive:
```

## Google Drive Token Expires Every 7 Days

Your Google Cloud OAuth consent screen is still in **Testing** mode. Publish it to **In production** (verification is not required for personal Desktop app use) and re-authorize once:

```bash
~/.local/bin/rclone config reconnect gdrive:
```

## `cache purge` or `unmount` Refuses to Run

Dirty (not-yet-uploaded) files were detected via live RC stats or `vfsMeta` JSON files. Reconnect to the internet, keep the mount active until `Uploads pending: 0 in progress, 0 queued` and `Dirty meta files: 0`, then retry.

## `doctor` Fails on `loopback_binding`

Ensure both `NFS_BIND_ADDR` (default `127.0.0.1:0`) and `RC_ADDR` (default `127.0.0.1:5572`) in `~/.config/cloudstore/cloud-storage.conf` bind strictly to localhost.

## `doctor` Warns on `rclone_conf_perms`

Lock down OAuth token file permissions:

```bash
chmod 600 ~/.config/rclone/rclone.conf
```

## When to Consider FUSE-T Later

If macOS `nfsmount` Finder quirks bother you for heavy GUI editing, you can install [FUSE-T](https://www.fuse-t.org/) later and swap `nfsmount` → `mount` inside `scripts/mount.sh`. Your config, `cloudprimary:` alias, `~/CloudDrive` path, and offload/restore/migrate commands remain unchanged.
