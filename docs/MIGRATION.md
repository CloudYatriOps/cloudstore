# Migration Guide (Zero Data Restructuring)

Because scripts, Finder bookmarks, and offloaded symlinks target `~/CloudDrive` and the provider-agnostic alias `cloudprimary:`, migrating from Google Drive to **Backblaze B2**, **AWS S3 / Cloudflare R2**, **OneDrive**, **Dropbox**, or a **local NAS (SFTP / WebDAV / SMB)** requires zero symlink or folder changes.

## Step 1: Configure the New Remote

```bash
~/.local/bin/rclone config
```

Example remote names: `nas_sftp`, `b2_main`, `r2_storage`, `onedrive`. Verify listing:

```bash
~/.local/bin/rclone lsd nas_sftp:/volume1/MacStorage
```

## Step 2: Dry-Run Migration Preview

```bash
./bin/cloudstore migrate primary: nas_sftp:/volume1/MacStorage
```

Nothing is written during dry-run.

## Step 3: Run Verified Migration

```bash
./bin/cloudstore migrate primary: nas_sftp:/volume1/MacStorage --execute
```

- Copies directly from `primary:` to the new destination.
- Protects overwritten destination files with `--backup-dir`.
- Verifies common checksums (or `--size-only` fallback with warning if no common hash exists).
- **Never deletes** data from the source provider.

## Step 4: Switch `cloudprimary:` to the New Provider

```bash
./bin/cloudstore status
./bin/cloudstore unmount
./bin/cloudstore switch-provider nas_sftp /volume1/MacStorage
./bin/cloudstore mount
./bin/cloudstore status
```

To mount the root of a remote intentionally, pass an empty string:

```bash
./bin/cloudstore switch-provider b2_main ""
```

Existing symlinks pointing into `~/CloudDrive/...` immediately resolve to the new provider.

## Step 5: Rollback (If Needed)

Because source data on Google Drive is untouched:

```bash
./bin/cloudstore unmount
./bin/cloudstore switch-provider gdrive MacStorage
./bin/cloudstore mount
```
