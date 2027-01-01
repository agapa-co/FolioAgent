#!/usr/bin/env bash
set -euo pipefail

# FolioAgent Linux x64 release packager.
# Produces:
#   1. FolioAgent-v<ver>-linux-x64.tar.gz       (relocatable archive — also used by AUR folio-agent-bin)
#   2. FolioAgent-v<ver>-linux-x86_64.AppImage  (if appimagetool is available or --require-appimage is set)
#   3. folio-agent_<ver>_amd64.deb              (if dpkg-deb is available or --require-deb is set)
#
# Usage:
#   ./packaging/linux/build_linux_release.sh
#   ./packaging/linux/build_linux_release.sh --skip-build --require-appimage --require-deb

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
cd "${ROOT_DIR}"

SKIP_BUILD=0
REQUIRE_APPIMAGE=0
REQUIRE_DEB=0
VERSION_OVERRIDE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-build)
      SKIP_BUILD=1
      shift
      ;;
    --require-appimage)
      REQUIRE_APPIMAGE=1
      shift
      ;;
    --require-deb)
      REQUIRE_DEB=1
      shift
      ;;
    --version)
      VERSION_OVERRIDE="$2"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

VERSION="${VERSION_OVERRIDE:-$(awk '/^version:/ {print $2; exit}' pubspec.yaml | tr -d "\"'\r" | cut -d+ -f1)}"
VERSION="${VERSION:-1.0.0}"
BUNDLE_DIR="${ROOT_DIR}/build/linux/x64/release/bundle"
DIST_DIR="${ROOT_DIR}/dist/linux"
TAR_NAME="FolioAgent-v${VERSION}-linux-x64.tar.gz"

if [[ "${SKIP_BUILD}" -eq 0 ]]; then
  if [[ ! -f "${ROOT_DIR}/rust/Cargo.toml" ]]; then
    echo "ERROR: Missing Rust workspace manifest at ${ROOT_DIR}/rust/Cargo.toml" >&2
    exit 1
  fi
  if ! command -v cargo >/dev/null 2>&1; then
    echo "ERROR: cargo is required to build libfolio_rust.so for Linux releases." >&2
    exit 1
  fi
  echo "[FolioAgent] Building embedded Rust compute engine (Linux x64 release)..."
  cargo build --manifest-path "${ROOT_DIR}/rust/Cargo.toml" --release -p folio_ffi
  echo "[FolioAgent] Building Linux x64 release..."
  FOLIO_REQUIRE_RUST=1 flutter build linux --release
fi

if [[ ! -x "${BUNDLE_DIR}/folio_agent" ]]; then
  echo "ERROR: Missing Linux release executable at ${BUNDLE_DIR}/folio_agent" >&2
  exit 1
fi

echo "[FolioAgent] Auditing bundled native libraries..."
ls -la "${BUNDLE_DIR}/lib"
for pattern in libflutter_linux_gtk libsqlite3 libonnxruntime libpdfium; do
  if ! find "${BUNDLE_DIR}" -maxdepth 3 -name "${pattern}*.so*" | grep . >/dev/null; then
    echo "WARNING: Expected native library matching '${pattern}*.so*' was not found under ${BUNDLE_DIR}" >&2
  fi
done

if ! command -v readelf >/dev/null 2>&1; then
  echo "ERROR: 'readelf' is required to verify ELF RUNPATH isolation." >&2
  exit 1
fi
if ! command -v ldd >/dev/null 2>&1; then
  echo "ERROR: 'ldd' is required to verify shared library resolution." >&2
  exit 1
fi

