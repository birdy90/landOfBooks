//! Links libarchive, built from source by `script/fetch_libarchive.sh` on macOS and by
//! `script/build_native.py` on Linux and Windows.

fn main() {
    let system = std::env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    let name = match system.as_str() {
        "linux" => "libarchive-linux",
        "windows" => "libarchive-windows",
        _ => "libarchive",
    };
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../vendor").join(name);
    println!("cargo:rerun-if-changed={}", dir.join("VERSION").display());
    println!("cargo:rustc-link-search=native={}", dir.display());
    if system == "windows" {
        // libarchive, and the zlib and bzip2 it was built with: whatever the script put here.
        for file in std::fs::read_dir(&dir).expect("run script/build_native.py first").flatten() {
            let path = file.path();
            if path.extension().is_some_and(|e| e == "lib") {
                let library = path.file_stem().unwrap_or_default().to_string_lossy();
                println!("cargo:rustc-link-lib=static={library}");
            }
        }
        for library in ["advapi32", "bcrypt"] {
            println!("cargo:rustc-link-lib={library}");
        }
        return;
    }
    println!("cargo:rustc-link-lib=static=archive");
    // What it was built to use; all are public libraries of the system.
    println!("cargo:rustc-link-lib=z");
    println!("cargo:rustc-link-lib=bz2");
    if system == "macos" {
        println!("cargo:rustc-link-lib=iconv");
    }
}
