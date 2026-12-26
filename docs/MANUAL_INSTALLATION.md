# Manual Installation Guide (Without Automation)

Use this guide if you prefer configuring every step manually instead of running `python3 cloudstore.py setup`. No Homebrew is required.

## 1. Prerequisites

Verify macOS built-in tools exist:
```bash
/bin/bash --version
which curl unzip shasum plutil python3
ls -l /sbin/mount_nfs /sbin/umount
```

## 2. Download & Verify `rclone` Manually

Check CPU architecture:
```bash
uname -m   # x86_64 -> amd64, arm64 -> arm64
```

Download the latest version, verify SHA-256 against official `SHA256SUMS`, and install to `~/.local/bin/rclone`:
```bash
VER="$(curl -fsSL https://downloads.rclone.org/version.txt | awk '{print $2}')"
ARCH="amd64"   # use "arm64" on Apple Silicon
TMP="$(mktemp -d)"
curl -fSL -o "$TMP/rclone-${VER}-osx-${ARCH}.zip" "https://downloads.rclone.org/${VER}/rclone-${VER}-osx-${ARCH}.zip"
curl -fSL -o "$TMP/SHA256SUMS" "https://downloads.rclone.org/${VER}/SHA256SUMS"
grep "rclone-${VER}-osx-${ARCH}.zip" "$TMP/SHA256SUMS"
shasum -a 256 "$TMP/rclone-${VER}-osx-${ARCH}.zip"
# Compare the two SHA-256 hashes above BEFORE continuing!
unzip -q "$TMP/rclone-${VER}-osx-${ARCH}.zip" -d "$TMP/out"
mkdir -p ~/.local/bin
cp "$TMP/out/rclone-${VER}-osx-${ARCH}/rclone" ~/.local/bin/rclone
chmod 0755 ~/.local/bin/rclone
xattr -d com.apple.quarantine ~/.local/bin/rclone 2>/dev/null || true
rm -rf "$TMP"
~/.local/bin/rclone version
```

*(Or simply run `bash scripts/install-rclone.sh` which performs the exact same verification automatically.)*

## 3. Create Directories & Configuration

```bash
mkdir -p ~/.config/cloudstore ~/.config/rclone ~/CloudDrive \
         ~/.local/state/cloudstore/vfs-cache ~/.local/state/cloudstore/logs
cp config/cloud-storage.conf.example ~/.config/cloudstore/cloud-storage.conf
```

Edit `~/.config/cloudstore/cloud-storage.conf` to customize `VFS_CACHE_MAX_SIZE`, `VFS_CACHE_MIN_FREE_SPACE`, `MIN_LOCAL_FREE_MB`, and `MOUNT_POINT` if desired.

## 4. Configure Google Drive Remote & Alias

```bash
~/.local/bin/rclone --config ~/.config/rclone/rclone.conf config
chmod 0600 ~/.config/rclone/rclone.conf
```

Create the `gdrive` remote (see [INSTALLATION.md](INSTALLATION.md#step-2-create-a-personal-google-cloud-oauth-client-id-strongly-recommended) for personal OAuth Client ID steps), then create the provider-agnostic alias:

```bash
~/.local/bin/rclone --config ~/.config/rclone/rclone.conf \
  config create cloudprimary alias remote=gdrive:MacStorage --non-interactive
```

## 5. Mount Manually

```bash
./bin/cloudstore mount
./bin/cloudstore status
```

## 6. Optional: Install Single LaunchAgent Manually

```bash
./bin/cloudstore launchagent install
./bin/cloudstore launchagent status
```

Or copy `launchd/com.local.cloudstorage.mount.plist.template` to `~/Library/LaunchAgents/com.local.cloudstorage.mount.plist`, replace `__TOOLKIT_ROOT__`, `__HOME__`, `__CONF_FILE__`, and `__LOG_DIR__`, validate with `plutil -lint`, and load via `/bin/launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.local.cloudstorage.mount.plist`.

## 7. Verify

```bash
./bin/cloudstore test
python3 cloudstore.py doctor
```
