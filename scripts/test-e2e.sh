#!/usr/bin/env bash
# Isolated end-to-end test suite for Cloud Storage Toolkit.
# Uses temporary sample files and isolated mock remotes — NEVER touches real user data or Google Drive.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TOOLKIT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CLI="${TOOLKIT_ROOT}/bin/cloudstore"

PASS=0
FAIL=0
SKIP=0

ok()   { echo "[PASS] $*"; PASS=$((PASS + 1)); }
fail() { echo "[FAIL] $*" >&2; FAIL=$((FAIL + 1)); }
skip() { echo "[SKIP] $*"; SKIP=$((SKIP + 1)); }

assert_cmd() {
  local desc="$1"
  shift
  if "$@"; then
    ok "$desc"
  else
    fail "$desc (exit $?)"
  fi
}

assert_fails() {
  local desc="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    fail "$desc (expected failure, but succeeded)"
  else
    ok "$desc"
  fi
}

echo "=== 0. Bash 3.2 Syntax Checks ==="
for f in "${TOOLKIT_ROOT}/bin/cloudstore" "${TOOLKIT_ROOT}/lib/"*.sh "${TOOLKIT_ROOT}/scripts/"*.sh; do
  if /bin/bash -n "$f"; then
    ok "syntax: $(basename "$f")"
  else
    fail "syntax: $(basename "$f")"
  fi
done

# Create isolated test sandbox
TEST_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/cloudstore-e2e.XXXXXX")"
cleanup() {
  # Ensure any live test mount is cleanly removed
  if [ -n "${TEST_MOUNT:-}" ] && /sbin/mount | grep -q " on ${TEST_MOUNT} "; then
    CLOUDSTORE_CONF="$TEST_CONF" "$CLI" unmount --force >/dev/null 2>&1 || /sbin/umount -f "$TEST_MOUNT" >/dev/null 2>&1 || true
  fi
  rm -rf "$TEST_ROOT"
}
trap cleanup EXIT

TEST_STATE="${TEST_ROOT}/state"
TEST_CACHE="${TEST_STATE}/vfs-cache"
TEST_LOGS="${TEST_STATE}/logs"
TEST_MOUNT="${TEST_ROOT}/CloudDrive"
MOCK_GDRIVE_ROOT="${TEST_ROOT}/remote-gdrive"
MOCK_NAS_ROOT="${TEST_ROOT}/remote-nas"
SRC_DIR="${TEST_ROOT}/sample-data"
RESTORE_DIR="${TEST_ROOT}/restored-data"
TEST_RCLONE_CONF="${TEST_ROOT}/rclone.conf"
TEST_CONF="${TEST_ROOT}/cloud-storage.conf"

mkdir -p "$TEST_STATE" "$TEST_CACHE" "$TEST_LOGS" "$TEST_MOUNT" \
  "${MOCK_GDRIVE_ROOT}/MacStorage" "${MOCK_NAS_ROOT}/MacStorage" \
  "${SRC_DIR}/nested"

# Pick an unused loopback port for isolated RC
TEST_RC_PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"

cat > "$TEST_RCLONE_CONF" <<EOF
[mock_gdrive]
type = local
copy_links = false

[mock_nas]
type = local
copy_links = false

[cloudprimary]
type = alias
remote = mock_gdrive:${MOCK_GDRIVE_ROOT}/MacStorage
EOF

cat > "$TEST_CONF" <<EOF
PROVIDER_REMOTE="mock_gdrive"
REMOTE_ROOT="${MOCK_GDRIVE_ROOT}/MacStorage"
PRIMARY_ALIAS="cloudprimary"
MOUNT_POINT="${TEST_MOUNT}"
VOLUME_NAME="CloudDriveTest"
TRASH_SUBDIR=".cloudstore-trash"
RCLONE_BIN="${HOME}/.local/bin/rclone"
RCLONE_CONFIG="${TEST_RCLONE_CONF}"
STATE_DIR="${TEST_STATE}"
VFS_CACHE_DIR="${TEST_CACHE}"
LOG_DIR="${TEST_LOGS}"
LOG_FILE="${TEST_LOGS}/cloudstore.log"
MOUNT_LOG_FILE="${TEST_LOGS}/mount.log"
LOG_MAX_BYTES=10485760
LOG_KEEP_FILES=3
VFS_CACHE_MODE="full"
VFS_CACHE_MAX_SIZE="1G"
VFS_CACHE_MAX_AGE="1h"
VFS_CACHE_MIN_FREE_SPACE="100M"
VFS_CACHE_POLL_INTERVAL="10s"
VFS_WRITE_BACK="1s"
MIN_LOCAL_FREE_MB=64
BUFFER_SIZE="4M"
VFS_READ_CHUNK_SIZE="4M"
VFS_READ_CHUNK_SIZE_LIMIT="16M"
VFS_READ_AHEAD="8M"
DIR_CACHE_TIME="5s"
POLL_INTERVAL="5s"
ATTR_TIMEOUT="1s"
DRIVE_USE_TRASH="true"
DRIVE_CHUNK_SIZE="64M"
NETWORK_CHECK_HOST="127.0.0.1"
NETWORK_CHECK_PORT="80"
NETWORK_RETRY_MIN_SEC=1
NETWORK_RETRY_MAX_SEC=2
RC_ENABLED="true"
RC_ADDR="127.0.0.1:${TEST_RC_PORT}"
RC_ENV_FILE="${TEST_STATE}/rc.env"
EXTRA_MOUNT_FLAGS=""
DEFAULT_EXCLUDES=".DS_Store,.localized,._*,.Spotlight-V100/**,.Trashes/**,.fseventsd/**"
EOF

