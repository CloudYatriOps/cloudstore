#!/usr/bin/env bash
# Checksum-verified rclone installer for macOS and Linux (NO Homebrew required).
# Supports macOS (x86_64/arm64) and Linux (x86_64/arm64).
set -euo pipefail

INSTALL_DIR="${INSTALL_DIR:-${HOME}/.local/bin}"
VERSION="${RCLONE_VERSION:-current}"   # e.g. "current" or "v1.76.1"
FORCE="${FORCE:-false}"

OS_RAW="$(uname -s)"
case "$OS_RAW" in
  Darwin) RCLONE_OS="osx" ;;
  Linux)  RCLONE_OS="linux" ;;
  *)
    echo "ERROR: Unsupported operating system: ${OS_RAW} (supported: macOS, Linux)." >&2
    exit 1
    ;;
esac

ARCH="$(uname -m)"
case "$ARCH" in
  x86_64|amd64)  RCLONE_ARCH="amd64" ;;
  arm64|aarch64) RCLONE_ARCH="arm64" ;;
  *)
    echo "ERROR: Unsupported architecture: ${ARCH} (supported: x86_64/amd64, arm64/aarch64)." >&2
    exit 1
    ;;
esac

TARGET_BIN="${INSTALL_DIR}/rclone"
if [ -x "$TARGET_BIN" ] && [ "$FORCE" != "true" ]; then
  CURRENT_VER="$("$TARGET_BIN" version | head -n 1 || true)"
  echo "rclone is already installed at ${TARGET_BIN} (${CURRENT_VER})."
  echo "Pass FORCE=true to reinstall or upgrade."
  exit 0
fi

# Check free space before downloading (~35 MiB zip + ~75 MiB binary + temp)
FREE_KB="$(df -k "${HOME}" | awk 'NR==2 {print $4}')"
if [ "${FREE_KB:-0}" -lt 262144 ]; then
  echo "ERROR: Less than 256 MiB free in ${HOME}. Refusing to download rclone." >&2
  exit 1
fi

mkdir -p "$INSTALL_DIR"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/rclone-install.XXXXXX")"
cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

if [ "$VERSION" = "current" ]; then
  echo "Resolving latest rclone version ..."
  VERSION="$(curl -fsSL https://downloads.rclone.org/version.txt | awk '{print $2}')"
  if [ -z "$VERSION" ]; then
    echo "ERROR: Could not resolve latest rclone version." >&2
    exit 1
  fi
  echo "Latest version: ${VERSION}"
fi

BASE_URL="https://downloads.rclone.org/${VERSION}"
ZIP_NAME="rclone-${VERSION}-${RCLONE_OS}-${RCLONE_ARCH}.zip"
SUMS_URL="${BASE_URL}/SHA256SUMS"

ZIP_URL="${BASE_URL}/${ZIP_NAME}"
echo "Downloading ${ZIP_URL} ..."
curl -fSL --retry 3 --retry-delay 2 -o "${TMP_DIR}/${ZIP_NAME}" "$ZIP_URL"

echo "Downloading SHA256SUMS for verification ..."
curl -fSL --retry 3 --retry-delay 2 -o "${TMP_DIR}/SHA256SUMS" "$SUMS_URL"

EXPECTED_SHA="$(awk -v f="$ZIP_NAME" '$2 == f || $2 == "*"f || $2 ~ "/"f"$" {print $1; exit}' "${TMP_DIR}/SHA256SUMS")"
if [ -z "$EXPECTED_SHA" ]; then
  echo "ERROR: Could not find SHA256 entry for ${ZIP_NAME} in SHA256SUMS." >&2
  exit 1
fi

if command -v sha256sum >/dev/null 2>&1; then
  ACTUAL_SHA="$(sha256sum "${TMP_DIR}/${ZIP_NAME}" | awk '{print $1}')"
elif command -v shasum >/dev/null 2>&1; then
  ACTUAL_SHA="$(shasum -a 256 "${TMP_DIR}/${ZIP_NAME}" | awk '{print $1}')"
else
  echo "ERROR: Neither sha256sum nor shasum is available to verify download integrity." >&2
  exit 1
fi

if [ "$EXPECTED_SHA" != "$ACTUAL_SHA" ]; then
  echo "ERROR: SHA256 mismatch for ${ZIP_NAME}!" >&2
  echo "  Expected: ${EXPECTED_SHA}" >&2
  echo "  Actual:   ${ACTUAL_SHA}" >&2
  exit 1
fi
echo "SHA256 verified OK: ${ACTUAL_SHA}"

echo "Extracting ${ZIP_NAME} ..."
unzip -q "${TMP_DIR}/${ZIP_NAME}" -d "${TMP_DIR}/extract"

EXTRACTED_BIN="$(find "${TMP_DIR}/extract" -maxdepth 2 -type f -name rclone | head -n 1)"
if [ -z "$EXTRACTED_BIN" ] || [ ! -f "$EXTRACTED_BIN" ]; then
  echo "ERROR: rclone binary not found in extracted archive." >&2
  exit 1
fi

# Atomic replace inside INSTALL_DIR
STAGED_BIN="${INSTALL_DIR}/.rclone.new.$$"
cp "$EXTRACTED_BIN" "$STAGED_BIN"
chmod 0755 "$STAGED_BIN"
mv "$STAGED_BIN" "$TARGET_BIN"

# Remove macOS quarantine attribute if present
if [ "$OS_RAW" = "Darwin" ] && command -v xattr >/dev/null 2>&1; then
  xattr -d com.apple.quarantine "$TARGET_BIN" 2>/dev/null || true
fi

# Verify binary runs
echo "Installed successfully:"
"$TARGET_BIN" version | head -n 3
echo "Location: ${TARGET_BIN}"

case ":${PATH}:" in
  *":${INSTALL_DIR}:"*) ;;
  *)
    echo ""
    echo "NOTE: ${INSTALL_DIR} is not currently in your PATH."
    echo "Add this line to your shell profile (~/.zshrc or ~/.bashrc):"
    echo "  export PATH=\"${INSTALL_DIR}:\$PATH\""
    ;;
esac
