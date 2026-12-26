# Data Recovery Guide

## 1. Mac Restart or Crash With Pending Uploads

Because `VFS_CACHE_DIR` defaults to `~/.local/state/cloudstore/vfs-cache` (not `/tmp`), un-uploaded files and their `vfsMeta` metadata (`"Dirty": true`) survive reboots.

**Recovery:**
1. Verify internet connectivity and check pending dirty files:
   ```bash
   python3 cloudstore.py doctor
   ./bin/cloudstore cache status
   ```
2. Start or restart the mount:
   ```bash
   ./bin/cloudstore mount
   ```
3. Monitor until uploads drain completely:
   ```bash
   ./bin/cloudstore status
   ```
   Wait until `Uploads pending: 0 in progress, 0 queued` and `Dirty meta files: 0`.
4. **Do not** run `rm -rf ~/.local/state/cloudstore/vfs-cache` or `cache purge --force` while dirty files exist — that destroys un-uploaded data.

## 2. Internet Disconnection During Upload

- `rclone nfsmount` is configured with `--low-level-retries 10`, `--retries 5`, `--retries-sleep 5s`, `--contimeout 15s`, and `--timeout 60s`.
- Brief drops recover automatically while the file stays in `vfs-cache`.
- If a mount breaks completely, the LaunchAgent waits for `NETWORK_CHECK_HOST` (`www.googleapis.com:443`) using exponential backoff (`5s` → `60s`) before remounting and resuming dirty uploads.

## 3. Recovering Deleted Files on Google Drive

Because `--drive-use-trash=true` is enabled for Google Drive mounts:
1. Open [Google Drive Trash](https://drive.google.com/drive/trash) in a browser.
2. Restore the deleted file/folder (retained for 30 days by Google Drive).
3. Refresh the directory cache on your Mac:
   ```bash
   ./bin/cloudstore remount
   ```

## 4. Recovering Overwritten Files (`.cloudstore-trash`)

`copy`, `offload`, and `migrate` pass `--backup-dir` pointing to `<remote>/.cloudstore-trash/<timestamp>-<operation>/`.

List backups:
```bash
~/.local/bin/rclone lsd cloudprimary:.cloudstore-trash
~/.local/bin/rclone ls cloudprimary:.cloudstore-trash/<timestamp>-<op>
```

Restore an archived file to a safe local folder:
```bash
./bin/cloudstore restore .cloudstore-trash/<timestamp>-<op> ~/Downloads/Recovered --execute
```

## 5. Recovering From a Broken Symlink After Offload

If an offloaded symlink (`~/Downloads/MyFolder`) cannot be opened:
1. Check mount status (`./bin/cloudstore status`).
2. Remount if needed (`./bin/cloudstore mount`).
3. Confirm data exists on the remote:
   ```bash
   ~/.local/bin/rclone ls cloudprimary:Archives/MyFolder
   ```
4. If you want the folder back on local SSD permanently:
   ```bash
   ./bin/cloudstore restore Archives/MyFolder ~/Downloads/MyFolder --execute
   ```

## 6. Failed Verification During `offload`

`offload` **never deletes** the local source when verification fails. Check the error log:
```bash
./bin/cloudstore logs main 80
./bin/cloudstore verify <local_path> primary:<remote_rel>
```
Fix the cause (network drop, permissions, quota) and re-run `offload --execute`.

## 7. Rolling Back After a Provider Migration

Source data is never deleted by `migrate`. To roll back immediately:
```bash
./bin/cloudstore unmount
./bin/cloudstore switch-provider gdrive MacStorage
./bin/cloudstore mount
```