export CLOUDSTORE_CONF="$TEST_CONF"

# Create sample test payload (text, nested, binary, ignored .DS_Store)
echo "Hello from Mac internal disk test!" > "${SRC_DIR}/hello.txt"
echo "Nested document payload 12345" > "${SRC_DIR}/nested/doc.txt"
python3 -c "import os; open('${SRC_DIR}/blob.bin','wb').write(os.urandom(131072))"
echo "ignore me" > "${SRC_DIR}/.DS_Store"

echo ""
echo "=== 1. Status & Config ==="
assert_cmd "cloudstore status runs cleanly" "$CLI" status

echo ""
echo "=== 2. Copy, Overwrite Backup & Excludes ==="
assert_cmd "copy sample dir to primary:SampleCopy" "$CLI" copy "$SRC_DIR" "primary:SampleCopy"
if [ -f "${MOCK_GDRIVE_ROOT}/MacStorage/SampleCopy/hello.txt" ] && [ -f "${MOCK_GDRIVE_ROOT}/MacStorage/SampleCopy/nested/doc.txt" ]; then
  ok "copied files exist on mock remote"
else
  fail "copied files missing on mock remote"
fi
if [ ! -e "${MOCK_GDRIVE_ROOT}/MacStorage/SampleCopy/.DS_Store" ]; then
  ok ".DS_Store excluded during copy"
else
  fail ".DS_Store was not excluded during copy"
fi

# Modify source and copy again -> old remote version must land in .cloudstore-trash
echo "Updated content v2" > "${SRC_DIR}/hello.txt"
assert_cmd "re-copy modified file triggers backup-dir" "$CLI" copy "$SRC_DIR" "primary:SampleCopy"
TRASH_COUNT="$(find "${MOCK_GDRIVE_ROOT}/MacStorage/.cloudstore-trash" -name 'hello.txt' 2>/dev/null | wc -l | tr -d ' ')"
if [ "${TRASH_COUNT:-0}" -ge 1 ]; then
  ok "overwrite protection preserved prior version in .cloudstore-trash"
else
  fail "prior version not found in .cloudstore-trash"
fi

echo ""
echo "=== 3. Verification & Tamper Detection ==="
assert_cmd "verify passes on matching copy" "$CLI" verify "$SRC_DIR" "primary:SampleCopy"
echo "CORRUPTED" >> "${MOCK_GDRIVE_ROOT}/MacStorage/SampleCopy/hello.txt"
assert_fails "verify detects corrupted remote file" "$CLI" verify "$SRC_DIR" "primary:SampleCopy"
# Repair via re-copy
assert_cmd "re-copy repairs corrupted remote file" "$CLI" copy "$SRC_DIR" "primary:SampleCopy"
assert_cmd "verify passes after repair" "$CLI" verify "$SRC_DIR" "primary:SampleCopy"

echo ""
echo "=== 4. Safe Offload (Dry-Run, Keep-Local, Delete+Symlink) ==="
OFFLOAD_SRC="${TEST_ROOT}/offload-me"
mkdir -p "$OFFLOAD_SRC"
cp -R "${SRC_DIR}/." "$OFFLOAD_SRC/"

assert_cmd "offload dry-run succeeds" "$CLI" offload "$OFFLOAD_SRC" "Archives/offload-me"
if [ ! -e "${MOCK_GDRIVE_ROOT}/MacStorage/Archives/offload-me" ] && [ -d "$OFFLOAD_SRC" ]; then
  ok "offload dry-run made zero remote/local changes"
else
  fail "offload dry-run modified files"
fi

