# Publishing `folio-agent-bin` to the AUR

This directory contains the ready-to-publish Arch User Repository (AUR) binary package for **FolioAgent** (`folio-agent-bin`).

## Prerequisites

1. An [AUR account](https://aur.archlinux.org/register) with your SSH public key added to your profile.
2. An immutable GitHub Release tag (for example `v1.0.0`) containing `FolioAgent-v1.0.0-linux-x64.tar.gz` and `SHA256SUMS.txt`.

## Automated Publishing (GitHub Actions)

`.github/workflows/aur-release.yml` automatically updates and pushes `PKGBUILD` and `.SRCINFO` to `aur.archlinux.org` whenever a version tag (`v*`) is released by `.github/workflows/release.yml` (or when triggered manually via **Actions → AUR Release → Run workflow**).

### Required GitHub Secret
- `AUR_SSH_PRIVATE_KEY`: Private SSH key whose public key is added to your [AUR account](https://aur.archlinux.org/account/). (Can be set in Repository secrets or the `release` environment.)

### Optional GitHub Variables
- `AUR_GIT_NAME`: Git commit author name for AUR commits (default: `Agapa`).
- `AUR_GIT_EMAIL`: Git commit author email for AUR commits (default: `noreply@agapa.dev`).

If `AUR_SSH_PRIVATE_KEY` is not set, the workflow skips cleanly without failing the release.

## Manual First-Time / Local Publish

```bash
# 1. Populate the real SHA-256 from GitHub Releases and regenerate .SRCINFO
./packaging/aur/folio-agent-bin/update_aur.sh 1.0.0

# 2. Verify locally on Arch Linux
cd packaging/aur/folio-agent-bin
makepkg -si
namcap PKGBUILD folio-agent-bin-*.pkg.tar.zst

# 3. Clone the new AUR repository (AUR creates it automatically on first push)
cd /tmp
git clone ssh://aur@aur.archlinux.org/folio-agent-bin.git
cp /path/to/FolioAgent/packaging/aur/folio-agent-bin/PKGBUILD folio-agent-bin/
cp /path/to/FolioAgent/packaging/aur/folio-agent-bin/.SRCINFO folio-agent-bin/

# 4. Commit and push to AUR
cd folio-agent-bin
git add PKGBUILD .SRCINFO
git commit -m "Initial import: folio-agent-bin 1.0.0"
git push -u origin master
```

## Updating for New Releases

```bash
./packaging/aur/folio-agent-bin/update_aur.sh <new-version>
# Test with makepkg -si, then copy PKGBUILD + .SRCINFO to your AUR clone and git push.
```

## User Installation (Once Published)

```bash
yay -S folio-agent-bin
# or
paru -S folio-agent-bin
```
