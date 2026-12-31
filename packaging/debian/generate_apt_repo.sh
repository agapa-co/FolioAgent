#!/usr/bin/env bash
set -euo pipefail

# Generates a static APT repository directory (suitable for GitHub Pages or S3/Cloudflare R2)
# from one or more built .deb packages.
#
# Usage:
#   ./packaging/debian/generate_apt_repo.sh <deb-dir> <out-repo-dir>
#
# Optional GPG signing (recommended for production APT repos):
#   APT_GPG_KEY_ID=<gpg-fingerprint> ./packaging/debian/generate_apt_repo.sh dist/linux dist/apt-repo
#   # For non-interactive CI signing with a passphrase-protected key:
#   APT_GPG_KEY_ID=<gpg-fingerprint> APT_GPG_PASSPHRASE=<pass> ./packaging/debian/generate_apt_repo.sh dist/linux dist/apt-repo

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <deb-dir> <out-repo-dir>" >&2
  exit 1
fi

DEB_DIR="$1"
REPO_DIR="$2"

for cmd in dpkg-scanpackages apt-ftparchive gzip; do
  if ! command -v "${cmd}" >/dev/null 2>&1; then
    echo "ERROR: Required command '${cmd}' not found (install dpkg-dev and apt-utils)." >&2
    exit 1
  fi
done

shopt -s nullglob
DEBS=("${DEB_DIR}"/*.deb)
shopt -u nullglob
if [[ ${#DEBS[@]} -eq 0 ]]; then
  echo "ERROR: No .deb packages found in ${DEB_DIR}" >&2
  exit 1
fi

POOL_DIR="${REPO_DIR}/pool/main"
DIST_DIR="${REPO_DIR}/dists/stable"
BIN_DIR="${DIST_DIR}/main/binary-amd64"
mkdir -p "${POOL_DIR}" "${BIN_DIR}"

cp -f "${DEBS[@]}" "${POOL_DIR}/"

(
  cd "${REPO_DIR}"
  dpkg-scanpackages --arch amd64 pool/main > "dists/stable/main/binary-amd64/Packages"
  gzip -9c "dists/stable/main/binary-amd64/Packages" > "dists/stable/main/binary-amd64/Packages.gz"
)

apt-ftparchive \
  -o APT::FTPArchive::Release::Origin="FolioAgent" \
  -o APT::FTPArchive::Release::Label="FolioAgent APT Repository" \
  -o APT::FTPArchive::Release::Suite="stable" \
  -o APT::FTPArchive::Release::Codename="stable" \
  -o APT::FTPArchive::Release::Architectures="amd64" \
  -o APT::FTPArchive::Release::Components="main" \
  release "${DIST_DIR}" > "${DIST_DIR}/Release"

if [[ -n "${APT_GPG_KEY_ID:-}" ]]; then
  gpg --batch --yes --default-key "${APT_GPG_KEY_ID}" --armor --export > "${REPO_DIR}/folio-agent.gpg.asc"
  gpg --batch --yes --default-key "${APT_GPG_KEY_ID}" --export > "${REPO_DIR}/folio-agent.gpg"

  GPG_SIGN_ARGS=(--batch --yes --default-key "${APT_GPG_KEY_ID}")
  if [[ -n "${APT_GPG_PASSPHRASE:-}" ]]; then
    GPG_SIGN_ARGS+=(--pinentry-mode loopback --passphrase-fd 0)
    printf '%s' "${APT_GPG_PASSPHRASE}" | gpg "${GPG_SIGN_ARGS[@]}" -abs -o "${DIST_DIR}/Release.gpg" "${DIST_DIR}/Release"
    printf '%s' "${APT_GPG_PASSPHRASE}" | gpg "${GPG_SIGN_ARGS[@]}" --clearsign -o "${DIST_DIR}/InRelease" "${DIST_DIR}/Release"
  else
    gpg "${GPG_SIGN_ARGS[@]}" -abs -o "${DIST_DIR}/Release.gpg" "${DIST_DIR}/Release"
    gpg "${GPG_SIGN_ARGS[@]}" --clearsign -o "${DIST_DIR}/InRelease" "${DIST_DIR}/Release"
  fi
  echo "[APT] Signed APT repository metadata with GPG key ${APT_GPG_KEY_ID}."
else
  echo "[APT] APT_GPG_KEY_ID not set; generated unsigned APT metadata (set APT_GPG_KEY_ID for production repos)."
fi

echo "[APT] Static APT repository generated in ${REPO_DIR}"
