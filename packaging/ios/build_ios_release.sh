#!/usr/bin/env bash
set -euo pipefail

# FolioAgent iOS / iPadOS release packaging script.
# 1. Cross-compiles `libfolio_rust.dylib` for `aarch64-apple-ios` (device) and
# `aarch64-apple-ios-sim` (Apple Silicon simulator), wraps each slice into a
# `folio_rust.framework` bundle with `@rpath/folio_rust.framework/folio_rust`,
# verifies `_folio_rust_*` symbol isolation, and merges into `ios/Frameworks/folio_rust.xcframework`.
# 2. Builds an iOS release `.ipa` (signed when `IOS_EXPORT_OPTIONS_PLIST` is provided,
# or unsigned payload `.ipa` for AltStore / SideStore / ad-hoc verification when unset).
# 3. Verifies `folio_rust.framework/folio_rust` is embedded inside the resulting `.ipa`.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
cd "${ROOT_DIR}"

RAW_VERSION="$(awk '/^version:/ {print $2; exit}' pubspec.yaml | tr -d "\"'\r")"
VERSION_NAME="${FOLIO_VERSION_NAME:-${RAW_VERSION%%+*}}"
BUILD_NUMBER="${FOLIO_BUILD_NUMBER:-${RAW_VERSION##*+}}"
SKIP_FLUTTER_BUILD="${FOLIO_SKIP_FLUTTER_BUILD:-0}"

DIST_DIR="${ROOT_DIR}/dist/ios"
FRAMEWORKS_OUT="${ROOT_DIR}/ios/Frameworks"
XCFRAMEWORK_PATH="${FRAMEWORKS_OUT}/folio_rust.xcframework"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGE_DIR}"' EXIT
mkdir -p "${DIST_DIR}" "${FRAMEWORKS_OUT}"

write_framework_plist() {
  local plist_path="$1"
  cat > "${plist_path}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>folio_rust</string>
  <key>CFBundleIdentifier</key>
  <string>dev.agapa.folioagent.folio-rust</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>folio_rust</string>
  <key>CFBundlePackageType</key>
  <string>FMWK</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION_NAME}</string>
  <key>CFBundleVersion</key>
  <string>${BUILD_NUMBER}</string>
  <key>MinimumOSVersion</key>
  <string>16.4</string>
</dict>
</plist>
EOF
}

audit_ios_slice() {
  local bin_path="$1"
  if [[ ! -s "${bin_path}" ]]; then
    echo "ERROR: Missing iOS Rust slice at ${bin_path}" >&2
    exit 1
  fi
  local defined_syms
  defined_syms="$(nm -gU "${bin_path}" | awk 'NF >= 3 {print $3}' | sort -u)"
  if ! printf '%s\n' "${defined_syms}" | grep -qx '_folio_rust_ping'; then
    echo "ERROR: ${bin_path} is missing required symbol _folio_rust_ping." >&2
    exit 1
  fi
  local unexpected_syms
  unexpected_syms="$(printf '%s\n' "${defined_syms}" | grep -v '^_folio_rust_' || true)"
  if [[ -n "${unexpected_syms}" ]]; then
    echo "ERROR: ${bin_path} exported non-_folio_rust_* symbols:" >&2
    printf '%s\n' "${unexpected_syms}" >&2
    exit 1
  fi
  echo "[FolioAgent] Verified iOS slice $(basename "$(dirname "$(dirname "${bin_path}")")") symbol isolation."
}

