# Debian / Ubuntu Packaging & APT Repository

FolioAgent builds a native `amd64` `.deb` package (`folio-agent_<version>_amd64.deb`) compatible with **Debian 12/13**, **Ubuntu 22.04/24.04+**, **Linux Mint**, **Pop!_OS**, and other Debian-based distributions (handling both `libgtk-3-0` and the `t64` transition package `libgtk-3-0t64`).

## Direct `.deb` Installation

Download `folio-agent_<version>_amd64.deb` from GitHub Releases and install with `apt` (so system dependencies are resolved automatically):

```bash
sudo apt install ./folio-agent_1.0.0_amd64.deb
```

## Building `.deb` Locally

```bash
./packaging/linux/build_linux_release.sh --require-deb
# or from an existing build/linux/x64/release/bundle:
./packaging/debian/build_deb.sh
```

## Automated Signed APT Repository (GitHub Actions + GitHub Pages)

`.github/workflows/apt-release.yml` automatically builds, GPG-signs, and deploys the static APT repository to GitHub Pages (`https://agapa-co.github.io/FolioAgent/apt/`) whenever a version tag (`v*`) is released by `.github/workflows/release.yml` (or when triggered manually via **Actions → APT Repository Release → Run workflow**).

### Required Setup
1. In GitHub **Settings → Pages**, set **Source** to **GitHub Actions**.
2. In GitHub **Settings → Environments → `github-pages`** (not **Rules → Rulesets**), under **Deployment branches and tags**, click **Add deployment branch or tag rule**, select **Tag**, and add `v*` so version tag releases are allowed to deploy to GitHub Pages.
3. Add the following secret(s) (in Repository secrets or the `release` environment):
   - `APT_GPG_PRIVATE_KEY` *(required)*: ASCII-armored GPG private key (`gpg --armor --export-secret-keys <KEY_ID>`).
   - `APT_GPG_PASSPHRASE` *(optional)*: Passphrase if the GPG key is passphrase-protected.
   - `APT_GPG_KEY_ID` *(optional)*: GPG key fingerprint (auto-detected from `APT_GPG_PRIVATE_KEY` if omitted).

If `APT_GPG_PRIVATE_KEY` is not set, the workflow skips cleanly without failing the release.

## Manual Hosting of a Signed APT Repository (e.g. GitHub Pages)

To let users install and upgrade FolioAgent with `sudo apt update && sudo apt install folio-agent`:

1. Create a dedicated GPG signing key (or import one into CI secrets).
2. Generate the static APT repository from your `.deb` files:
   ```bash
   sudo apt-get install -y dpkg-dev apt-utils gnupg
   APT_GPG_KEY_ID="<YOUR_GPG_KEY_ID>" ./packaging/debian/generate_apt_repo.sh dist/linux dist/apt-repo
   ```
3. Publish `dist/apt-repo` to GitHub Pages (for example `https://agapa-co.github.io/FolioAgent/apt/`).
4. Users add the repository once using the modern DEB822 / `signed-by` pattern:
   ```bash
   curl -fsSL https://agapa-co.github.io/FolioAgent/apt/folio-agent.gpg \
     | sudo tee /usr/share/keyrings/folio-agent.gpg >/dev/null
   echo "deb [arch=amd64 signed-by=/usr/share/keyrings/folio-agent.gpg] https://agapa-co.github.io/FolioAgent/apt stable main" \
     | sudo tee /etc/apt/sources.list.d/folio-agent.list
   sudo apt update && sudo apt install folio-agent
   ```
