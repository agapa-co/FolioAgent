<#
.SYNOPSIS
Builds and packages FolioAgent for Windows 10/11 x64:
1. `flutter build windows --release` (unless -SkipBuild is passed)
2. Audits bundled native runtime DLLs and bundles MSVC x64 CRT DLLs for clean PCs
3. Optional Authenticode code signing via `signtool.exe`
4. Windows Portable `.zip` (with `portable.flag` enabled) + `.sha256`
5. Inno Setup installer `.exe` (via `ISCC.exe`) + `.sha256`

.EXAMPLE
powershell -ExecutionPolicy Bypass -File packaging\windows\build_windows_release.ps1

.EXAMPLE
powershell -ExecutionPolicy Bypass -File packaging\windows\build_windows_release.ps1 -SkipBuild -RequireInstaller
#>
[CmdletBinding()]
param(
  [switch]$SkipBuild,
  [switch]$SkipPortable,
  [switch]$SkipInstaller,
  [switch]$RequireInstaller,
  [switch]$SkipVcRedist,
  [string]$Version = "",
  [string]$BuildNumber = "",
  [string]$SignPfxPath = $env:WINDOWS_SIGN_PFX_PATH,
  [string]$SignPfxPassword = $env:WINDOWS_SIGN_PFX_PASSWORD,
  [string]$TimestampUrl = "http://timestamp.digicert.com"
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\..")).Path
Set-Location $RepoRoot

function Get-PubspecVersionInfo {
  param([string]$PubspecPath)
  $match = Select-String -Path $PubspecPath -Pattern '^\s*version:\s*([^\s#]+)' | Select-Object -First 1
  if (-not $match) {
    return @{ Display = "1.0.0"; Numeric = "1.0.0.0" }
  }
  $raw = $match.Matches[0].Groups[1].Value.Trim().Trim('"', "'")
  $parts = $raw -split '\+', 2
  $display = $parts[0]
  $buildNum = if ($parts.Count -gt 1 -and $parts[1] -match '^\d+$') { $parts[1] } else { "0" }
  # Strip any semver prerelease suffix (-beta.1) for Windows numeric VersionInfoVersion (A.B.C.D)
  $core = ($display -split '-', 2)[0]
  $nums = @($core -split '\.' | ForEach-Object { if ($_ -match '^\d+$') { $_ } else { "0" } })
  while ($nums.Count -lt 3) { $nums += "0" }
  $numeric = "$($nums[0]).$($nums[1]).$($nums[2]).$buildNum"
  return @{ Display = $display; Numeric = $numeric }
}

function Find-Iscc {
  $cmd = Get-Command "ISCC.exe" -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }

  $baseDirs = @(
    ${env:ProgramFiles(x86)},
    $env:ProgramFiles,
    $env:LOCALAPPDATA
  )
  $relPaths = @(
    "Inno Setup 6\ISCC.exe",
    "Inno Setup 6\ISCC.exe",
    "Programs\Inno Setup 6\ISCC.exe"
  )
  for ($i = 0; $i -lt $baseDirs.Count; $i++) {
    if (-not [string]::IsNullOrWhiteSpace($baseDirs[$i])) {
      $candidate = Join-Path $baseDirs[$i] $relPaths[$i]
      if (Test-Path $candidate) {
        return $candidate
      }
    }
  }
  return $null
}

function Find-SignTool {
  $cmd = Get-Command "signtool.exe" -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }

  if (-not [string]::IsNullOrWhiteSpace(${env:ProgramFiles(x86)})) {
    $kitsRoot = Join-Path ${env:ProgramFiles(x86)} "Windows Kits\10\bin"
    if (Test-Path $kitsRoot) {
      $found = Get-ChildItem -Path $kitsRoot -Filter "signtool.exe" -Recurse -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match '\\x64\\signtool\.exe$' } |
        Sort-Object FullName -Descending |
        Select-Object -First 1
      if ($found) { return $found.FullName }
    }
  }
  return $null
}

