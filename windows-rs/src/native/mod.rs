// The two engines, loaded from the DLLs the C# app ships (fetch-engines.ps1). `llama.rs` and
// `sherpa.rs` are generated: bindings.sh says from what, and they must be generated again whenever
// the DLLs change, because the structs are passed by value.

use std::path::{Path, PathBuf};
use std::sync::OnceLock;

use anyhow::{Context, Result};
use libloading::Library;

#[allow(warnings, clippy::all)]
mod llama;
#[allow(warnings, clippy::all)]
mod sherpa;

pub use llama::*;
pub use sherpa::*;

// Beside the executable, where the installer puts them.
fn folder() -> PathBuf {
    let exe = std::env::current_exe().unwrap_or_default();
    exe.parent().unwrap_or(Path::new("")).join(r"runtimes\win-x64\native")
}

// Windows satisfies an import from a module of that name already loaded, so each file is loaded by full
// path, before the ones that need it.
fn load_in_order(files: &[PathBuf]) -> Result<Vec<Library>> {
    files
        .iter()
        .map(|file| unsafe { Library::new(file) }.with_context(|| format!("loading {}", file.display())))
        .collect()
}

// Loaded once and never unloaded: the engines' worker threads outlive the work, and unloading the code
// under them crashed at exit.
static LLAMA: OnceLock<Llama> = OnceLock::new();
static SHERPA: OnceLock<Sherpa> = OnceLock::new();

fn once<T>(slot: &'static OnceLock<T>, load: impl FnOnce() -> Result<T>) -> Result<&'static T> {
    if let Some(ready) = slot.get() {
        return Ok(ready);
    }
    let loaded = load()?;
    Ok(slot.get_or_init(|| loaded))
}

pub fn llama() -> Result<&'static Llama> {
    once(&LLAMA, || load_llama(&folder()))
}

// System32 holds an onnxruntime.dll of its own, an older one, so ours goes first.
pub fn sherpa() -> Result<&'static Sherpa> {
    once(&SHERPA, || {
        let folder = folder();
        let runtime = load_in_order(&[folder.join("onnxruntime.dll")])?;
        let api = unsafe { Sherpa::new(folder.join("sherpa-onnx-c-api.dll")) }?;
        std::mem::forget(runtime);
        Ok(api)
    })
}

// Vulkan first: any graphics card with a current driver runs the model. Then the CPU builds, best first.
fn load_llama(folder: &Path) -> Result<Llama> {
    let levels = cpu_levels();
    let mut loaded = load_llama_from(&folder.join("vulkan"), &folder.join(levels[0]), &["ggml-vulkan.dll"]);
    for level in levels {
        loaded = loaded.inspect_err(|e| eprintln!("llama {e:#}")).or_else(|_| load_llama_from(&folder.join(level), &folder.join(level), &[]));
    }
    loaded
}

fn load_llama_from(folder: &Path, cpu: &Path, backends: &[&str]) -> Result<Llama> {
    let mut files = vec![folder.join("ggml-base.dll"), cpu.join("ggml-cpu.dll")];
    files.extend(backends.iter().map(|name| folder.join(name)));
    files.push(folder.join("ggml.dll"));
    let needs = load_in_order(&files)?;
    let api = unsafe { Llama::new(folder.join("llama.dll")) }?;
    unsafe {
        api.llama_log_set(Some(log_errors), std::ptr::null_mut());
        api.llama_backend_init();
    }
    std::mem::forget(needs);
    Ok(api)
}

fn cpu_levels() -> Vec<&'static str> {
    let mut levels = Vec::new();
    // The avx512 build needs all four.
    if is_x86_feature_detected!("avx512f")
        && is_x86_feature_detected!("avx512bw")
        && is_x86_feature_detected!("avx512vbmi")
        && is_x86_feature_detected!("avx512vnni")
    {
        levels.push("avx512");
    }
    if is_x86_feature_detected!("avx2") {
        levels.push("avx2");
    }
    if is_x86_feature_detected!("avx") {
        levels.push("avx");
    }
    levels.push("noavx");
    levels
}

// llama.cpp reports every tensor it loads; only errors are worth a line.
unsafe extern "C" fn log_errors(level: ggml_log_level, text: *const std::ffi::c_char, _: *mut std::ffi::c_void) {
    if level == ggml_log_level_GGML_LOG_LEVEL_ERROR {
        eprintln!("llama {}", unsafe { std::ffi::CStr::from_ptr(text) }.to_string_lossy().trim_end());
    }
}
