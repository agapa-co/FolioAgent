#!/usr/bin/env bash
set -euo pipefail

# FolioAgent Android release packaging script.
# 1. Cross-compiles `libfolio_rust.so` for `arm64-v8a`, `armeabi-v7a`, and `x86_64`
# with 16 KB ELF page alignment (`-Wl,-z,max-page-size=16384`) and audits every `.so`.
# 2. Produces ABI-split APKs plus a Play-ready Android App Bundle (.aab).
#    Pass `--foss` to build F-Droid / IzzyOnDroid FOSS APKs (no Google ML Kit, no
#    REQUEST_INSTALL_PACKAGES permission, skips Play .aab).
# Requires `android/key.properties` for release signing.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"
cd "${ROOT_DIR}"

FOSS_MODE=0
for arg in "$@"; do
  case "${arg}" in
    --foss)
      FOSS_MODE=1
      ;;
    *)
      echo "Unknown option: ${arg}" >&2
      exit 1
      ;;
  esac
done

if [[ "${FOSS_MODE}" -eq 1 ]]; then
  export FOLIO_FOSS=1
  DIST_DIR="${ROOT_DIR}/dist/android-foss"
else
  DIST_DIR="${ROOT_DIR}/dist/android"
fi
JNILIBS_DIR="${ROOT_DIR}/android/app/src/main/jniLibs"
mkdir -p "${DIST_DIR}"

build_rust_android() {
  if [[ ! -f "${ROOT_DIR}/rust/Cargo.toml" ]]; then
    echo "ERROR: Missing Rust workspace manifest at ${ROOT_DIR}/rust/Cargo.toml" >&2
    exit 1
  fi
  if ! command -v cargo >/dev/null 2>&1; then
    echo "ERROR: cargo is required to build libfolio_rust.so for Android releases." >&2
    exit 1
  fi

  NDK_HOME="${ANDROID_NDK_HOME:-${ANDROID_NDK_LATEST_HOME:-${ANDROID_NDK_ROOT:-}}}"
  if [[ -z "${NDK_HOME}" ]]; then
    SDK_ROOT="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-${HOME}/android/sdk}}"
    if [[ -d "${SDK_ROOT}/ndk" ]]; then
      NDK_HOME="$(find "${SDK_ROOT}/ndk" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -n1)"
    fi
  fi
  if [[ -z "${NDK_HOME}" || ! -d "${NDK_HOME}" ]]; then
    echo "ERROR: Android NDK not found. Set ANDROID_NDK_HOME or install Android NDK." >&2
    exit 1
  fi
  export ANDROID_NDK_HOME="${NDK_HOME}"
  TOOLCHAIN_BIN="${NDK_HOME}/toolchains/llvm/prebuilt/linux-x86_64/bin"

  if command -v cargo-ndk >/dev/null 2>&1; then
    echo "[FolioAgent] Building libfolio_rust.so via cargo-ndk (arm64-v8a, armeabi-v7a, x86_64)..."
    (
      cd "${ROOT_DIR}/rust"
      RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384" \
        cargo ndk \
        -t arm64-v8a -t armeabi-v7a -t x86_64 \
        -o "${JNILIBS_DIR}" \
        build --profile release-android -p folio_ffi
    )
  else
    # Direct NDK clang cross-compilation fallback when cargo-ndk is not installed.
    API_LEVEL=24

    declare -A TARGET_ABI=(
      ["aarch64-linux-android"]="arm64-v8a"
      ["armv7-linux-androideabi"]="armeabi-v7a"
      ["x86_64-linux-android"]="x86_64"
    )
    declare -A TARGET_LINKER=(
      ["aarch64-linux-android"]="${TOOLCHAIN_BIN}/aarch64-linux-android${API_LEVEL}-clang"
      ["armv7-linux-androideabi"]="${TOOLCHAIN_BIN}/armv7a-linux-androideabi${API_LEVEL}-clang"
      ["x86_64-linux-android"]="${TOOLCHAIN_BIN}/x86_64-linux-android${API_LEVEL}-clang"
    )

    for target in aarch64-linux-android armv7-linux-androideabi x86_64-linux-android; do
      abi="${TARGET_ABI[${target}]}"
      linker="${TARGET_LINKER[${target}]}"
      env_var="CARGO_TARGET_$(echo "${target}" | tr '[:lower:]-' '[:upper:]_')_LINKER"
      echo "[FolioAgent] Building libfolio_rust.so for ${abi} (${target})..."
      env "${env_var}=${linker}" RUSTFLAGS="-C link-arg=-Wl,-z,max-page-size=16384" \
        cargo build --manifest-path "${ROOT_DIR}/rust/Cargo.toml" --profile release-android --target "${target}" -p folio_ffi
      mkdir -p "${JNILIBS_DIR}/${abi}"
      cp "${ROOT_DIR}/rust/target/${target}/release-android/libfolio_rust.so" "${JNILIBS_DIR}/${abi}/libfolio_rust.so"
    done
  fi

  LLVM_OBJDUMP="${TOOLCHAIN_BIN}/llvm-objdump"
  LLVM_NM="${TOOLCHAIN_BIN}/llvm-nm"
  [[ -x "${LLVM_OBJDUMP}" ]] || LLVM_OBJDUMP="$(command -v llvm-objdump || true)"
  [[ -x "${LLVM_NM}" ]] || LLVM_NM="$(command -v llvm-nm || command -v nm || true)"
  if [[ -z "${LLVM_OBJDUMP}" || ! -x "${LLVM_OBJDUMP}" ]]; then
    echo "ERROR: llvm-objdump is required to verify Android 16 KB ELF page alignment." >&2
    exit 1
  fi
  if [[ -z "${LLVM_NM}" || ! -x "${LLVM_NM}" ]]; then
    echo "ERROR: llvm-nm/nm is required to verify Android libfolio_rust.so symbol isolation." >&2
    exit 1
  fi

  for abi in arm64-v8a armeabi-v7a x86_64; do
    so_path="${JNILIBS_DIR}/${abi}/libfolio_rust.so"
    if [[ ! -s "${so_path}" ]]; then
      echo "ERROR: Missing Android Rust library at ${so_path}" >&2
      exit 1
    fi
    if ! "${LLVM_OBJDUMP}" -p "${so_path}" | grep -E 'LOAD.*align 2\*\*14' >/dev/null; then
      echo "ERROR: ${so_path} is not 16 KB ELF page-aligned (expected align 2**14)." >&2
      "${LLVM_OBJDUMP}" -p "${so_path}" | grep LOAD >&2 || true
      exit 1
    fi
    defined_syms="$("${LLVM_NM}" -D --defined-only "${so_path}" | awk 'NF >= 3 {print $3}')"
    if ! printf '%s\n' "${defined_syms}" | grep -qx 'folio_rust_ping'; then
      echo "ERROR: ${so_path} is missing required symbol 'folio_rust_ping'." >&2
      exit 1
    fi
    unexpected_syms="$(printf '%s\n' "${defined_syms}" | grep -v '^folio_rust_' || true)"
    if [[ -n "${unexpected_syms}" ]]; then
      echo "ERROR: ${so_path} exported non-folio_rust_* symbols:" >&2
      echo "${unexpected_syms}" >&2
      exit 1
    fi
    echo "[FolioAgent] Verified ${abi}/libfolio_rust.so (16 KB ELF aligned, folio_rust_* symbol isolated)."
  done
}

