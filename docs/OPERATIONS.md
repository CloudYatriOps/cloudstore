# Daily Operations Guide

## 1. Using `~/CloudDrive`

- **macOS:** Drag `~/CloudDrive` into your Finder sidebar.
- **Linux:** Open `~/CloudDrive` in your file manager (Nautilus, Dolphin, Thunar, etc.) or Terminal.
- Small/medium files (< ~500 MB) read and write directly via the VFS cache.
- Check pending uploads before sleeping or shutting down:
  ```bash
  python3 cloudstore.py status
  ```
  Wait until `Uploads pending: 0 in progress, 0 queued` and `Dirty meta files: 0`.

## 2. Safe Offloading (Bypasses VFS Cache)

Always use `offload` for large folders or files (> ~500 MB):

```bash
# Dry-run preview (default — makes zero changes)
./bin/cloudstore offload ~/Downloads/OldProjects Archives/OldProjects

# Upload & verify (keeps local copy untouched)
./bin/cloudstore offload ~/Downloads/OldProjects Archives/OldProjects --execute

# Upload, verify, remove local copy (asks you to type DELETE), leave symlink
./bin/cloudstore offload ~/Downloads/OldProjects Archives/OldProjects --execute --delete-local --symlink
```

## 3. Restoring Data to Local SSD

```bash
./bin/cloudstore restore Archives/OldProjects ~/Downloads/OldProjects
./bin/cloudstore restore Archives/OldProjects ~/Downloads/OldProjects --execute
```

`restore` refuses to start if `remote_size + MIN_LOCAL_FREE_MB` exceeds free disk space.

## 4. Service, Cache, Updates & Diagnostics

```bash
python3 cloudstore.py doctor
python3 cloudstore.py update --check-only
python3 cloudstore.py update
./bin/cloudstore service <install|uninstall|restart|status>
./bin/cloudstore cache status
./bin/cloudstore unmount && ./bin/cloudstore cache purge && ./bin/cloudstore mount
./bin/cloudstore logs main 50
./bin/cloudstore logs mount 50
```

- On macOS, `./bin/cloudstore service` manages the LaunchAgent (`./bin/cloudstore launchagent` still works as an alias).
- On Linux, `./bin/cloudstore service` manages `~/.config/systemd/user/cloudstore-mount.service`.

## 5. Safe Uninstall

```bash
python3 cloudstore.py uninstall
```

Removes the startup service and clean cache files only. Refuses to proceed if dirty uploads exist. **Never** deletes cloud data, `rclone.conf`, or personal files. Pass `--remove-config` or `--remove-rclone` only if you want those deleted explicitly.

## 6. Workloads to Keep Off `~/CloudDrive`

- Active SQLite databases or Photos libraries
- Docker/Podman VM disks
- Active Git working trees
- Active `.venv` or `node_modules` directories
- Files required offline with no internet access