function Invoke-CodeSign {
  param(
    [string]$FilePath,
    [string]$PfxPath,
    [string]$PfxPassword,
    [string]$TimestampServer
  )
  if ([string]::IsNullOrWhiteSpace($PfxPath)) { return }
  if (-not (Test-Path $PfxPath)) {
    throw "Signing certificate not found at $PfxPath"
  }
  $signTool = Find-SignTool
  if (-not $signTool) {
    throw "signtool.exe not found; install the Windows 10/11 SDK or add signtool.exe to PATH."
  }
  Write-Host "[FolioAgent] Signing $(Split-Path -Leaf $FilePath)..."
  $signArgs = @("sign", "/fd", "SHA256", "/f", $PfxPath, "/tr", $TimestampServer, "/td", "SHA256")
  if (-not [string]::IsNullOrEmpty($PfxPassword)) {
    $signArgs += @("/p", $PfxPassword)
  }
  $signArgs += $FilePath
  & $signTool @signArgs
  if ($LASTEXITCODE -ne 0) {
    throw "signtool.exe failed for $FilePath with exit code $LASTEXITCODE"
  }
}

function Copy-VcRuntimeDlls {
  param([string]$TargetDir)

  $crtDlls = @(
    "vcruntime140.dll",
    "vcruntime140_1.dll",
    "msvcp140.dll",
    "msvcp140_1.dll",
    "msvcp140_2.dll",
    "concrt140.dll"
  )
  $optionalDlls = @("vcomp140.dll")

  $searchDirs = New-Object System.Collections.Generic.List[string]

  # 1. Discover Visual Studio (supports VS 2019, VS 2022, VS 2026 / v18+) via vswhere.exe
  if (-not [string]::IsNullOrWhiteSpace(${env:ProgramFiles(x86)})) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path $vswhere) {
      $vsPath = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null | Select-Object -First 1)
      if ($vsPath) {
        $redistBase = Join-Path $vsPath "VC\Redist\MSVC"
        if (Test-Path $redistBase) {
          $versionDirs = Get-ChildItem -Path $redistBase -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending
          foreach ($verDir in $versionDirs) {
            $x64Sub = Join-Path $verDir.FullName "x64"
            if (Test-Path $x64Sub) {
              Get-ChildItem -Path $x64Sub -Directory -Filter "Microsoft.VC*.CRT" -ErrorAction SilentlyContinue |
                ForEach-Object { $searchDirs.Add($_.FullName) }
              Get-ChildItem -Path $x64Sub -Directory -Filter "Microsoft.VC*.OpenMP" -ErrorAction SilentlyContinue |
                ForEach-Object { $searchDirs.Add($_.FullName) }
            }
          }
        }
      }
    }
  }

  # 2. Check VCToolsRedistDir environment variable (set inside Developer PowerShell)
  if (-not [string]::IsNullOrWhiteSpace($env:VCToolsRedistDir) -and (Test-Path $env:VCToolsRedistDir)) {
    $x64Dir = Join-Path $env:VCToolsRedistDir "x64"
    if (Test-Path $x64Dir) {
      Get-ChildItem -Path $x64Dir -Directory -Filter "Microsoft.VC*.CRT" -ErrorAction SilentlyContinue |
        ForEach-Object { $searchDirs.Add($_.FullName) }
      Get-ChildItem -Path $x64Dir -Directory -Filter "Microsoft.VC*.OpenMP" -ErrorAction SilentlyContinue |
        ForEach-Object { $searchDirs.Add($_.FullName) }
    }
  }

  # 3. Fallback to System32
  if (-not [string]::IsNullOrWhiteSpace($env:SystemRoot)) {
    $sys32 = Join-Path $env:SystemRoot "System32"
    if (Test-Path $sys32) {
      $searchDirs.Add($sys32)
    }
  }

  $bundled = New-Object System.Collections.Generic.List[string]
  foreach ($dll in ($crtDlls + $optionalDlls)) {
    $dest = Join-Path $TargetDir $dll
    if (Test-Path $dest) { continue }
    $copied = $false
    foreach ($dir in $searchDirs) {
      $src = Join-Path $dir $dll
      if (Test-Path $src) {
        Copy-Item -Path $src -Destination $dest -Force
        $bundled.Add($dll)
        $copied = $true
        break
      }
    }
    if (-not $copied -and ($crtDlls -contains $dll)) {
      Write-Warning "[FolioAgent] Could not locate VC++ runtime DLL '$dll'; clean Windows machines may require the Microsoft VC++ Redistributable (x64)."
    }
  }

  if ($bundled.Count -gt 0) {
    Write-Host "[FolioAgent] Bundled VC++ runtime DLLs: $($bundled -join ', ')"
  }
}

