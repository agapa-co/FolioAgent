<div align="center">

<img src="assets/logos/folio_agent_logo.svg" alt="FolioAgent Logo" width="96" height="96" />

# FolioAgent

**Privacy-first, cross-platform offline document intelligence and local AI agent.**

Search, annotate, connect, and chat with your local documents across **Linux**, **Windows**, **Android**, **macOS**, and **iOS / iPadOS** — powered by Flutter, SQLite FTS5, and an embedded zero-network Rust compute engine.

[![CI](https://github.com/agapa-co/FolioAgent/actions/workflows/ci.yml/badge.svg)](https://github.com/agapa-co/FolioAgent/actions/workflows/ci.yml)
[![Latest Release](https://img.shields.io/github/v/release/agapa-co/FolioAgent?include_prereleases&label=Release)](https://github.com/agapa-co/FolioAgent/releases/latest)
[![License: GPL-3.0-or-later](https://img.shields.io/badge/License-GPL--3.0--or--later-111111)](LICENSE)
[![Platforms](https://img.shields.io/badge/Platforms-Linux%20%7C%20Windows%20%7C%20Android%20%7C%20macOS%20%7C%20iOS-111111)](#installation)
[![Offline First](https://img.shields.io/badge/Privacy-100%25%20Offline--First-111111)](#privacy--security)

[Features](#key-features) •
[Screenshots](#screenshots) •
[Installation](#installation) •
[Build from Source](#manual-installation-building-from-source) •
[Contributing](#contributing) •
[Support & Donate](#support--donations)

**English** | [فارسی](README.fa.md)

</div>

---

## Why FolioAgent?

Most modern knowledge and AI tools require uploading your files to remote servers, lock your notes inside proprietary cloud vaults, or stop working the moment you disconnect from the internet.

**FolioAgent flips that model:**

- **Offline-first & private by default:** Zero mandatory backend, zero startup network traffic, zero telemetry, and zero ads.
- **Your files stay yours:** Original documents are strictly read-only. Annotations, highlights, tags, embeddings, and indexes live in a local SQLite database while preserving native paths, Android Storage Access Framework (SAF) URIs, and Apple security-scoped bookmarks.
- **Full search engine without any LLM:** Instant keyword search, semantic ONNX embeddings, cross-encoder reranking, offline OCR, active reading, and a deterministic Knowledge Graph all run independently with no chat model configured.
- **Native speed with embedded Rust:** A zero-network, symbol-isolated Rust compute engine accelerates directory scanning, hardware SHA-256 hashing, streaming document parsing, SIMD memory-mapped vector search, OCR preprocessing, duplicate detection, and document diffing — with graceful pure-Dart fallbacks.

---

## Screenshots

| Hybrid Search & Filters (Desktop) | Document Viewer & Active Reading |
| :---: | :---: |
| ![Search & Filters](screenshots/search-desktop.png) | ![Document Viewer & Annotations](screenshots/viewer-annotations.png) |

| Local AI Assistant with Grounded Citations | Knowledge Graph & Mobile Layout |
| :---: | :---: |
| ![AI Assistant & Citations](screenshots/ai-assistant.png) | ![Mobile Layout](screenshots/mobile-layout.png) |

---

## Key Features

### Document Intelligence & 20+ Offline Formats
- **Rich documents:** PDF (via PDFium with page rendering and scanned-page OCR fallback), DOCX, XLSX, PPTX, EPUB, ODT, ODS, ODP, and RTF.
- **Web, email & plain text:** Sanitized offline HTML / MHTML, RFC-5322 email archives (`.eml`, `.mbox`), Markdown, virtualized CSV tables, plain text, and syntax-highlighted source code with symbol outlines.
- **Media & scanned files:** Offline OCR for images (`PNG`, `JPEG`, `WEBP`, `BMP`, `TIFF`) and scanned PDFs via `OCRia-nano`, VLM GGUF OCR, Apple Vision, Windows OCR, Android OCR, and Tesseract (including in-app `.traineddata` language packs such as English and Persian), plus audio / voice memo transcription via opt-in local Whisper / Moonshine ONNX models.

### Hybrid Search & Personal Knowledge
- **Keyword + Semantic + Reranked search:** SQLite FTS5 full-text search paired with local ONNX embedding models, Int8 SIMD memory-mapped vector search, and optional cross-encoder reranking.
- **Inline Search DSL & Saved Searches:** Filter directly in the search bar with `type:`, `folder:`, `tag:`, `collection:`, `after:`, `before:`, `size:`, and `has:` (`has:notes`, `has:ocr`, etc.).
- **Active Reading & Knowledge Graph:** Anchor highlights and Markdown notes to exact document locations, organize across folders with hierarchical tags and collections, explore relationships in a deterministic zero-LLM Knowledge Graph, track revisions in the Activity Timeline, and find exact, near-duplicate, and semantic duplicates.

### Local & Opt-In AI Assistant
- **In-app local models:** Run GGUF (`llama.cpp` with CPU, Vulkan, CUDA, OpenCL, and Hexagon backends + automatic CPU safe-mode rollback) and `LiteRT-LM` NPU models directly inside FolioAgent, or import local model files with zero-copy linking.
- **Local & external servers:** Connect local inference servers (Ollama, `llama.cpp` server, or local OpenAI-compatible servers), or opt into OpenAI / Anthropic APIs behind a global kill-switch, explicit per-endpoint consent dialogs, and OS keyring storage.
- **Grounded RAG & Study tools:** 7-stage retrieval pipeline with clickable source citations (`Document-only`, `Hybrid`, and `General assistant` modes), 24 permission-tiered tools with approval gates for exports, conversation branching, rolling memory compaction, custom reusable workflows, and SM-2 spaced-repetition flashcards with Anki export.

### Cross-Platform Polish, Power & Sync
- **Adaptive Ink UI:** High-contrast WCAG AA monochrome design with selectable accent presets, Light/Dark themes, full RTL & bidirectional text support (including bundled Vazirmatn variable font), keyboard shortcuts (`Ctrl/Cmd+K`, `Ctrl/Cmd+Shift+P`, `Ctrl/Cmd+B`, `Ctrl/Cmd+N`), and reduced-motion accessibility.
- **Battery & Power Saver awareness:** Automatically pauses heavy background indexing/embedding, throttles Rust `rayon` thread pools, and asks before running heavy local models on low battery or OS Power Saver mode.
- **Backup, Sync & Automation:** Secret-free JSON backups, portable `.folioindex.zip` index & embedding bundles, Windows Portable Mode (`portable.flag`), zero-cloud CRDT sync (Shared Folder & LAN P2P), opt-in read-only local MCP server, headless CLI, and an offline Chrome/Firefox Web Clipper extension (`extensions/web_clipper/`).

---

## Installation

<p>
  <a href="https://github.com/agapa-co/FolioAgent/releases/latest">
    <img src="https://img.shields.io/badge/Download_Latest_Release-GitHub_Releases-111111?style=for-the-badge&logo=github&logoColor=white" alt="Download Latest Release on GitHub" />
  </a>
</p>

Jump to your platform: [Linux (APT / AUR / AppImage)](#linux) • [Windows](#windows) • [Android](#android) • [macOS](#macos) • [iOS / iPadOS](#ios--ipados) • [Build from Source](#manual-installation-building-from-source)

### Linux

#### Debian, Ubuntu, Linux Mint, Pop!_OS & Derivatives (`apt`)

Add the official signed APT repository once to install FolioAgent and receive updates via `apt`:

```bash
curl -fsSL https://agapa-co.github.io/FolioAgent/apt/folio-agent.gpg \
  | sudo tee /usr/share/keyrings/folio-agent.gpg >/dev/null
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/folio-agent.gpg] https://agapa-co.github.io/FolioAgent/apt stable main" \
  | sudo tee /etc/apt/sources.list.d/folio-agent.list
sudo apt update && sudo apt install folio-agent
```

> Prefer a one-off install? Download the `.deb` package from [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest) and run `sudo apt install ./folio-agent_<version>_amd64.deb`.

#### Arch Linux & Derivatives (AUR)

Install [`folio-agent-bin`](https://aur.archlinux.org/packages/folio-agent-bin) directly from the AUR:

```bash
yay -S folio-agent-bin
```

*(Also works with `paru -S folio-agent-bin` or any other AUR helper.)*

#### Other Linux Distributions (AppImage & Archive)

Download the latest portable **AppImage** or **`.tar.gz`** archive from [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest):

```bash
# AppImage (x86_64 — single portable executable)
chmod +x FolioAgent-v*-linux-x86_64.AppImage
./FolioAgent-v*-linux-x86_64.AppImage
```

### Windows

- **Direct download:** Get the latest Windows build from [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest):
  - **Installer (Recommended):** Download and run `FolioAgent-v*-windows-x64-setup.exe`.
  - **Portable ZIP:** Extract `FolioAgent-v*-windows-x64-portable.zip` and place a `portable.flag` file beside `folio_agent.exe` to keep all app data self-contained.
- **WinGet:** Coming soon.

### Android

- **Direct download:** Get the latest APK from [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest):
  - **Most modern devices:** Download `FolioAgent-v*-android-arm64-v8a.apk` (or `universal` if unsure of your device architecture).
  - **FOSS build:** Download `FolioAgent-v*-android-foss-*.apk` for a build without Google ML Kit or `REQUEST_INSTALL_PACKAGES`.
- **F-Droid:** Coming soon.

### macOS

Download `FolioAgent-v*-macos-universal.dmg` (Apple Silicon & Intel) from [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest):

1. Open the `.dmg` file and drag **FolioAgent.app** into **Applications**.
2. Launch **FolioAgent** (Metal GPU acceleration is used automatically on Apple Silicon).
3. If Gatekeeper blocks the first launch on an ad-hoc signed build, go to **System Settings → Privacy & Security → Open Anyway** — no Apple Developer account required.

### iOS / iPadOS

Download `FolioAgent-v*-ios-arm64-unsigned.ipa` from [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest) and sideload with a free Apple account.

<details>
<summary><strong>Sideloading instructions (AltStore Classic / SideStore / Sideloadly)</strong></summary>

1. Download `FolioAgent-v*-ios-arm64-unsigned.ipa` from [**GitHub Releases**](https://github.com/agapa-co/FolioAgent/releases/latest).
2. Install a compatible sideloading tool:
   - [AltStore Classic](https://altstore.io)
   - [SideStore](https://sidestore.io)
   - [Sideloadly](https://sideloadly.io)
3. Configure the tool using a free Apple account, import the downloaded IPA, and install it.
4. Enable Developer Mode under **Settings → Privacy & Security → Developer Mode**, if required.
5. Trust the developer profile under **Settings → General → VPN & Device Management**, if prompted.
6. Launch **FolioAgent** and refresh the application signing before the 7-day expiration.

*Initial sideloading setup may require a Windows or macOS computer, depending on the selected tool.*

</details>

### Verification, Updates & Add-ons

- **Verify download integrity:** Every GitHub Release includes `SHA256SUMS.txt` — verify with `sha256sum -c SHA256SUMS.txt --ignore-missing`.
- **Built-in Auto-Updater:** Opt into automatic update checks under **Settings → Updates** (manual or daily/weekly/monthly checks with ETag caching and SHA-256 verification before install).
- **Headless CLI:** Query your existing local SQLite index directly from the terminal:
  ```bash
  folio_agent search "quarterly budget"
  folio_agent stats
  ```

<details>
<summary><strong>Optional: Offline Web Clipper Extension (Chrome / Edge / Brave / Firefox)</strong></summary>

Save clean Markdown or sanitized offline HTML straight into a watched FolioAgent folder:

1. **Chrome / Edge / Brave:** Open `chrome://extensions`, enable **Developer mode**, click **Load unpacked**, and select [`extensions/web_clipper/`](extensions/web_clipper/manifest.json).
2. **Firefox:** Open `about:debugging#/runtime/this-firefox`, click **Load Temporary Add-on**, and select `extensions/web_clipper/manifest.json`.
3. Add your browser's `Downloads/FolioAgent-Clips` directory as a watched folder in **Library**.

</details>

---

## Manual Installation (Building from Source)

<details>
<summary><strong>Expand build-from-source instructions (Flutter + Rust)</strong></summary>

### Prerequisites

- **Flutter SDK** (stable channel, Dart SDK `>=3.10.4`) — [flutter.dev/get-started](https://docs.flutter.dev/get-started/install)
- **Rust toolchain** (stable `rustc` & `cargo`) — [rustup.rs](https://rustup.rs/)
- **Platform build dependencies:**
  - **Linux:** `clang`, `cmake`, `ninja-build`, `pkg-config`, `libgtk-3-dev`, `liblzma-dev`, `libsecret-1-dev`
  - **Windows:** Visual Studio 2022 with *Desktop development with C++* (plus [Inno Setup 6](https://jrsoftware.org/isinfo.php) if building the `.exe` installer)
  - **Android:** Java 21, Android SDK + NDK, [`cargo-ndk`](https://github.com/bbqsrc/cargo-ndk), and targets `aarch64-linux-android`, `armv7-linux-androideabi`, `x86_64-linux-android`
  - **macOS / iOS:** Xcode + Command Line Tools and Rust targets `aarch64-apple-darwin`, `x86_64-apple-darwin`, `aarch64-apple-ios`

### 1. Clone the Repository

```bash
git clone https://github.com/agapa-co/FolioAgent.git
cd FolioAgent
```

### 2. Build the Embedded Rust Compute Engine

```bash
cargo build --manifest-path rust/Cargo.toml --release -p folio_ffi
```

### 3. Install Flutter Dependencies & Run

```bash
flutter pub get
flutter run
```

### 4. Build Release Packages per Platform

<details>
<summary><strong>Linux (x64)</strong></summary>

```bash
# Install system dependencies (Debian/Ubuntu)
sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libsecret-1-dev

# Build Rust engine + Flutter release + package .tar.gz (and AppImage if appimagetool is installed)
./packaging/linux/build_linux_release.sh
```

</details>

<details>
<summary><strong>Windows (x64 — Installer & Portable ZIP)</strong></summary>

```powershell
# Build Rust engine, Flutter release, portable ZIP, and Inno Setup installer
.\packaging\windows\build_windows_release.ps1
```

</details>

<details>
<summary><strong>Android (APK / AAB)</strong></summary>

```bash
# Install Rust Android targets & cargo-ndk
rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
cargo install cargo-ndk

# Build 16 KB page-aligned native Rust libraries & release APK
./packaging/android/build_android_release.sh
```

</details>

<details>
<summary><strong>macOS (Universal DMG / ZIP) & iOS (IPA)</strong></summary>

```bash
# macOS Universal (arm64 + x64)
rustup target add aarch64-apple-darwin x86_64-apple-darwin
./packaging/macos/build_macos_release.sh

# iOS / iPadOS (arm64)
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
./packaging/ios/build_ios_release.sh
```

</details>

*Packaging & distribution guides:* [`packaging/debian`](packaging/debian/README.md) • [`packaging/aur`](packaging/aur/README.md) • [`packaging/windows/winget`](packaging/windows/winget/README.md) • [`packaging/fdroid`](packaging/fdroid/README.md)

</details>

---

## Project Structure

```text
FolioAgent/
├── lib/
│   ├── main.dart            # App bootstrap, headless CLI entrypoint, portable mode & crash logging
│   ├── theme.dart           # Ink Design System color, typography, radius, elevation & motion tokens
│   ├── ui/                  # Zero-dependency Ink UI primitives
│   ├── domain/              # Pure-Dart domain modules (contracts/ & entities/), errors & repository interfaces
│   ├── data/                # Drift SQLite database, FTS5 tables, DAOs & repository implementations
│   ├── services/            # Parsers, indexing, search, local AI (providers, orchestration, agent), logging, platform & sync
│   ├── client/              # Opt-in DioClient factory for user-configured endpoints & model downloads
│   ├── providers/           # Riverpod 3 dependency graph & feature Notifiers (ai, core, library, search, system, ui, viewer)
│   └── application/         # Adaptive Ink UI shell (core/{routing,feedback,shortcuts,utils,widgets}) & modular feature pages
├── rust/
│   ├── crates/              # folio_core, folio_fs, folio_extract, folio_search, folio_vision, folio_analytics, folio_ffi
│   ├── linker/              # Symbol isolation maps for Linux & Apple builds
│   └── deny.toml            # License allow-list & strict ban on HTTP/TLS/network crates
├── packages/
│   └── folio_rust/          # Pure-Dart C-ABI FFI bindings for libfolio_rust
├── packaging/               # Release build & packaging scripts for Linux, Windows, Android, macOS & iOS
├── extensions/
│   └── web_clipper/         # Offline Manifest V3 Chrome & Firefox web clipper
└── test/                    # Design, unit, data, widget, security & end-to-end tests
```

---

## Privacy & Security

- **Zero startup network calls:** Verified by automated offline privacy tests and `cargo-deny` rules banning all HTTP, TLS, and WebSocket crates inside the Rust workspace.
- **Read-only originals:** FolioAgent never modifies your source files in place.
- **Strict secret isolation:** Optional API keys are stored exclusively in the OS keyring (`flutter_secure_storage`), redacted from error logs, and never written to SQLite or JSON backups.
- **Hardened parsers:** ZIP/OOXML/EPUB/ODF archives enforce entry caps, compression-ratio limits, and path-traversal rejection; HTML and email previews strip scripts and remote assets offline.

---

## Contributing

Contributions, bug reports, translations, and feature ideas are very welcome!

1. **Fork** the repository and create a feature branch (`git checkout -b feat/your-feature`).
2. Follow the repository's clean architecture boundaries:
   - Keep `lib/domain/` pure Dart (no `drift`, `dio`, or `dart:io` imports).
   - Use Ink theme tokens from `lib/theme.dart` instead of hardcoded colors, font sizes, or radii in `lib/application/`.
   - Use directional layout APIs (`EdgeInsetsDirectional`, `AlignmentDirectional`, `BorderRadiusDirectional`) for RTL compatibility.
   - Never introduce mandatory network calls or telemetry.
3. Run the full verification suite before opening a Pull Request:

```bash
# Dart & Flutter checks
dart format --page-width 140 .
flutter analyze
flutter test

# Rust workspace checks
cargo fmt --manifest-path rust/Cargo.toml --check
cargo clippy --manifest-path rust/Cargo.toml --workspace --all-targets -- -D warnings
cargo test --manifest-path rust/Cargo.toml --workspace
cargo deny --manifest-path rust/Cargo.toml check
```

4. Open a Pull Request describing the change and how it was tested. For larger features or architectural proposals, please open an [Issue](https://github.com/agapa-co/FolioAgent/issues) first to discuss the approach.

---

## Support & Donations

FolioAgent is completely free, open-source, ad-free, and offline-first. If it helps you manage your documents and saves you time, you can support ongoing development through a voluntary cryptocurrency donation (also accessible anytime inside the app under **Settings → Support & Donate** or the desktop sidebar **Support** button).

| Coin | Network | Wallet Address |
| :--- | :--- | :--- |
| **Bitcoin Cash (BCH)** | Bitcoin Cash | `qryuxykmfrm8u2cu7pss73d6qr2gav4czc93xvmxph` |
| **Tether USD (USDT)** | BNB Smart Chain (BEP20) | `0x93ec146FCD30F3A72AfE095240a13A408E1feb75` |
| **TRON (TRX)** | Tron | `0x93ec146FCD30F3A72AfE095240a13A408E1feb75` |
| **Monero (XMR)** | Monero Mainnet | `0x93ec146FCD30F3A72AfE095240a13A408E1feb75` |

Not able to donate? **Starring the repository**, sharing FolioAgent with others, reporting bugs, or contributing a pull request helps just as much!

---

## Built With

- [Flutter](https://flutter.dev/) & [Riverpod](https://riverpod.dev/)
- [Rust](https://www.rust-lang.org/) (embedded C-ABI compute engine)
- [Drift](https://drift.simonbinder.eu/) & [SQLite FTS5](https://www.sqlite.org/fts5.html)
- [llama.cpp](https://github.com/ggml-org/llama.cpp) / [llamadart](https://pub.dev/packages/llamadart) & [ONNX Runtime](https://onnxruntime.ai/)
- [PDFium / pdfrx](https://pub.dev/packages/pdfrx)
- [Vazirmatn](https://github.com/rastikerdar/vazirmatn) variable font (SIL OFL-1.1)

---

## License

FolioAgent is free software licensed under the **GNU General Public License v3.0 or later (`GPL-3.0-or-later`)**. See [LICENSE](LICENSE) for full terms. Bundled third-party components retain their respective open-source licenses (e.g. Vazirmatn under SIL OFL-1.1).
