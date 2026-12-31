# Publishing FolioAgent to WinGet (`microsoft/winget-pkgs`)

FolioAgent can be published to the official Windows Package Manager community repository (`microsoft/winget-pkgs`). WinGet natively supports Inno Setup installers (`InstallerType: inno`), GitHub Release direct download URLs, and unsigned installers.

## Prerequisites

1. A published immutable GitHub Release tag (for example `v1.0.0`) containing `FolioAgent-v1.0.0-windows-x64-setup.exe` and `SHA256SUMS.txt`.
2. A Windows 10/11 machine (for first-time manifest validation & submission).

## First-Time Submission

1. Replace `REPLACE_WITH_64_HEX_UPPERCASE_SHA256_FROM_RELEASE_SHA256SUMS` in `Agapa.FolioAgent.installer.yaml` with the uppercase SHA-256 hash of `FolioAgent-v1.0.0-windows-x64-setup.exe` from `SHA256SUMS.txt`.
2. Validate the manifests locally on Windows:
   ```powershell
   winget validate --manifest packaging\windows\winget\manifests\a\Agapa\FolioAgent\1.0.0
   ```
3. Test installation locally from the manifest (enable local manifests once with `winget settings --enable LocalManifestFiles`):
   ```powershell
   winget install --manifest packaging\windows\winget\manifests\a\Agapa\FolioAgent\1.0.0
   ```
4. Submit the initial PR to `microsoft/winget-pkgs` using `wingetcreate` (or `komac`):
   ```powershell
   winget install Microsoft.WingetCreate
   wingetcreate submit packaging\windows\winget\manifests\a\Agapa\FolioAgent\1.0.0
   ```

## Automated Updates on Future Releases

Once your initial `Agapa.FolioAgent` PR is merged into `microsoft/winget-pkgs`:

1. Create a GitHub Personal Access Token (`public_repo` scope) on the account that will open PRs to `microsoft/winget-pkgs`.
2. Add it as a repository secret named `WINGET_GITHUB_TOKEN`.
3. `.github/workflows/winget-release.yml` will automatically submit version bump PRs to `microsoft/winget-pkgs` whenever you publish a new GitHub Release (or trigger it manually via **Actions → WinGet Release → Run workflow**).

## Notes on Unsigned Installers

- WinGet accepts unsigned Inno Setup installers; however, end users on Windows without an Authenticode code-signing certificate may see a SmartScreen warning on manual installs, and strict enterprise WDAC policies may block unsigned executables.
- If you later add a Windows Authenticode certificate via `WINDOWS_SIGN_PFX_BASE64`, no manifest schema changes are required—only the installer SHA-256 updates on the next release.