function Get-PeExportedSymbols {
  param([string]$DllPath)

  $bytes = [System.IO.File]::ReadAllBytes($DllPath)
  if ($bytes.Length -lt 0x40 -or [BitConverter]::ToUInt16($bytes, 0) -ne 0x5A4D) {
    throw "Not a valid PE binary: $DllPath"
  }
  $peOffset = [BitConverter]::ToInt32($bytes, 0x3C)
  if ($peOffset + 24 -gt $bytes.Length -or [BitConverter]::ToUInt32($bytes, $peOffset) -ne 0x00004550) {
    throw "Invalid PE signature in: $DllPath"
  }

  $numSections = [BitConverter]::ToUInt16($bytes, $peOffset + 6)
  $optHeaderSize = [BitConverter]::ToUInt16($bytes, $peOffset + 20)
  $optOffset = $peOffset + 24
  $magic = [BitConverter]::ToUInt16($bytes, $optOffset)
  if ($magic -eq 0x20B) {
    $exportDirEntryOffset = $optOffset + 112
  } elseif ($magic -eq 0x10B) {
    $exportDirEntryOffset = $optOffset + 96
  } else {
    throw "Unsupported PE optional header magic (0x$($magic.ToString('X'))) in: $DllPath"
  }

  $exportRva = [BitConverter]::ToUInt32($bytes, $exportDirEntryOffset)
  $exportSize = [BitConverter]::ToUInt32($bytes, $exportDirEntryOffset + 4)
  if ($exportRva -eq 0 -or $exportSize -eq 0) {
    return @()
  }

  $secTableOffset = $optOffset + $optHeaderSize
  $sections = @()
  for ($i = 0; $i -lt $numSections; $i++) {
    $s = $secTableOffset + ($i * 40)
    $vSize = [BitConverter]::ToUInt32($bytes, $s + 8)
    $vAddr = [BitConverter]::ToUInt32($bytes, $s + 12)
    $rawSize = [BitConverter]::ToUInt32($bytes, $s + 16)
    $rawPtr = [BitConverter]::ToUInt32($bytes, $s + 20)
    $sections += [PSCustomObject]@{
      VirtualAddress   = $vAddr
      Span             = [Math]::Max($vSize, $rawSize)
      PointerToRawData = $rawPtr
    }
  }

  $rvaToOffset = {
    param([uint32]$rva)
    foreach ($sec in $sections) {
      if ($rva -ge $sec.VirtualAddress -and $rva -lt ($sec.VirtualAddress + $sec.Span)) {
        return [int]($sec.PointerToRawData + ($rva - $sec.VirtualAddress))
      }
    }
    throw "Could not resolve PE RVA 0x$($rva.ToString('X')) in: $DllPath"
  }

  $dirOffset = & $rvaToOffset $exportRva
  $numNames = [BitConverter]::ToUInt32($bytes, $dirOffset + 24)
  $namesRva = [BitConverter]::ToUInt32($bytes, $dirOffset + 32)
  $namesOffset = & $rvaToOffset $namesRva

  $symbols = New-Object System.Collections.Generic.List[string]
  for ($i = 0; $i -lt $numNames; $i++) {
    $nameRva = [BitConverter]::ToUInt32($bytes, $namesOffset + ($i * 4))
    $nameStart = & $rvaToOffset $nameRva
    $nameEnd = $nameStart
    while ($nameEnd -lt $bytes.Length -and $bytes[$nameEnd] -ne 0) {
      $nameEnd++
    }
    $symbols.Add([System.Text.Encoding]::ASCII.GetString($bytes, $nameStart, $nameEnd - $nameStart))
  }
  return $symbols.ToArray()
}

