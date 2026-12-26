# Daily Operations Guide

## 1. Using `~/CloudDrive` in Finder & Terminal

- Drag `~/CloudDrive` into your Finder sidebar for quick access.
- Small/medium files (< ~500 MB) can be read and saved directly via the VFS cache.
- Check pending uploads before sleeping or shutting down:
  ```bash
  python3 cloudstore.py status
  ```
  Wait until `Uploads pending: 0 in progress, 0 queued` and `Dirty meta files: 0`.

## 2. Offloading Large Folders (Bypasses VFS Cache)

Always use `offload` for large folders or files (> ~500 MB) so you do not fill your local SSD:

```bash
# 1. Dry-run preview (default, makes zero changes)
./bin/cloudstore offload ~/Downloads/OldProjects Archives/OldProjects

# 2. Upload & verify (local copy stays untouched)
./bin/cloudstore offload ~/Downloads/OldProjects Archives/OldProjects --execute

# 3. Upload, verify, remove local copy (asks you to type DELETE), and leave a symlink
./bin/cloudstore offload ~/Downloads/OldProjects Archives/OldProjects --execute --delete-local --symlink
```

If verification fails, the local source is never deleted or modified.

## 3. Restoring Data to Local SSD

```bash
# Dry-run preview + free-space calculation
./bin/cloudstore restore Archives/OldProjects ~/Downloads/OldProjects

# Restore & verify (keeps remote copy preserved)
./bin/cloudstore restore Archives/OldProjects ~/Downloads/OldProjects --execute
```

`restore` aborts if `remote_size + MIN_LOCAL_FREE_MB` exceeds free local disk space.

## 4. Health, Updates, and Cache Management

```bash
python3 cloudstore.py doctor            # Full health, config, and security audit
python3 cloudstore.py doctor --json     # Machine-readable audit output
python3 cloudstore.py update --check-only
python3 cloudstore.py update            # Upgrade checksum-verified rclone
./bin/cloudstore cache status
./bin/cloudstore unmount && ./bin/cloudstore cache purge && ./bin/cloudstore mount
```

To adjust cache limits, edit `~/.config/cloudstore/cloud-storage.conf` (or re-run `python3 cloudstore.py setup`), then restart the mount:

```bash
./bin/cloudstore launchagent restart    # if LaunchAgent is installed
# OR:
./bin/cloudstore remount
```

## 5. Logs

```bash
./bin/cloudstore logs main 50
./bin/cloudstore logs mount 50
```

Logs rotate automatically at `10 MiB` (keeping 3 rotated backups).

## 6. Safe Uninstall

```bash
python3 cloudstore.py uninstall
```

Uninstall safely unmounts (refusing if dirty uploads exist), removes the LaunchAgent, and clears only clean cache files. It **never** deletes cloud data, `rclone.conf`, or personal files. Pass `--remove-config` or `--remove-rclone` only if you explicitly want those removed too.

## 7. What NOT to Store on `~/CloudDrive`

- Active SQLite databases or Photos libraries
- Docker/Podman VM disks
- Active Git working trees
- Active `.venv` or `node_modules` directories
- Files required with zero internet access