assert_cmd "offload --execute uploads & keeps local" "$CLI" offload "$OFFLOAD_SRC" "Archives/offload-me" --execute
if [ -d "$OFFLOAD_SRC" ] && [ -f "${MOCK_GDRIVE_ROOT}/MacStorage/Archives/offload-me/blob.bin" ]; then
  ok "offload --execute kept local copy and verified remote"
else
  fail "offload --execute unexpected state"
fi

assert_cmd "offload --execute --delete-local --symlink --yes replaces with symlink" \
  "$CLI" offload "$OFFLOAD_SRC" "Archives/offload-me" --execute --delete-local --symlink --yes
if [ -L "$OFFLOAD_SRC" ]; then
  LINK_TARGET="$(readlink "$OFFLOAD_SRC")"
  if [ "$LINK_TARGET" = "${TEST_MOUNT}/Archives/offload-me" ]; then
    ok "offload symlink points to ${LINK_TARGET}"
  else
    fail "offload symlink wrong target: ${LINK_TARGET}"
  fi
else
  fail "offload did not create symlink"
fi

# Single-file offload verification test
SINGLE_SRC="${TEST_ROOT}/single-file.txt"
echo "single file verification payload" > "$SINGLE_SRC"
assert_cmd "offload single file --execute verifies cleanly" \
  "$CLI" offload "$SINGLE_SRC" "Archives/single-file.txt" --execute
if [ -f "${MOCK_GDRIVE_ROOT}/MacStorage/Archives/single-file.txt" ] && [ -f "$SINGLE_SRC" ]; then
  ok "single file uploaded and local copy preserved"
else
  fail "single file offload unexpected state"
fi

echo ""
echo "=== 5. Restore & Free-Space Guardrail ==="
# Temporarily force absurdly high MIN_LOCAL_FREE_MB to verify guardrail aborts
LOW_SPACE_CONF="${TEST_ROOT}/low-space.conf"
cp "$TEST_CONF" "$LOW_SPACE_CONF"
echo "MIN_LOCAL_FREE_MB=999999999" >> "$LOW_SPACE_CONF"
assert_fails "restore refuses when free disk below safety guardrail" env CLOUDSTORE_CONF="$LOW_SPACE_CONF" "$CLI" restore "Archives/offload-me" "$RESTORE_DIR" --execute

assert_cmd "restore --execute restores verified copy" "$CLI" restore "Archives/offload-me" "$RESTORE_DIR" --execute
if cmp -s "${RESTORE_DIR}/blob.bin" "${MOCK_GDRIVE_ROOT}/MacStorage/Archives/offload-me/blob.bin"; then
  ok "restored binary file matches byte-for-byte"
else
  fail "restored binary file mismatch"
fi

assert_cmd "restore replaces symlink atomically with local dir" "$CLI" restore "Archives/offload-me" "$OFFLOAD_SRC" --execute --yes
if [ -d "$OFFLOAD_SRC" ] && [ ! -L "$OFFLOAD_SRC" ] && [ -f "${OFFLOAD_SRC}/blob.bin" ]; then
  ok "symlink replaced cleanly with restored local directory"
else
  fail "symlink was not cleanly replaced by restore"
fi

echo ""
echo "=== 6. Migration & Provider Switching ==="
assert_cmd "migrate dry-run succeeds" "$CLI" migrate "primary:" "mock_nas:${MOCK_NAS_ROOT}/MacStorage"
if [ ! -e "${MOCK_NAS_ROOT}/MacStorage/Archives/offload-me" ]; then
  ok "migrate dry-run made zero changes to destination"
else
  fail "migrate dry-run wrote to destination"
fi

assert_cmd "migrate --execute copies & verifies to second provider" \
  "$CLI" migrate "primary:" "mock_nas:${MOCK_NAS_ROOT}/MacStorage" --execute
if [ -f "${MOCK_NAS_ROOT}/MacStorage/Archives/offload-me/blob.bin" ] && [ -f "${MOCK_GDRIVE_ROOT}/MacStorage/Archives/offload-me/blob.bin" ]; then
  ok "migration succeeded and preserved source provider data"
else
  fail "migration missing files on source or destination"
fi

assert_cmd "switch-provider re-points primary alias to mock_nas" \
  "$CLI" switch-provider "mock_nas" "${MOCK_NAS_ROOT}/MacStorage"
NEW_TARGET="$("${HOME}/.local/bin/rclone" --config "$TEST_RCLONE_CONF" config show cloudprimary | awk -F' = ' '/^remote = / {print $2}')"
if [ "$NEW_TARGET" = "mock_nas:${MOCK_NAS_ROOT}/MacStorage" ]; then
  ok "cloudprimary alias now resolves to ${NEW_TARGET}"
else
  fail "cloudprimary alias resolved to unexpected target: ${NEW_TARGET}"
fi

