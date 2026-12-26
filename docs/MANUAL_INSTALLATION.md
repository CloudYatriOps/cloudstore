# Manual Installation Guide (Without Automation)

## 1. Install Prerequisites

- **macOS:** All required tools are built in (`/bin/bash`, `curl`, `unzip`, `shasum`, `plutil`, `/sbin/mount_nfs`, `/sbin/umount`, `python3`). No Homebrew needed.
- **Linux:** Install `fuse3`, `curl`, `unzip`, and `python3` using your distro's package manager (see [INSTALLATION.md](INSTALLATION.md#linux-x86_64--arm64)).

## 2. Install & Verify `rclone`

```bash
# Auto-detects macOS/Linux and amd64/arm64, verifies SHA-256 against official SHA256SUMS
bash scripts/install-rclone.sh
~/.local/bin/rclone version
```

Or manually: download `rclone-${VER}-${OS}-${ARCH}.zip` (`OS` = `osx` or `linux`, `ARCH` = `amd64` or `arm64`) and `SHA256SUMS` from `https://downloads.rclone.org/${VER}/`, verify with `shasum -a 256` (macOS) or `sha256sum` (Linux), extract `rclone` to `~/.local/bin/rclone`, and run `chmod 0755 ~/.local/bin/rclone`.

## 3. Create Directories & Configuration

```bash
mkdir -p ~/.config/cloudstore ~/.config/rclone ~/CloudDrive \
         ~/.local/state/cloudstore/vfs-cache ~/.local/state/cloudstore/logs
cp config/cloud-storage.conf.example ~/.config/cloudstore/cloud-storage.conf
```

Default `MOUNT_MODE="auto"` automatically uses `nfsmount` on macOS and `fuse` (FUSE3) on Linux.

## 4. Configure Google Drive Remote & Alias

```bash
~/.local/bin/rclone --config ~/.config/rclone/rclone.conf config
chmod 0600 ~/.config/rclone/rclone.conf
~/.local/bin/rclone --config ~/.config/rclone/rclone.conf \
  config create cloudprimary alias remote=gdrive:MacStorage --non-interactive
```

## 5. Mount & Verify

```bash
./bin/cloudstore mount
./bin/cloudstore status
```

## 6. Install Startup Service

```bash
# Automatically installs LaunchAgent (macOS) or systemd user unit (Linux)
./bin/cloudstore service install
./bin/cloudstore service status
```

- **macOS plist template:** `launchd/com.local.cloudstorage.mount.plist.template` → `~/Library/LaunchAgents/com.local.cloudstorage.mount.plist`
- **Linux unit template:** `systemd/cloudstore-mount.service.template` → `~/.config/systemd/user/cloudstore-mount.service`

On Linux headless servers where you want mounts to persist after logout:
```bash
sudo loginctl enable-linger "$USER"
```

## 7. Run Diagnostics & Local Tests

```bash
./bin/cloudstore test
python3 cloudstore.py doctor
```
