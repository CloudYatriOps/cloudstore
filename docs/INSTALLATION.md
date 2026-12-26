# Installation Guide

No Homebrew is required. Binaries install to `~/.local/bin`, configuration to `~/.config/cloudstore`, and runtime state (cache/logs/RC credentials) to `~/.local/state/cloudstore`.

For manual installation without the Python wizard, see [MANUAL_INSTALLATION.md](MANUAL_INSTALLATION.md).

## Step 1: Clone the Repository

```bash
git clone https://github.com/kpstack/cloudstore-macos.git
cd cloudstore-macos
```

## Step 2: Create a Personal Google Cloud OAuth Client ID (Strongly Recommended)

rclone's built-in shared Google OAuth client ID is rate-limited across many users. Creating a personal Client ID takes ~3 minutes:

1. Go to [Google Cloud Console](https://console.cloud.google.com/).
2. Create a new project (for example, `mac-cloudstore`).
3. Go to **APIs & Services → Library**, search for **Google Drive API**, and click **Enable**.
4. Go to **Google Auth Platform / OAuth consent screen**:
   - Choose **External**.
   - Enter an app name and your email.
   - Add yourself under **Test users**, or publish the app to **In production** (in **Testing** mode Google expires refresh tokens every 7 days).
5. Go to **Credentials → Create Credentials → OAuth client ID**:
   - Application type: **Desktop app**.
   - Copy the **Client ID** and **Client Secret**. Keep them private and never commit them to Git.

## Step 3: Run the Automated Setup Wizard

```bash
python3 cloudstore.py setup
```

The idempotent 11-step wizard will:
1. Detect macOS version and CPU architecture.
2. Check available SSD space and built-in prerequisites.
3. Install or validate checksum-verified `rclone` (no Homebrew).
4. Create required directories and `~/.config/cloudstore/cloud-storage.conf` (never overwrites an existing config).
5. Guide interactive Google Drive OAuth setup (`rclone config`, enforced `chmod 0600`).
6. Create/update the provider-agnostic alias `cloudprimary:` → `gdrive:MacStorage`.
7. Confirm mount point (`~/CloudDrive`) and localhost-only NFS binding (`127.0.0.1:0`).
8. Prompt for cache target (`1G`), eviction free-space floor (`2G`), and command reserve (`1536` MiB).
9. Optionally install the login/reconnect LaunchAgent (`com.local.cloudstorage.mount`).
10. Run a tiny temporary upload/download byte-match verification (and delete the temp file).
11. Display final health and storage status.

When `rclone config` asks questions for Google Drive:
- `n` (New remote), Name: `gdrive`, Storage type: `drive`
- `client_id` / `client_secret`: paste your personal credentials (or leave blank temporarily)
- `scope`: `1` (Full access to all files)
- `service_account_file`: blank
- Edit advanced config: `n`
- Use auto config: `y` (completes OAuth sign-in in browser)
- Shared Drive: `n` (unless using a Workspace Shared Drive)
- Confirm with `y`, then `q` to quit.

## Step 4: Verify Installation

```bash
python3 cloudstore.py doctor
python3 cloudstore.py status
ls ~/CloudDrive
```

## Step 5: Optional Shell Convenience

Add to `~/.zshrc` (replace `<repo-path>` with where you cloned `cloudstore-macos`):

```bash
export PATH="<repo-path>/bin:${HOME}/.local/bin:$PATH"
```

Reload with `source ~/.zshrc`.
