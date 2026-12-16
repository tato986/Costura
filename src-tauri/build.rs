fn main() {
    let manifest_dir = std::path::PathBuf::from(
        std::env::var("CARGO_MANIFEST_DIR").unwrap_or_else(|_| ".".to_string()),
    );
    let out_dir = std::path::PathBuf::from(
        std::env::var("OUT_DIR").unwrap_or_else(|_| ".".to_string()),
    );
    let env_candidate = manifest_dir.parent().map(|p| p.join(".env"));
    println!("cargo:rerun-if-changed=../.env");
    let embedded = env_candidate
        .filter(|p| p.exists())
        .and_then(|p| std::fs::read_to_string(p).ok())
        .unwrap_or_default();
    let dest = out_dir.join("embedded_dotenv.txt");
    let _ = std::fs::write(dest, embedded);

    tauri_build::build()
}
