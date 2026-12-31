#!/usr/bin/env bash
set -euo pipefail

# FolioAgent macOS universal release packaging script.
# 1. Cross-compiles `libfolio_rust.dylib` for `aarch64-apple-darwin` + `x86_64-apple-darwin`,
# combines them into a universal Mach-O binary via `lipo`, sets `@rpath/libfolio_rust.dylib`,
# and enforces `folio_rust_*` symbol isolation.
# 2. Builds `flutter build macos --release` and embeds `libfolio_rust.dylib` inside
# `FolioAgent.app/Contents/Frameworks/libfolio_rust.dylib`.
# 3. Optionally code-signs (Developer ID Application) and notarizes (`xcrun notarytool`).
# 4. Packages both `.dmg` and `.zip` artifacts in `dist/macos/` (and copies versioned files to `dist/`).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
cd "${ROOT_DIR}"

RAW_VERSION="$(awk '/^version:/ {print $2; exit}' pubspec.yaml | tr -d "\"'\r")"
VERSION_NAME="${FOLIO_VERSION_NAME:-${RAW_VERSION%%+*}}"
BUILD_NUMBER="${FOLIO_BUILD_NUMBER:-${RAW_VERSION##*+}}"
SKIP_FLUTTER_BUILD="${FOLIO_SKIP_FLUTTER_BUILD:-0}"

DIST_DIR="${ROOT_DIR}/dist/macos"
UNIVERSAL_RUST_DIR="${ROOT_DIR}/rust/target/universal-apple-darwin/release"
UNIVERSAL_DYLIB="${UNIVERSAL_RUST_DIR}/libfolio_rust.dylib"
APP_BUNDLE="${ROOT_DIR}/build/macos/Build/Products/Release/FolioAgent.app"
mkdir -p "${DIST_DIR}" "${UNIVERSAL_RUST_DIR}"

audit_macos_dylib() {
  local dylib_path="$1"
  if [[ ! -s "${dylib_path}" ]]; then
    echo "ERROR: Missing macOS Rust dylib at ${dylib_path}" >&2
    exit 1
  fi
  local archs
  archs="$(lipo -info "${dylib_path}")"
  echo "[FolioAgent] Universal dylib info: ${archs}"
  if [[ "${archs}" != *"arm64"* || "${archs}" != *"x86_64"* ]]; then
    echo "ERROR: ${dylib_path} must contain both arm64 and x86_64 slices." >&2
    exit 1
  fi

  local defined_syms
  defined_syms="$(nm -gU "${dylib_path}" | awk 'NF >= 3 {print $3}' | sort -u)"
  if ! printf '%s\n' "${defined_syms}" | grep -qx '_folio_rust_ping'; then
    echo "ERROR: ${dylib_path} is missing required exported symbol _folio_rust_ping." >&2
    exit 1
  fi
  local unexpected_syms
  unexpected_syms="$(printf '%s\n' "${defined_syms}" | grep -v '^_folio_rust_' || true)"
  if [[ -n "${unexpected_syms}" ]]; then
    echo "ERROR: ${dylib_path} exported non-_folio_rust_* symbols:" >&2
    printf '%s\n' "${unexpected_syms}" >&2
    exit 1
  fi
  echo "[FolioAgent] Verified macOS universal libfolio_rust.dylib symbol isolation."
}

build_universal_rust_macos() {
  if ! command -v cargo >/dev/null 2>&1; then
    echo "ERROR: cargo is required to build libfolio_rust.dylib for macOS." >&2
    exit 1
  fi

  echo "[FolioAgent] Building libfolio_rust.dylib for aarch64-apple-darwin..."
  MACOSX_DEPLOYMENT_TARGET=14.0 cargo build \
    --manifest-path "${ROOT_DIR}/rust/Cargo.toml" \
    --release \
    --target aarch64-apple-darwin \
    -p folio_ffi

  echo "[FolioAgent] Building libfolio_rust.dylib for x86_64-apple-darwin..."
  MACOSX_DEPLOYMENT_TARGET=14.0 cargo build \
    --manifest-path "${ROOT_DIR}/rust/Cargo.toml" \
    --release \
    --target x86_64-apple-darwin \
    -p folio_ffi

  local arm64_dylib="${ROOT_DIR}/rust/target/aarch64-apple-darwin/release/libfolio_rust.dylib"
  local x64_dylib="${ROOT_DIR}/rust/target/x86_64-apple-darwin/release/libfolio_rust.dylib"

  lipo -create "${arm64_dylib}" "${x64_dylib}" -output "${UNIVERSAL_DYLIB}"
  install_name_tool -id "@rpath/libfolio_rust.dylib" "${UNIVERSAL_DYLIB}"
  audit_macos_dylib "${UNIVERSAL_DYLIB}"
}

build_universal_rust_macos