function Write-Sha256File {
  param([string]$ArtifactPath)
  $hash = (Get-FileHash -Path $ArtifactPath -Algorithm SHA256).Hash.ToLowerInvariant()
  $name = Split-Path -Leaf $ArtifactPath
  $shaPath = "$ArtifactPath.sha256"
  Set-Content -Path $shaPath -Value "$hash  $name" -Encoding ASCII
  Write-Host "[FolioAgent] SHA-256 written: $shaPath"
}

$versionInfo = Get-PubspecVersionInfo -PubspecPath (Join-Path $RepoRoot "pubspec.yaml")
if ([string]::IsNullOrWhiteSpace($Version)) {
  $Version = $versionInfo.Display
  $NumericVersion = $versionInfo.Numeric
  if ($BuildNumber -match '^\d+$') {
    $parts = @($NumericVersion -split '\.')
    $NumericVersion = "$($parts[0]).$($parts[1]).$($parts[2]).$BuildNumber"
  }
} else {
  $core = ($Version -split '-', 2)[0]
  $nums = @($core -split '\.' | ForEach-Object { if ($_ -match '^\d+$') { $_ } else { "0" } })
  while ($nums.Count -lt 3) { $nums += "0" }
  $resolvedBuildNum = if ($BuildNumber -match '^\d+$') {
    $BuildNumber
  } elseif ($nums.Count -ge 4) {
    $nums[3]
  } else {
    ($versionInfo.Numeric -split '\.')[-1]
  }
  $NumericVersion = "$($nums[0]).$($nums[1]).$($nums[2]).$resolvedBuildNum"
}

Write-Host "[FolioAgent] Packaging Windows x64 release v$Version (numeric $NumericVersion)..."

$RunnerRelease = Join-Path $RepoRoot "build\windows\x64\runner\Release"
$DistDir = Join-Path $RepoRoot "dist\windows"

if (-not $SkipBuild) {
  $RustManifest = Join-Path $RepoRoot "rust\Cargo.toml"
  if (-not (Test-Path $RustManifest)) {
    throw "Missing Rust workspace manifest at $RustManifest"
  }
  if (-not (Get-Command "cargo" -ErrorAction SilentlyContinue)) {
    throw "cargo is required to build folio_rust.dll for Windows releases."
  }
  Write-Host "[FolioAgent] Building embedded Rust compute engine (Windows x64 release)..."
  & cargo build --manifest-path $RustManifest --release -p folio_ffi
  if ($LASTEXITCODE -ne 0) {
    throw "cargo build --release -p folio_ffi failed with exit code $LASTEXITCODE"
  }
  Write-Host "[FolioAgent] Running flutter build windows --release..."
  $env:FOLIO_REQUIRE_RUST = "1"
  & flutter build windows --release
  if ($LASTEXITCODE -ne 0) {
    throw "flutter build windows --release failed with exit code $LASTEXITCODE"
  }
}

$ExePath = Join-Path $RunnerRelease "folio_agent.exe"
if (-not (Test-Path $ExePath)) {
  throw "Missing build output at $ExePath"
}

Write-Host "[FolioAgent] Auditing bundled native DLLs..."
$releaseDlls = Get-ChildItem -Path $RunnerRelease -Filter "*.dll" -Recurse -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name
foreach ($expected in @("flutter_windows", "sqlite3", "onnxruntime", "pdfium", "llama")) {
  if (-not ($releaseDlls | Where-Object { $_ -like "*$expected*" })) {
    Write-Warning "[FolioAgent] Expected native DLL matching '*$expected*.dll' was not found under $RunnerRelease"
  }
}

