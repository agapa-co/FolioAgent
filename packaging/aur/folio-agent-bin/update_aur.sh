#!/usr/bin/env bash
set -euo pipefail

# Updates PKGBUILD and .SRCINFO for a published GitHub Release tag v<version>.
# Usage:
#   ./packaging/aur/folio-agent-bin/update_aur.sh 1.0.0 [sha256]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <version> [sha256]" >&2
  exit 1
fi

VERSION="${1#v}"
SHA256="${2:-}"
REPO="agapa-co/FolioAgent"
ASSET_NAME="FolioAgent-v${VERSION}-linux-x64.tar.gz"
SUMS_URL="https://github.com/${REPO}/releases/download/v${VERSION}/SHA256SUMS.txt"

if [[ -z "${SHA256}" ]]; then
  echo "[AUR] Fetching SHA-256 for ${ASSET_NAME} from ${SUMS_URL}..."
  SHA256="$(curl -fsSL "${SUMS_URL}" | awk -v f="${ASSET_NAME}" '$2 == f || $2 == "*"f {print $1; exit}')"
  if [[ -z "${SHA256}" ]]; then
    echo "ERROR: Could not find ${ASSET_NAME} in ${SUMS_URL}. Pass the SHA-256 as the second argument." >&2
    exit 1
  fi
fi

if [[ ! "${SHA256}" =~ ^[0-9a-fA-F]{64}$ ]]; then
  echo "ERROR: Invalid SHA-256 checksum: ${SHA256}" >&2
  exit 1
fi

sed -i "s|^pkgver=.*|pkgver=${VERSION}|" PKGBUILD
sed -i "s|^pkgrel=.*|pkgrel=1|" PKGBUILD
sed -i "s|^sha256sums=.*|sha256sums=('${SHA256}')|" PKGBUILD

if command -v makepkg >/dev/null 2>&1; then
  makepkg --printsrcinfo > .SRCINFO
  echo "[AUR] Regenerated .SRCINFO via makepkg --printsrcinfo."
else
  sed -i "s|^\tpkgver = .*|\tpkgver = ${VERSION}|" .SRCINFO
  sed -i "s|^\tpkgrel = .*|\tpkgrel = 1|" .SRCINFO
  sed -i "s|^\tsource = .*|\tsource = folio-agent-bin-${VERSION}.tar.gz::https://github.com/${REPO}/releases/download/v${VERSION}/${ASSET_NAME}|" .SRCINFO
  sed -i "s|^\tsha256sums = .*|\tsha256sums = ${SHA256}|" .SRCINFO
  echo "[AUR] Updated .SRCINFO directly (makepkg not installed on this host)."
fi

echo "[AUR] Ready for v${VERSION} (sha256=${SHA256})."
echo "Next steps (on Arch Linux):"
echo "  1. Test locally: makepkg -si && namcap PKGBUILD folio-agent-bin-*.pkg.tar.zst"
echo "  2. Copy PKGBUILD and .SRCINFO into your ssh://aur@aur.archlinux.org/folio-agent-bin.git clone and git push."
