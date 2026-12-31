# F-Droid & IzzyOnDroid Distribution Guide

FolioAgent includes a dedicated **FOSS Android build mode** (`FOLIO_FOSS=1` or `-Pfoss=true`) and Fastlane store metadata (`fastlane/metadata/android/en-US/`) designed for F-Droid-compatible distribution.

## What Is Already Configured for F-Droid / IzzyOnDroid

1. **Zero Google ML Kit / Play Services in FOSS builds:**
   - Passing `FOLIO_FOSS=1` or `-Pfoss=true` excludes `com.google.mlkit:text-recognition` from `android/app/build.gradle`.
   - `OcrHandler.kt` uses runtime reflection and cleanly falls back to 100% open-source `tesseract4android` (Apache-2.0) and ONNX/VLM offline OCR.
2. **No `REQUEST_INSTALL_PACKAGES` in FOSS builds:**
   - `android/app/src/foss/AndroidManifest.xml` strips `android.permission.REQUEST_INSTALL_PACKAGES` via `tools:node="remove"` so updates are handled by the F-Droid / IzzyOnDroid client.
3. **No Google `DEPENDENCY_INFO_BLOCK`:**
   - `dependenciesInfo { includeInApk = false; includeInBundle = false }` is set in `android/app/build.gradle`, removing the encrypted Google signing block that F-Droid's scanner flags.
4. **Portable Gradle configuration:**
   - Hardcoded local JDK paths and `org.gradle.offline=true` have been removed from `android/gradle.properties`.
5. **Fastlane metadata:**
   - `fastlane/metadata/android/en-US/` contains `title.txt`, `short_description.txt`, `full_description.txt`, `changelogs/20.txt`, and `images/icon.png` (automatically picked up by both F-Droid and IzzyOnDroid).
6. **16 KB ELF page-aligned Rust engine compiled from source:**
   - `packaging/android/build_android_release.sh --foss` builds `libfolio_rust.so` from source and verifies that no `com.google.mlkit` classes or `REQUEST_INSTALL_PACKAGES` permission exist in the output APK.

## Building the FOSS APK Locally

```bash
./packaging/android/build_android_release.sh --foss
```

Or with Gradle / Flutter directly (after building `android/app/src/main/jniLibs/*/libfolio_rust.so`):

```bash
FOLIO_FOSS=1 flutter build apk --release --split-per-abi
```

## Two Distribution Paths

### Path A: IzzyOnDroid (Fastest — Ready Right After Committing `LICENSE` & Publishing `v1.0.0`)

[IzzyOnDroid](https://apt.izzysoft.de/fdroid/) is the largest F-Droid-compatible repository (built into Droid-ify, Neo Store, and easily added to F-Droid). It distributes developer-signed FOSS APKs directly from GitHub Releases (`FolioAgent-v<ver>-android-foss-arm64-v8a.apk`) and scans every binary for trackers and proprietary blobs.

**Steps to submit to IzzyOnDroid:**
1. Push a clean semver tag (for example `v1.0.0`) so GitHub Actions publishes `FolioAgent-v1.0.0-android-foss-arm64-v8a.apk` (and `foss-universal.apk`).
2. Add Android phone screenshots under `fastlane/metadata/android/en-US/images/phoneScreenshots/` (recommended).
3. Open an inclusion request at `https://gitlab.com/IzzyOnDroid/repo/-/issues` pointing to `https://github.com/agapa-co/FolioAgent` and noting the `-android-foss-` APK naming pattern.

### Path B: Official F-Droid Main Repository (Strict Source-Only Requirement)

F-Droid's main repository builds **every single native library from source** on F-Droid's Debian build servers and rejects any build step that downloads prebuilt `.so` / `.a` binaries from the internet.

Before submitting a Merge Request to `fdroid/fdroiddata` with `packaging/fdroid/dev.agapa.folioagent.yml`, you must address three remaining Flutter/native binary downloads:

1. **Remove prebuilt `dist/` binaries from source archive** (already excluded via `rm: [dist]` in the recipe).
2. **Prebuilt native binaries downloaded at build time:**
   - `llamadart`: `pubspec.yaml` currently configures `llamadart_native_runtimes: [llama_cpp, litert_lm]` and `android-arm64: [cpu, vulkan, opencl, hexagon]`. `llamadart`'s `hook/build.dart` downloads prebuilt native `.so` binaries from GitHub Releases, and the `hexagon` backend uses proprietary Qualcomm Hexagon SDK libraries. For F-Droid Main Repo, disable `hexagon` and `litert_lm` in FOSS builds and build `llama.cpp` from source (or configure `llamadart` source-build hooks).
   - `pdfrx`: downloads prebuilt PDFium `.so` binaries during Gradle build; F-Droid Main Repo requires either building PDFium from source or providing a pure-source PDF backend in the F-Droid flavor.
   - `flutter_onnxruntime`: pulls prebuilt `com.microsoft.onnxruntime:onnxruntime-android` AAR from Maven Central (F-Droid evaluates Maven Central AARs case-by-case, preferring source builds or verified upstream binaries).
3. **Unified Application ID:** All supported platforms (Android, Linux, macOS, iOS) now consistently use `dev.agapa.folioagent`.