$RustDllPath = Join-Path $RunnerRelease "folio_rust.dll"
if (-not (Test-Path $RustDllPath) -or ((Get-Item $RustDllPath).Length -le 0)) {
  throw "Required embedded Rust engine missing at $RustDllPath"
}
$rustExports = Get-PeExportedSymbols -DllPath $RustDllPath
if (-not ($rustExports -contains "folio_rust_ping")) {
  throw "folio_rust.dll is missing required exported symbol 'folio_rust_ping'."
}
$unexpectedExports = @($rustExports | Where-Object { $_ -notmatch '^folio_rust_' })
if ($unexpectedExports.Count -gt 0) {
  throw "folio_rust.dll exported non-folio_rust_* symbols: $($unexpectedExports -join ', ')"
}
Write-Host "[FolioAgent] Verified folio_rust.dll exports $($rustExports.Count) folio_rust_* symbols and zero unexpected symbols."

New-Item -ItemType Directory -Force -Path $DistDir | Out-Null

$StageRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("folio_win_stage_" + [Guid]::NewGuid().ToString("N"))
$AppStage = Join-Path $StageRoot "app"

try {
  New-Item -ItemType Directory -Force -Path $AppStage | Out-Null
  Copy-Item -Path (Join-Path $RunnerRelease "*") -Destination $AppStage -Recurse -Force

  if (-not $SkipVcRedist) {
    Copy-VcRuntimeDlls -TargetDir $AppStage
  }

  Invoke-CodeSign -FilePath (Join-Path $AppStage "folio_agent.exe") -PfxPath $SignPfxPath -PfxPassword $SignPfxPassword -TimestampServer $TimestampUrl

  # 1. Windows Portable ZIP
  if (-not $SkipPortable) {
    $PortableRoot = Join-Path $StageRoot "FolioAgent-Portable"
    New-Item -ItemType Directory -Force -Path $PortableRoot | Out-Null
    Copy-Item -Path (Join-Path $AppStage "*") -Destination $PortableRoot -Recurse -Force
    Set-Content -Path (Join-Path $PortableRoot "portable.flag") -Value "FolioAgent Portable Mode" -Encoding UTF8

    $PortableZip = Join-Path $DistDir "FolioAgent-$Version-windows-x64-portable.zip"
    if (Test-Path $PortableZip) { Remove-Item $PortableZip -Force }
    Compress-Archive -Path $PortableRoot -DestinationPath $PortableZip -CompressionLevel Optimal
    Write-Sha256File -ArtifactPath $PortableZip
    Write-Host "[FolioAgent] Portable archive created: $PortableZip"
  }

  # 2. Inno Setup installer `.exe`
  if (-not $SkipInstaller) {
    $IsccPath = Find-Iscc
    if ($IsccPath) {
      $IssPath = Join-Path $PSScriptRoot "folio_agent.iss"
      Write-Host "[FolioAgent] Compiling Inno Setup installer using $IsccPath..."
      & $IsccPath `
        "/DMyAppVersion=$Version" `
        "/DMyAppNumericVersion=$NumericVersion" `
        "/DBuildDir=$AppStage" `
        "/DOutputDir=$DistDir" `
        $IssPath
      if ($LASTEXITCODE -ne 0) {
        throw "ISCC.exe failed with exit code $LASTEXITCODE"
      }

      $SetupExe = Join-Path $DistDir "FolioAgent-$Version-windows-x64-setup.exe"
      if (-not (Test-Path $SetupExe)) {
        throw "Expected installer output not found at $SetupExe"
      }

      Invoke-CodeSign -FilePath $SetupExe -PfxPath $SignPfxPath -PfxPassword $SignPfxPassword -TimestampServer $TimestampUrl
      Write-Sha256File -ArtifactPath $SetupExe
      Write-Host "[FolioAgent] Installer created: $SetupExe"
    } elseif ($RequireInstaller) {
      throw "ISCC.exe (Inno Setup 6) not found, and -RequireInstaller was specified. Install via: winget install JRSoftware.InnoSetup"
    } else {
      Write-Warning "[FolioAgent] ISCC.exe (Inno Setup 6) not found; skipped .exe installer compilation. Install via: winget install JRSoftware.InnoSetup"
    }
  }
} finally {
  if (Test-Path $StageRoot) {
    Remove-Item -Path $StageRoot -Recurse -Force -ErrorAction SilentlyContinue
  }
}

Write-Host "[FolioAgent] Done. Release artifacts in: $DistDir"