build_rust_android

if [[ "${FOSS_MODE}" -eq 1 ]]; then
  echo "[FolioAgent] Building FOSS ABI-split release APKs (no Google ML Kit, no REQUEST_INSTALL_PACKAGES)..."
else
  echo "[FolioAgent] Building ABI-split release APKs..."
fi
flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/app/outputs/symbols
for abi in arm64-v8a armeabi-v7a x86_64; do
  apk_src="build/app/outputs/flutter-apk/app-${abi}-release.apk"
  if [[ ! -s "${apk_src}" ]]; then
    echo "ERROR: Missing split APK at ${apk_src}" >&2
    exit 1
  fi
  if command -v unzip >/dev/null 2>&1 && ! unzip -Z1 "${apk_src}" | grep -x "lib/${abi}/libfolio_rust.so" >/dev/null; then
    echo "ERROR: Split APK ${apk_src} does not contain lib/${abi}/libfolio_rust.so" >&2
    exit 1
  fi
  if [[ "${FOSS_MODE}" -eq 1 ]] && command -v unzip >/dev/null 2>&1; then
    if unzip -Z1 "${apk_src}" | grep -i 'mlkit\|gms' >/dev/null; then
      echo "ERROR: FOSS APK ${apk_src} unexpectedly contains ML Kit / GMS assets." >&2
      exit 1
    fi
  fi
  if [[ "${FOSS_MODE}" -eq 1 ]]; then
    cp "${apk_src}" "${DIST_DIR}/app-foss-${abi}-release.apk"
  else
    cp "${apk_src}" "${DIST_DIR}/"
  fi
done

if [[ "${FOSS_MODE}" -eq 0 ]]; then
  echo "[FolioAgent] Building Play-ready Android App Bundle (.aab)..."
  flutter build appbundle --release --obfuscate --split-debug-info=build/app/outputs/symbols
  cp build/app/outputs/bundle/release/app-release.aab "${DIST_DIR}/FolioAgent-release.aab"
fi

echo "[FolioAgent] Android release artifacts ready in ${DIST_DIR}"
