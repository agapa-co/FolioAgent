#!/usr/bin/env bash
set -euo pipefail

# Builds a Debian/Ubuntu amd64 (.deb) package from an existing Flutter Linux bundle.
# Usage:
#   ./packaging/debian/build_deb.sh [--version <ver>] [--bundle-dir <dir>] [--output-dir <dir>] [--maintainer "<name> <email>"]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
cd "${ROOT_DIR}"

VERSION="$(awk '/^version:/ {print $2; exit}' pubspec.yaml | tr -d "\"'\r" | cut -d+ -f1)"
VERSION="${VERSION:-1.0.0}"
BUNDLE_DIR="${ROOT_DIR}/build/linux/x64/release/bundle"
OUTPUT_DIR="${ROOT_DIR}/dist/linux"
MAINTAINER="${DEB_MAINTAINER:-Agapa <noreply@agapa.dev>}"
PACKAGE_NAME="folio-agent"
ARCH="amd64"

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
    --maintainer)
      MAINTAINER="$2"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if ! command -v dpkg-deb >/dev/null 2>&1; then
  echo "ERROR: dpkg-deb is required to build .deb packages." >&2
  exit 1
fi

if [[ ! -x "${BUNDLE_DIR}/folio_agent" ]]; then
  echo "ERROR: Missing Linux release executable at ${BUNDLE_DIR}/folio_agent" >&2
  exit 1
fi

if [[ ! -s "${BUNDLE_DIR}/lib/libfolio_rust.so" ]]; then
  echo "ERROR: Missing bundled Rust engine at ${BUNDLE_DIR}/lib/libfolio_rust.so" >&2
  exit 1
fi

mkdir -p "${OUTPUT_DIR}"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "${STAGE_DIR}"' EXIT

PKG_DIR="${STAGE_DIR}/${PACKAGE_NAME}_${VERSION}_${ARCH}"
mkdir -p \
  "${PKG_DIR}/DEBIAN" \
  "${PKG_DIR}/opt/folio-agent" \
  "${PKG_DIR}/usr/bin" \
  "${PKG_DIR}/usr/share/applications" \
  "${PKG_DIR}/usr/share/icons/hicolor/256x256/apps" \
  "${PKG_DIR}/usr/share/metainfo" \
  "${PKG_DIR}/usr/share/doc/${PACKAGE_NAME}"

# Copy relocatable Flutter + embedded Rust bundle
cp -a "${BUNDLE_DIR}/." "${PKG_DIR}/opt/folio-agent/"
chmod 755 "${PKG_DIR}/opt/folio-agent/folio_agent"

# CLI & launcher symlinks
ln -s /opt/folio-agent/folio_agent "${PKG_DIR}/usr/bin/folio_agent"
ln -s /opt/folio-agent/folio_agent "${PKG_DIR}/usr/bin/folio-agent"

# Desktop entry
cp "${ROOT_DIR}/linux/assets/dev.agapa.folioagent.desktop" \
  "${PKG_DIR}/usr/share/applications/dev.agapa.folioagent.desktop"
sed -i 's|^Exec=.*|Exec=/usr/bin/folio_agent %U|' \
  "${PKG_DIR}/usr/share/applications/dev.agapa.folioagent.desktop"
chmod 644 "${PKG_DIR}/usr/share/applications/dev.agapa.folioagent.desktop"

# Icon
if [[ -f "${ROOT_DIR}/linux/assets/app_icon.png" ]]; then
  cp "${ROOT_DIR}/linux/assets/app_icon.png" \
    "${PKG_DIR}/usr/share/icons/hicolor/256x256/apps/dev.agapa.folioagent.png"
  chmod 644 "${PKG_DIR}/usr/share/icons/hicolor/256x256/apps/dev.agapa.folioagent.png"
fi

# AppStream metadata
if [[ -f "${ROOT_DIR}/linux/assets/dev.agapa.folioagent.metainfo.xml" ]]; then
  cp "${ROOT_DIR}/linux/assets/dev.agapa.folioagent.metainfo.xml" \
    "${PKG_DIR}/usr/share/metainfo/dev.agapa.folioagent.metainfo.xml"
  chmod 644 "${PKG_DIR}/usr/share/metainfo/dev.agapa.folioagent.metainfo.xml"
