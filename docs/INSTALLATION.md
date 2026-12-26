# Installation Guide (macOS & Linux)

For manual steps without the Python setup wizard, see [MANUAL_INSTALLATION.md](MANUAL_INSTALLATION.md).

## Prerequisites

### macOS (Intel `x86_64` & Apple Silicon `arm64`)
- No Homebrew required.
- No FUSE drivers or kernel extensions required.
- Built-in tools: `/bin/bash`, `curl`, `unzip`, `shasum`, `plutil`, `/sbin/mount_nfs`, `/sbin/umount`, `python3`.

### Linux (`x86_64` & `arm64`)
Install FUSE3 and core utilities via your package manager:
```bash
# Ubuntu / Debian
sudo apt update && sudo apt install -y fuse3 curl unzip python3

# Fedora / RHEL
sudo dnf install -y fuse3 curl unzip python3

# Arch Linux
sudo pacman -S fuse3 curl unzip python
```

## Step 1: Clone the Repository

```bash
git clone https://github.com/CloudYatriOps/cloudstore.git
cd cloudstore
```

## Step 2: Create a Personal Google Cloud OAuth Client ID (Strongly Recommended)

rclone's built-in shared Google OAuth client ID is rate-limited. Creating a personal Desktop App Client ID avoids throttling:

1. Open [Google Cloud Console](https://console.cloud.google.com/) and create a project (e.g., `cloudstore`).
2. Under **APIs & Services → Library**, enable **Google Drive API**.
3. Under **Google Auth Platform / OAuth consent screen**:
   - Choose **External**, enter an app name and your email.
   - Add yourself as a test user, or publish to **In production** (in **Testing** mode Google expires refresh tokens every 7 days).
4. Under **Credentials → Create Credentials → OAuth client ID**, choose **Desktop app**.
5. Save your **Client ID** and **Client Secret** privately (never commit them to Git).

## Step 3: Run the Universal Setup Wizard

```bash
python3 cloudstore.py setup
```

The idempotent wizard automatically detects your OS and CPU architecture and walks through:
1. Dependency validation (OS-specific prerequisites and free SSD space).
2. Checksum-verified `rclone` installation to `~/.local/bin/rclone` (no Homebrew on macOS).
3. Config & directory creation (`~/.config/cloudstore/cloud-storage.conf`, preserves existing config).
4. Interactive Google Drive OAuth authentication (`rclone config`, enforces `chmod 0600`).
5. Provider-agnostic alias setup (`cloudprimary:` → `gdrive:MacStorage`).
6. Mount point & backend selection (`nfsmount` on macOS, `fuse`/FUSE3 on Linux).
7. Cache size (`1G`), eviction floor (`2G`), and safety reserve (`1536 MiB`).
8. Platform-native startup service (**LaunchAgent** on macOS, **systemd user service** on Linux).
9. Sample upload/download byte-match verification (cleans up its temp file afterward).
10. Final health and storage status summary.

## Step 4: Verify

```bash
python3 cloudstore.py doctor
python3 cloudstore.py status
ls ~/CloudDrive
```

## Step 5: Optional Shell Path

Add to `~/.zshrc` (macOS) or `~/.bashrc` (Linux), replacing `<repo-path>`:

```bash
export PATH="<repo-path>/bin:${HOME}/.local/bin:$PATH"
```
