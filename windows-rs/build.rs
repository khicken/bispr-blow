use std::path::PathBuf;

fn main() {
    slint_build::compile("ui/pill.slint").unwrap();

    // The word list sits beside the program, as it does in an install. `windows/build.ps1` fetches it.
    let words = "../windows/Resources/words.txt";
    println!("cargo::rerun-if-changed={words}");
    let out = PathBuf::from(std::env::var_os("OUT_DIR").unwrap());
    let resources = out.ancestors().nth(3).unwrap().join("Resources");
    std::fs::create_dir_all(&resources).unwrap();
    if std::fs::copy(words, resources.join("words.txt")).is_err() {
        println!("cargo::warning={words} is missing: run windows/build.ps1 once");
    }
}