echo ""
echo "=== 7. VFS Dirty-Cache Purge Protection ==="
mkdir -p "${TEST_CACHE}/vfsMeta/test" "${TEST_CACHE}/vfs/test"
echo '{"Dirty": true}' > "${TEST_CACHE}/vfsMeta/test/pending.txt"
echo "unsynced local data" > "${TEST_CACHE}/vfs/test/pending.txt"
assert_fails "cache purge refuses to destroy dirty/un-uploaded files" "$CLI" cache purge
if [ -f "${TEST_CACHE}/vfs/test/pending.txt" ]; then
  ok "dirty local file preserved after refused purge"
else
  fail "dirty local file was deleted!"
fi
# Clean up fake dirty marker and verify clean purge succeeds
echo '{"Dirty": false}' > "${TEST_CACHE}/vfsMeta/test/pending.txt"
assert_cmd "cache purge succeeds when no dirty files remain" "$CLI" cache purge

echo ""
echo "=== 8. Startup Service Template Validation ==="
if [ "$(uname -s)" = "Darwin" ]; then
  RENDERED_PLIST="${TEST_ROOT}/com.local.cloudstorage.mount.plist"
  python3 - "${TOOLKIT_ROOT}/launchd/com.local.cloudstorage.mount.plist.template" "$RENDERED_PLIST" "$TOOLKIT_ROOT" "$HOME" "$TEST_CONF" "$TEST_LOGS" <<'PY'
import sys
tmpl, out, root, home, conf, logs = sys.argv[1:7]
t = open(tmpl, encoding="utf-8").read()
t = (t.replace("__TOOLKIT_ROOT__", root)
      .replace("__HOME__", home)
      .replace("__CONF_FILE__", conf)
      .replace("__LOG_DIR__", logs))
open(out, "w", encoding="utf-8").write(t)
PY
  assert_cmd "LaunchAgent plist passes plutil -lint" /usr/bin/plutil -lint "$RENDERED_PLIST"
else
  RENDERED_UNIT="${TEST_ROOT}/cloudstore-mount.service"
  python3 - "${TOOLKIT_ROOT}/systemd/cloudstore-mount.service.template" "$RENDERED_UNIT" "$TOOLKIT_ROOT" "$HOME" "$TEST_CONF" "$TEST_LOGS" <<'PY'
import sys
tmpl, out, root, home, conf, logs = sys.argv[1:7]
t = open(tmpl, encoding="utf-8").read()
t = (t.replace("__TOOLKIT_ROOT__", root)
      .replace("__HOME__", home)
      .replace("__CONF_FILE__", conf)
      .replace("__LOG_DIR__", logs))
open(out, "w", encoding="utf-8").write(t)
PY
  if grep -q "ExecStart=/bin/bash " "$RENDERED_UNIT" && grep -q "WantedBy=default.target" "$RENDERED_UNIT" && ! grep -q "__TOOLKIT_ROOT__" "$RENDERED_UNIT"; then
    ok "systemd user unit rendered cleanly"
  else
    fail "systemd user unit rendering failed"
  fi
fi

echo ""
echo "=== 9. Live rclone Mount Test (Best-Effort) ==="
if "$CLI" mount 2>"${TEST_ROOT}/mount-stderr.log"; then
  ok "live rclone mount mounted at ${TEST_MOUNT}"
  echo "live-mount-sample-$(date +%s)" > "${TEST_MOUNT}/mount-smoke-test.txt"
  sleep 3
  if [ -f "${MOCK_NAS_ROOT}/MacStorage/mount-smoke-test.txt" ] && cmp -s "${TEST_MOUNT}/mount-smoke-test.txt" "${MOCK_NAS_ROOT}/MacStorage/mount-smoke-test.txt"; then
    ok "live mount write propagated to remote backend"
  else
    fail "live mount write did not propagate to remote backend"
  fi
  if ls "${TEST_MOUNT}/Archives/offload-me/blob.bin" >/dev/null 2>&1; then
    ok "live mount read of existing remote file succeeded"
  else
    fail "live mount read failed"
  fi
  assert_cmd "live cloudstore status succeeds while mounted" "$CLI" status
  assert_cmd "live cloudstore unmount succeeds cleanly" "$CLI" unmount
else
  skip "live rclone mount could not mount in this environment (likely sandbox/privilege/FUSE limit)."
  if [ -s "${TEST_LOGS}/mount.log" ]; then
    echo "    mount.log tail: $(tail -n 3 "${TEST_LOGS}/mount.log" | tr '\n' ' ')"
  fi
fi

echo ""
echo "=== Summary ==="
echo "PASS: ${PASS} | FAIL: ${FAIL} | SKIP: ${SKIP}"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
