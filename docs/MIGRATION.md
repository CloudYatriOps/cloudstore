# Migration Guide (Zero Data Restructuring)

Because scripts, bookmarks, and offloaded symlinks target `~/CloudDrive` and the provider-agnostic alias `cloudprimary:`, migrating between Google Drive, Backblaze B2, AWS S3, Cloudflare R2, OneDrive, Dropbox, or a NAS (SFTP/WebDAV) requires zero folder or symlink changes.

```bash
# 1. Configure new remote
~/.local/bin/rclone config
~/.local/bin/rclone lsd nas_sftp:/volume1/MacStorage

# 2. Dry-run preview
./bin/cloudstore migrate primary: nas_sftp:/volume1/MacStorage

# 3. Copy & verify (source is NEVER deleted; overwrites archived in .cloudstore-trash)
./bin/cloudstore migrate primary: nas_sftp:/volume1/MacStorage --execute

# 4. Switch primary alias at the same ~/CloudDrive mount point
./bin/cloudstore status
./bin/cloudstore unmount
./bin/cloudstore switch-provider nas_sftp /volume1/MacStorage
./bin/cloudstore mount
```

To mount a remote's root intentionally, pass `""` as the second argument:
```bash
./bin/cloudstore switch-provider b2_main ""
```

To roll back (source data stays untouched):
```bash
./bin/cloudstore unmount
./bin/cloudstore switch-provider gdrive MacStorage
./bin/cloudstore mount
```
