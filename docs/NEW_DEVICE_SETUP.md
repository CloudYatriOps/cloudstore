# New Device Setup Guide

Follow these 5 steps to install `cloudstore-macos` on another compatible Mac (Intel `x86_64` or Apple Silicon `arm64`). No Homebrew is required.

## 1. Clone the Public Repository

```bash
git clone https://github.com/kpstack/cloudstore-macos.git
cd cloudstore-macos
```

## 2. Run the Interactive Setup Wizard

```bash
python3 cloudstore.py setup
```

The wizard checks macOS version, CPU architecture, disk space, and prerequisites, installs checksum-verified `rclone`, creates `~/.config/cloudstore/cloud-storage.conf`, guides Google Drive OAuth login, sets up the `cloudprimary:` alias, lets you pick cache/free-space limits, optionally installs the single LaunchAgent, and runs a tiny sample upload/download verification.

## 3. Authenticate Google Drive

When prompted during setup:
- Use the same `MacStorage` remote root folder (`REMOTE_ROOT="MacStorage"`) to access files previously stored from another Mac.
- **Recommended:** Use your personal Google Cloud OAuth Client ID (published to **In production**) — see [INSTALLATION.md](INSTALLATION.md#step-2-create-a-personal-google-cloud-oauth-client-id-strongly-recommended).
- Never copy `rclone.conf` through insecure chat/email or commit it to Git; authenticate directly on the new Mac.

## 4. Configure Storage & Cache Capacity

Adjust defaults for the new Mac's SSD size (for example, on a 512 GB Mac you might choose `VFS_CACHE_MAX_SIZE="4G"` and `VFS_CACHE_MIN_FREE_SPACE="10G"`):

```bash
python3 cloudstore.py setup --cache-max-size 4G --min-free-space 10G --min-local-free-mb 4096
```

## 5. Verify Everything

```bash
python3 cloudstore.py doctor
python3 cloudstore.py status
./bin/cloudstore test
```

Once `doctor` reports `HEALTHY` and `~/CloudDrive` lists your existing `MacStorage` files, the new Mac is ready.

> **Important:** Avoid writing the exact same file simultaneously from two different Macs inside `~/CloudDrive` — Google Drive is not a real-time multi-writer POSIX cluster filesystem.