fi

# Debian copyright file
cat > "${PKG_DIR}/usr/share/doc/${PACKAGE_NAME}/copyright" <<'EOF'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Upstream-Name: FolioAgent
Source: https://github.com/agapa-co/FolioAgent

Files: *
Copyright: 2025-2026 Agapa
License: GPL-3.0-or-later
 See /usr/share/common-licenses/GPL-3 or https://github.com/agapa-co/FolioAgent/blob/main/LICENSE.
EOF
if [[ -f "${ROOT_DIR}/LICENSE" ]]; then
  cp "${ROOT_DIR}/LICENSE" "${PKG_DIR}/usr/share/doc/${PACKAGE_NAME}/LICENSE"
  chmod 644 "${PKG_DIR}/usr/share/doc/${PACKAGE_NAME}/LICENSE"
fi
chmod 644 "${PKG_DIR}/usr/share/doc/${PACKAGE_NAME}/copyright"

# Compute Installed-Size in KiB
INSTALLED_SIZE="$(du -sk "${PKG_DIR}/opt" "${PKG_DIR}/usr" | awk '{sum += $1} END {print sum}')"

# DEBIAN/control — uses t64 alternatives so a single .deb installs cleanly across
# Debian 12/13, Ubuntu 22.04/24.04+, Linux Mint, and Pop!_OS.
cat > "${PKG_DIR}/DEBIAN/control" <<EOF
Package: ${PACKAGE_NAME}
Version: ${VERSION}
Section: utils
Priority: optional
Architecture: ${ARCH}
Installed-Size: ${INSTALLED_SIZE}
Depends: libc6, libgcc-s1, libstdc++6, libgtk-3-0t64 | libgtk-3-0, libglib2.0-0t64 | libglib2.0-0, libsecret-1-0, liblzma5
Recommends: libvulkan1
Suggests: tesseract-ocr
Maintainer: ${MAINTAINER}
Homepage: https://github.com/agapa-co/FolioAgent
Description: Privacy-first offline document intelligence and local AI agent
 FolioAgent indexes, searches, annotates, and chats with your local documents
 completely offline using SQLite FTS5, ONNX embeddings, local GGUF/LiteRT-LM
 models, offline OCR, and an embedded zero-network Rust compute engine.
EOF
chmod 644 "${PKG_DIR}/DEBIAN/control"

cat > "${PKG_DIR}/DEBIAN/postinst" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
exit 0
EOF
chmod 755 "${PKG_DIR}/DEBIAN/postinst"

cat > "${PKG_DIR}/DEBIAN/postrm" <<'EOF'
#!/bin/sh
set -e
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database -q /usr/share/applications || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true
fi
exit 0
EOF
chmod 755 "${PKG_DIR}/DEBIAN/postrm"

DEB_PATH="${OUTPUT_DIR}/${PACKAGE_NAME}_${VERSION}_${ARCH}.deb"
rm -f "${DEB_PATH}"

echo "[FolioAgent] Building Debian package ${DEB_PATH}..."
dpkg-deb --build --root-owner-group "${PKG_DIR}" "${DEB_PATH}"

# Audit resulting .deb contents
if ! dpkg-deb -c "${DEB_PATH}" | grep '/opt/folio-agent/lib/libfolio_rust\.so$' >/dev/null; then
  echo "ERROR: ${DEB_PATH} is missing /opt/folio-agent/lib/libfolio_rust.so" >&2
  exit 1
fi
if ! dpkg-deb -c "${DEB_PATH}" | grep '/usr/bin/folio_agent -> /opt/folio-agent/folio_agent' >/dev/null; then
  echo "ERROR: ${DEB_PATH} is missing /usr/bin/folio_agent symlink" >&2
  exit 1
fi

sha256sum "${DEB_PATH}" > "${DEB_PATH}.sha256"
echo "[FolioAgent] Debian package ready: ${DEB_PATH}"