build_ios_xcframework() {
  if ! command -v cargo >/dev/null 2>&1; then
    echo "ERROR: cargo is required to build folio_rust.xcframework for iOS." >&2
    exit 1
  fi

  echo "[FolioAgent] Building libfolio_rust.dylib for aarch64-apple-ios..."
  IPHONEOS_DEPLOYMENT_TARGET=16.4 cargo build \
    --manifest-path "${ROOT_DIR}/rust/Cargo.toml" \
    --release \
    --target aarch64-apple-ios \
    -p folio_ffi

  echo "[FolioAgent] Building libfolio_rust.dylib for aarch64-apple-ios-sim..."
  IPHONEOS_DEPLOYMENT_TARGET=16.4 cargo build \
    --manifest-path "${ROOT_DIR}/rust/Cargo.toml" \
    --release \
    --target aarch64-apple-ios-sim \
    -p folio_ffi

  local dev_fw="${STAGE_DIR}/ios-device/folio_rust.framework"
  local sim_fw="${STAGE_DIR}/ios-sim/folio_rust.framework"
  mkdir -p "${dev_fw}" "${sim_fw}"

  cp "${ROOT_DIR}/rust/target/aarch64-apple-ios/release/libfolio_rust.dylib" "${dev_fw}/folio_rust"
  cp "${ROOT_DIR}/rust/target/aarch64-apple-ios-sim/release/libfolio_rust.dylib" "${sim_fw}/folio_rust"

  install_name_tool -id "@rpath/folio_rust.framework/folio_rust" "${dev_fw}/folio_rust"
  install_name_tool -id "@rpath/folio_rust.framework/folio_rust" "${sim_fw}/folio_rust"
  write_framework_plist "${dev_fw}/Info.plist"
  write_framework_plist "${sim_fw}/Info.plist"

  audit_ios_slice "${dev_fw}/folio_rust"
  audit_ios_slice "${sim_fw}/folio_rust"

  rm -rf "${XCFRAMEWORK_PATH}"
  xcodebuild -create-xcframework \
    -framework "${dev_fw}" \
    -framework "${sim_fw}" \
    -output "${XCFRAMEWORK_PATH}"

  echo "[FolioAgent] Built ${XCFRAMEWORK_PATH}"
}

build_ios_xcframework

if [[ "${SKIP_FLUTTER_BUILD}" == "1" ]]; then
  exit 0
fi

if [[ -n "${IOS_EXPORT_OPTIONS_PLIST:-}" && -f "${IOS_EXPORT_OPTIONS_PLIST}" ]]; then
  IPA_OUT="${DIST_DIR}/FolioAgent-v${VERSION_NAME}-ios-arm64.ipa"
  rm -f "${IPA_OUT}"
  echo "[FolioAgent] Building signed iOS IPA via flutter build ipa..."
  flutter build ipa --release \
    --build-name="${VERSION_NAME}" \
    --build-number="${BUILD_NUMBER}" \
    --export-options-plist="${IOS_EXPORT_OPTIONS_PLIST}"

  BUILT_IPA="$(find "${ROOT_DIR}/build/ios/ipa" -maxdepth 1 -name '*.ipa' | head -n1)"
  if [[ -z "${BUILT_IPA}" || ! -s "${BUILT_IPA}" ]]; then
    echo "ERROR: flutter build ipa did not produce an .ipa archive." >&2
    exit 1
  fi
  cp "${BUILT_IPA}" "${IPA_OUT}"
else
  IPA_OUT="${DIST_DIR}/FolioAgent-v${VERSION_NAME}-ios-arm64-unsigned.ipa"
  rm -f "${IPA_OUT}"
  echo "[FolioAgent] IOS_EXPORT_OPTIONS_PLIST not set; building unsigned iOS release IPA (for AltStore Classic / SideStore / Sideloadly)..."
  flutter build ios --release --no-codesign \
    --build-name="${VERSION_NAME}" \
    --build-number="${BUILD_NUMBER}"

  RUNNER_APP="${ROOT_DIR}/build/ios/iphoneos/Runner.app"
  if [[ ! -d "${RUNNER_APP}" ]]; then
    echo "ERROR: Expected built Runner.app at ${RUNNER_APP}" >&2
    exit 1
  fi

  mkdir -p "${RUNNER_APP}/Frameworks"
  ditto "${XCFRAMEWORK_PATH}/ios-arm64/folio_rust.framework" "${RUNNER_APP}/Frameworks/folio_rust.framework"

  PAYLOAD_STAGE="${STAGE_DIR}/ipa_payload/Payload"
  mkdir -p "${PAYLOAD_STAGE}"
  ditto "${RUNNER_APP}" "${PAYLOAD_STAGE}/Runner.app"
  (cd "${STAGE_DIR}/ipa_payload" && zip -qry "${IPA_OUT}" Payload)
fi

if ! unzip -Z1 "${IPA_OUT}" | grep 'Payload/.*\.app/Frameworks/folio_rust\.framework/folio_rust$' >/dev/null; then
  echo "ERROR: ${IPA_OUT} does not contain embedded folio_rust.framework/folio_rust" >&2
  exit 1
fi

echo "[FolioAgent] iOS release artifact ready: ${IPA_OUT}"
