use std::env;
use std::path::PathBuf;

fn main() {
    let manifest_dir = PathBuf::from(env::var("CARGO_MANIFEST_DIR").unwrap_or_default());
    let map_path = manifest_dir
        .join("..")
        .join("..")
        .join("linker")
        .join("folio_rust_linux.map");
    let apple_exp_path = manifest_dir
        .join("..")
        .join("..")
        .join("linker")
        .join("folio_rust_apple.exp");

    println!("cargo:rerun-if-changed={}", map_path.display());
    println!("cargo:rerun-if-changed={}", apple_exp_path.display());

    let target_os = env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();

    if target_os == "linux" || target_os == "android" {
        if map_path.exists() {
            println!(
                "cargo:rustc-cdylib-link-arg=-Wl,--version-script={}",
                map_path.display()
            );
        }
        println!("cargo:rustc-cdylib-link-arg=-Wl,--gc-sections");
    }

    if target_os == "android" {
        // Android 15/16 16 KB ELF memory page alignment.
        println!("cargo:rustc-cdylib-link-arg=-Wl,-z,max-page-size=16384");
    }

    if target_os == "macos" || target_os == "ios" {
        if apple_exp_path.exists() {
            println!(
                "cargo:rustc-cdylib-link-arg=-Wl,-exported_symbols_list,{}",
                apple_exp_path.display()
            );
        }
        println!("cargo:rustc-cdylib-link-arg=-Wl,-dead_strip");
        if target_os == "macos" {
            // Embeds into `FolioAgent.app/Contents/Frameworks/libfolio_rust.dylib` with
            // `@executable_path/../Frameworks` rpath.
            println!("cargo:rustc-cdylib-link-arg=-Wl,-install_name,@rpath/libfolio_rust.dylib");
        } else {
            // Embeds into `folio_rust.xcframework` / `folio_rust.framework/folio_rust`.
            println!(
                "cargo:rustc-cdylib-link-arg=-Wl,-install_name,@rpath/folio_rust.framework/folio_rust"
            );
        }
    }
}
