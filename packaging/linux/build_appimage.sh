#!/usr/bin/env bash
set -euo pipefail

# Builds a self-contained Linux x86_64 AppImage from an existing Flutter Linux bundle.
# Usage:
#   ./packaging/linux/build_appimage.sh [--version <ver>] [--bundle-dir <dir>] [--output-dir <dir>] [--appimagetool <path>]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
cd "${ROOT_DIR}"

VERSION="$(awk '/^version:/ {print $2; exit}' pubspec.yaml | tr -d "\"'\r" | cut -d+ -f1)"
VERSION="${VERSION:-1.0.0}"
BUNDLE_DIR="${ROOT_DIR}/build/linux/x64/release/bundle"
OUTPUT_DIR="${ROOT_DIR}/dist/linux"
APPIMAGETOOL="${APPIMAGETOOL:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --version)
      VERSION="$2"
      shift 2
      ;;
    --bundle-dir)
      BUNDLE_DIR="$2"
      shift 2
      ;;
    --output-dir)
      OUTPUT_DIR="$2"
      shift 2
      ;;
    --appimagetool)
      APPIMAGETOOL="$2"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if [[ ! -x "${BUNDLE_DIR}/folio_agent" ]]; then
  echo "ERROR: Missing Linux release executable at ${BUNDLE_DIR}/folio_agent" >&2
  exit 1
fi

if [[ ! -s "${BUNDLE_DIR}/lib/libfolio_rust.so" ]]; then
  echo "ERROR: Missing bundled Rust engine at ${BUNDLE_DIR}/lib/libfolio_rust.so" >&2
  exit 1
fi

if [[ -z "${APPIMAGETOOL}" ]]; then
  APPIMAGETOOL="$(command -v appimagetool || command -v appimagetool-x86_64.AppImage || true)"
fi

if [[ -z "${APPIMAGETOOL}" || ! -x "${APPIMAGETOOL}" ]]; then
  echo "ERROR: appimagetool not found. Install appimagetool or pass --appimagetool <path>." >&2
  exit 1
fi

mkdir -p "${OUTPUT_DIR}"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGE_DIR}"' EXIT

APPDIR="${STAGE_DIR}/FolioAgent.AppDir"
mkdir -p \
  "${APPDIR}/usr/lib/folio-agent" \
  "${APPDIR}/usr/bin" \
  "${APPDIR}/usr/share/applications" \
  "${APPDIR}/usr/share/icons/hicolor/256x256/apps" \
  "${APPDIR}/usr/share/metainfo"

# Keep executable, lib/, and data/ together so Flutter's $ORIGIN/lib RPATH and
# relative data/ asset resolution work identically inside the mounted AppImage.
cp -a "${BUNDLE_DIR}/." "${APPDIR}/usr/lib/folio-agent/"
ln -s ../lib/folio-agent/folio_agent "${APPDIR}/usr/bin/folio_agent"

# Desktop entry (root of AppDir + freedesktop standard path)
cp "${ROOT_DIR}/linux/assets/dev.agapa.folioagent.desktop" "${APPDIR}/dev.agapa.folioagent.desktop"
cp "${ROOT_DIR}/linux/assets/dev.agapa.folioagent.desktop" "${APPDIR}/usr/share/applications/dev.agapa.folioagent.desktop"

# Icon (root of AppDir, .DirIcon, and hicolor theme)
if [[ -f "${ROOT_DIR}/linux/assets/app_icon.png" ]]; then
  cp "${ROOT_DIR}/linux/assets/app_icon.png" "${APPDIR}/dev.agapa.folioagent.png"
  cp "${ROOT_DIR}/linux/assets/app_icon.png" "${APPDIR}/usr/share/icons/hicolor/256x256/apps/dev.agapa.folioagent.png"
  ln -s dev.agapa.folioagent.png "${APPDIR}/.DirIcon"
fi

# AppStream metadata
if [[ -f "${ROOT_DIR}/linux/assets/dev.agapa.folioagent.metainfo.xml" ]]; then
  cp "${ROOT_DIR}/linux/assets/dev.agapa.folioagent.metainfo.xml" \
    "${APPDIR}/usr/share/metainfo/dev.agapa.folioagent.metainfo.xml"
fi

cat > "${APPDIR}/AppRun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LD_LIBRARY_PATH="${HERE}/usr/lib/folio-agent/lib:${LD_LIBRARY_PATH:-}"
export XDG_DATA_DIRS="${HERE}/usr/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
exec "${HERE}/usr/lib/folio-agent/folio_agent" "$@"
EOF
chmod +x "${APPDIR}/AppRun"

APPIMAGE_PATH="${OUTPUT_DIR}/FolioAgent-v${VERSION}-linux-x86_64.AppImage"
rm -f "${APPIMAGE_PATH}"

echo "[FolioAgent] Packaging AppImage ${APPIMAGE_PATH}..."
APPIMAGE_EXTRACT_AND_RUN=1 ARCH=x86_64 "${APPIMAGETOOL}" --no-appstream "${APPDIR}" "${APPIMAGE_PATH}"
chmod +x "${APPIMAGE_PATH}"
sha256sum "${APPIMAGE_PATH}" > "${APPIMAGE_PATH}.sha256"

echo "[FolioAgent] AppImage ready: ${APPIMAGE_PATH}"
