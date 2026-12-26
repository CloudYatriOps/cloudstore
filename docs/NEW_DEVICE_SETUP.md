# New Device Setup Guide (macOS & Linux)

Set up `cloudstore` on any compatible Mac (Intel `x86_64` or Apple Silicon `arm64`) or Linux machine (`x86_64` or `arm64`) in 5 steps:

## 1. Install OS Prerequisites
- **macOS:** None (no Homebrew required).
- **Linux:** `sudo apt install -y fuse3 curl unzip python3` (or `dnf` / `pacman`).

## 2. Clone the Public Repository
```bash
git clone https://github.com/CloudYatriOps/cloudstore.git
cd cloudstore
```

## 3. Run the Universal Setup Wizard
```bash
python3 cloudstore.py setup
```

The wizard automatically detects macOS vs Linux, installs checksum-verified `rclone`, creates `~/.config/cloudstore/cloud-storage.conf`, guides Google Drive OAuth login, creates `cloudprimary:`, lets you pick cache/free-space limits, sets up the LaunchAgent (macOS) or systemd user unit (Linux), and runs a sample upload/download verification.

Use the same `REMOTE_ROOT="MacStorage"` to see files uploaded from your other machines. Never copy `rclone.conf` through insecure channels; authenticate fresh on each device.

## 4. Tune Storage Limits for the Device
Example for a larger SSD:
```bash
python3 cloudstore.py setup --cache-max-size 4G --min-free-space 10G --min-local-free-mb 4096
```

## 5. Verify Health
```bash
python3 cloudstore.py doctor
python3 cloudstore.py status
./bin/cloudstore test
```

> **Multi-device tip:** Avoid editing the exact same file simultaneously on two different devices inside `~/CloudDrive`.