for plugin_so in "${BUNDLE_DIR}"/lib/*_plugin.so; do
  [[ -e "${plugin_so}" ]] || continue
  runpath="$(readelf -d "${plugin_so}" | awk '/RPATH|RUNPATH/ {print}')"
  if [[ -z "${runpath}" ]] || ! printf '%s\n' "${runpath}" | grep -F '[$ORIGIN]' >/dev/null; then
    echo "ERROR: ${plugin_so} must have RUNPATH [\$ORIGIN], got: ${runpath:-<none>}" >&2
    exit 1
  fi
  if printf '%s\n' "${runpath}" | grep -F "${ROOT_DIR}" >/dev/null; then
    echo "ERROR: ${plugin_so} leaks build-tree path in RUNPATH: ${runpath}" >&2
    exit 1
  fi
done

LDD_OUTPUT="$(ldd "${BUNDLE_DIR}/folio_agent")"
if printf '%s\n' "${LDD_OUTPUT}" | grep -F 'not found' >/dev/null; then
  echo "ERROR: ${BUNDLE_DIR}/folio_agent has unresolved shared libraries:" >&2
  printf '%s\n' "${LDD_OUTPUT}" | grep -F 'not found' >&2
  exit 1
fi
LEAKED_DEPS="$(printf '%s\n' "${LDD_OUTPUT}" | grep -F "${ROOT_DIR}" | grep -vF "${BUNDLE_DIR}/lib/" || true)"
if [[ -n "${LEAKED_DEPS}" ]]; then
  echo "ERROR: ${BUNDLE_DIR}/folio_agent resolved shared libraries from outside bundle/lib:" >&2
  echo "${LEAKED_DEPS}" >&2
  exit 1
fi
echo "[FolioAgent] Verified ELF RUNPATH isolation and bundle library resolution."

RUST_SO_PATH="${BUNDLE_DIR}/lib/libfolio_rust.so"
if [[ ! -s "${RUST_SO_PATH}" ]]; then
  echo "ERROR: Required embedded Rust engine missing at ${RUST_SO_PATH}" >&2
  exit 1
fi
if ! command -v nm >/dev/null 2>&1; then
  echo "ERROR: 'nm' is required to verify libfolio_rust.so symbol isolation." >&2
  exit 1
fi
DEFINED_SYMS="$(nm -D --defined-only "${RUST_SO_PATH}" | awk 'NF >= 3 {print $3}')"
if ! printf '%s\n' "${DEFINED_SYMS}" | grep -qx 'folio_rust_ping'; then
  echo "ERROR: ${RUST_SO_PATH} is missing required symbol 'folio_rust_ping'." >&2
  exit 1
fi
UNEXPECTED_SYMS="$(printf '%s\n' "${DEFINED_SYMS}" | grep -v '^folio_rust_' || true)"
if [[ -n "${UNEXPECTED_SYMS}" ]]; then
  echo "ERROR: libfolio_rust.so exported non-folio_rust_* symbols:" >&2
  echo "${UNEXPECTED_SYMS}" >&2
  exit 1
fi
echo "[FolioAgent] Verified libfolio_rust.so exports only folio_rust_* symbols."

mkdir -p "${DIST_DIR}"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGE_DIR}"' EXIT

PKG_ROOT="${STAGE_DIR}/FolioAgent"
cp -a "${BUNDLE_DIR}" "${PKG_ROOT}"
cp "${ROOT_DIR}/linux/assets/dev.agapa.folioagent.desktop" "${PKG_ROOT}/dev.agapa.folioagent.desktop"
if [[ -f "${ROOT_DIR}/linux/assets/app_icon.png" ]]; then
  cp "${ROOT_DIR}/linux/assets/app_icon.png" "${PKG_ROOT}/dev.agapa.folioagent.png"
fi
if [[ -f "${ROOT_DIR}/linux/assets/dev.agapa.folioagent.metainfo.xml" ]]; then
  cp "${ROOT_DIR}/linux/assets/dev.agapa.folioagent.metainfo.xml" "${PKG_ROOT}/dev.agapa.folioagent.metainfo.xml"
fi
if [[ -f "${ROOT_DIR}/LICENSE" ]]; then
  cp "${ROOT_DIR}/LICENSE" "${PKG_ROOT}/LICENSE"
fi

echo "[FolioAgent] Creating relocatable archive ${DIST_DIR}/${TAR_NAME}..."
tar -C "${STAGE_DIR}" -czf "${DIST_DIR}/${TAR_NAME}" FolioAgent
if ! tar -tzf "${DIST_DIR}/${TAR_NAME}" | grep 'FolioAgent/lib/libfolio_rust\.so$' >/dev/null; then
  echo "ERROR: Linux tarball ${DIST_DIR}/${TAR_NAME} does not contain FolioAgent/lib/libfolio_rust.so" >&2
  exit 1
fi
sha256sum "${DIST_DIR}/${TAR_NAME}" > "${DIST_DIR}/${TAR_NAME}.sha256"

# AppImage packaging
APPIMAGETOOL_BIN="${APPIMAGETOOL:-$(command -v appimagetool || command -v appimagetool-x86_64.AppImage || true)}"
if [[ -n "${APPIMAGETOOL_BIN}" && -x "${APPIMAGETOOL_BIN}" ]]; then
  "${SCRIPT_DIR}/build_appimage.sh" \
    --version "${VERSION}" \
    --bundle-dir "${BUNDLE_DIR}" \
    --output-dir "${DIST_DIR}" \
    --appimagetool "${APPIMAGETOOL_BIN}"
elif [[ "${REQUIRE_APPIMAGE}" -eq 1 ]]; then
  echo "ERROR: --require-appimage was specified, but appimagetool is not installed." >&2
  exit 1
else
  echo "[FolioAgent] Skipping AppImage (appimagetool not installed)."
fi

# Debian (.deb) packaging
if command -v dpkg-deb >/dev/null 2>&1; then
  "${ROOT_DIR}/packaging/debian/build_deb.sh" \
    --version "${VERSION}" \
    --bundle-dir "${BUNDLE_DIR}" \
    --output-dir "${DIST_DIR}"
elif [[ "${REQUIRE_DEB}" -eq 1 ]]; then
  echo "ERROR: --require-deb was specified, but dpkg-deb is not installed." >&2
  exit 1
else
  echo "[FolioAgent] Skipping .deb package (dpkg-deb not installed)."
fi

echo "[FolioAgent] Linux release artifacts ready in ${DIST_DIR}"