if [[ "${SKIP_FLUTTER_BUILD}" != "1" ]]; then
  echo "[FolioAgent] Building Flutter macOS release (${VERSION_NAME}+${BUILD_NUMBER})..."
  flutter config --enable-macos-desktop
  flutter build macos --release \
    --build-name="${VERSION_NAME}" \
    --build-number="${BUILD_NUMBER}"
fi

if [[ ! -d "${APP_BUNDLE}" ]]; then
  echo "ERROR: Expected macOS app bundle at ${APP_BUNDLE}" >&2
  exit 1
fi

FRAMEWORKS_DIR="${APP_BUNDLE}/Contents/Frameworks"
mkdir -p "${FRAMEWORKS_DIR}"
cp -f "${UNIVERSAL_DYLIB}" "${FRAMEWORKS_DIR}/libfolio_rust.dylib"
audit_macos_dylib "${FRAMEWORKS_DIR}/libfolio_rust.dylib"

# Verify `@executable_path/../Frameworks` rpath on the main binary.
MAIN_BIN="${APP_BUNDLE}/Contents/MacOS/FolioAgent"
if ! otool -l "${MAIN_BIN}" | grep '@executable_path/../Frameworks' >/dev/null; then
  install_name_tool -add_rpath "@executable_path/../Frameworks" "${MAIN_BIN}"
fi

# Optional Developer ID code-signing & notarization, with ad-hoc fallback for Apple Silicon.
if [[ -n "${MACOS_SIGN_IDENTITY:-}" ]]; then
  echo "[FolioAgent] Code-signing FolioAgent.app with Developer ID..."
  codesign --force --options runtime --timestamp \
    --sign "${MACOS_SIGN_IDENTITY}" \
    "${FRAMEWORKS_DIR}/libfolio_rust.dylib"
  codesign --force --deep --options runtime --timestamp \
    --entitlements "${ROOT_DIR}/macos/Runner/Release.entitlements" \
    --sign "${MACOS_SIGN_IDENTITY}" \
    "${APP_BUNDLE}"
  codesign --verify --deep --strict --verbose=2 "${APP_BUNDLE}"
else
  echo "[FolioAgent] MACOS_SIGN_IDENTITY not set; applying ad-hoc signature to embedded dylib and app bundle..."
  codesign --force --sign - "${FRAMEWORKS_DIR}/libfolio_rust.dylib"
  codesign --force --deep --sign - \
    --entitlements "${ROOT_DIR}/macos/Runner/Release.entitlements" \
    "${APP_BUNDLE}"
  codesign --verify --deep --strict --verbose=2 "${APP_BUNDLE}"
fi

ZIP_PATH="${DIST_DIR}/FolioAgent-v${VERSION_NAME}-macos-universal.zip"
DMG_PATH="${DIST_DIR}/FolioAgent-v${VERSION_NAME}-macos-universal.dmg"
rm -f "${ZIP_PATH}" "${DMG_PATH}"

echo "[FolioAgent] Packaging ${ZIP_PATH}..."
ditto -c -k --keepParent "${APP_BUNDLE}" "${ZIP_PATH}"

echo "[FolioAgent] Packaging ${DMG_PATH}..."
DMG_STAGE="$(mktemp -d)"
trap 'rm -rf "${DMG_STAGE}"' EXIT
ditto "${APP_BUNDLE}" "${DMG_STAGE}/FolioAgent.app"
ln -s /Applications "${DMG_STAGE}/Applications"
hdiutil create \
  -volname "FolioAgent" \
  -srcfolder "${DMG_STAGE}" \
  -ov -format UDZO \
  "${DMG_PATH}"

if [[ -n "${MACOS_SIGN_IDENTITY:-}" ]]; then
  codesign --force --timestamp --sign "${MACOS_SIGN_IDENTITY}" "${DMG_PATH}"
fi

if [[ -n "${APPLE_NOTARY_APPLE_ID:-}" && -n "${APPLE_NOTARY_PASSWORD:-}" && -n "${APPLE_NOTARY_TEAM_ID:-}" ]]; then
  echo "[FolioAgent] Submitting DMG for Apple notarization..."
  xcrun notarytool submit "${DMG_PATH}" \
    --apple-id "${APPLE_NOTARY_APPLE_ID}" \
    --password "${APPLE_NOTARY_PASSWORD}" \
    --team-id "${APPLE_NOTARY_TEAM_ID}" \
    --wait
  xcrun stapler staple "${DMG_PATH}"
fi

# Verify embedded Rust library is present in the release ZIP.
if ! unzip -Z1 "${ZIP_PATH}" | grep 'FolioAgent\.app/Contents/Frameworks/libfolio_rust\.dylib$' >/dev/null; then
  echo "ERROR: ${ZIP_PATH} does not contain FolioAgent.app/Contents/Frameworks/libfolio_rust.dylib" >&2
  exit 1
fi

echo "[FolioAgent] macOS universal release artifacts ready:"
echo "  - ${DMG_PATH}"
echo "  - ${ZIP_PATH}"
