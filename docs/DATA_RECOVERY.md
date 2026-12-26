# Data Recovery Guide

## 1. Restart or Crash With Pending Uploads
Un-uploaded files and `vfsMeta` (`"Dirty": true`) persist in `~/.local/state/cloudstore/vfs-cache` across reboots on both macOS and Linux.

```bash
python3 cloudstore.py doctor
./bin/cloudstore cache status
./bin/cloudstore mount
./bin/cloudstore status   # wait until Uploads pending: 0 and Dirty meta files: 0
```
**Never** run `cache purge --force` or delete `vfs-cache` while dirty files exist.

## 2. Internet Disconnection During Upload
- `rclone` retries transient failures automatically (`--low-level-retries 10`, `--retries 5`, `--retries-sleep 5s`).
- If the mount exits, the LaunchAgent (macOS) or systemd user service (Linux) retries after waiting for `www.googleapis.com:443` (`5s` → `60s` backoff) and resumes dirty uploads.

## 3. Deleted Files on Google Drive
Google Drive mounts use `--drive-use-trash=true`. Restore deleted items from [Google Drive Trash](https://drive.google.com/drive/trash) (30-day retention), then run `./bin/cloudstore remount`.

## 4. Overwritten Files (`.cloudstore-trash`)
`copy`, `offload`, and `migrate` archive overwritten files to `<remote>/.cloudstore-trash/<timestamp>-<op>/`:
```bash
~/.local/bin/rclone lsd cloudprimary:.cloudstore-trash
./bin/cloudstore restore .cloudstore-trash/<timestamp>-<op> ~/Downloads/Recovered --execute
```

## 5. Broken Symlink After `offload`
Check `./bin/cloudstore status`, remount if needed, verify remote exists (`~/.local/bin/rclone ls cloudprimary:Archives/MyFolder`), or restore locally with `./bin/cloudstore restore`.

## 6. Failed Verification or Migration Rollback
- `offload` never deletes local files if verification fails.
- `migrate` never deletes source provider files. Roll back anytime:
  ```bash
  ./bin/cloudstore unmount
  ./bin/cloudstore switch-provider gdrive MacStorage
  ./bin/cloudstore mount
  ```
