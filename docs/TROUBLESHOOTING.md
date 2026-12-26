# Troubleshooting Guide (macOS & Linux)

## Mount Fails or Appears Stale

```bash
python3 cloudstore.py doctor
./bin/cloudstore status
./bin/cloudstore logs mount 80
./bin/cloudstore unmount --force
./bin/cloudstore mount
```

To restart the login service:
```bash
./bin/cloudstore service restart
```

## macOS: `mount_nfs: Operation not permitted`
Occurs inside restricted sandboxes without mount privileges. Run `./bin/cloudstore mount` or `./bin/cloudstore test` in Terminal.app / iTerm.

## macOS: Finder Copy Shows Slow Progress or "Processing"
A known macOS `mount_nfs` + `rclone nfsmount` quirk during Finder writes (buffering in `~/.local/state/cloudstore/vfs-cache`). Use `./bin/cloudstore offload` for large files or folders.

## Linux: `FUSE3 is required` / Missing `fusermount3`
Install FUSE3:
```bash
sudo apt update && sudo apt install -y fuse3   # Ubuntu/Debian
sudo dnf install -y fuse3                      # Fedora/RHEL
sudo pacman -S fuse3                           # Arch
```

## Linux: `systemctl --user` Bus Not Active
In headless containers or minimal shells without a systemd user bus, `./bin/cloudstore service install` renders `~/.config/systemd/user/cloudstore-mount.service` and prints manual activation commands. On a normal login session run:
```bash
systemctl --user daemon-reload && systemctl --user enable --now cloudstore-mount.service
```

## Google Drive Rate Limits (`403`) or 7-Day Token Expiry
- **Rate limits:** Create a personal Google Cloud OAuth Client ID ([INSTALLATION.md](INSTALLATION.md#step-2-create-a-personal-google-cloud-oauth-client-id-strongly-recommended)).
- **7-day expiry:** Publish your OAuth consent screen from **Testing** to **In production**, then run:
  ```bash
  ~/.local/bin/rclone config reconnect gdrive:
  ```

## `cache purge` or `unmount` Refuses to Run
Dirty (un-uploaded) files remain in `~/.local/state/cloudstore/vfs-cache`. Reconnect to the internet and wait until `Uploads pending: 0 in progress, 0 queued` and `Dirty meta files: 0`.

## `doctor` Flags `loopback_binding` or `rclone_conf_perms`
- Keep `NFS_BIND_ADDR="127.0.0.1:0"` and `RC_ADDR="127.0.0.1:5572"`.
- Fix permissions: `chmod 600 ~/.config/rclone/rclone.conf`.

## Optional macOS Alternative: FUSE-T
If macOS `nfsmount` Finder quirks ever bother you, you can install [FUSE-T](https://www.fuse-t.org/) later and set `MOUNT_MODE="fuse"` in `~/.config/cloudstore/cloud-storage.conf`.
