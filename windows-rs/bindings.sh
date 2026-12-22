#!/bin/bash
# Writes src/native/llama.rs and sherpa.rs from the headers of the exact engine builds that
# fetch-engines.ps1 fetches. Needs LLVM and `cargo install bindgen-cli --version 0.73.2`.
set -euo pipefail
cd "$(dirname "$0")"
LLAMA=815a2a5915f22ce6a760c676389c5dfe8535c08f
SHERPA=v2.0.3
export LIBCLANG_PATH="${LIBCLANG_PATH:-C:/Program Files/LLVM/bin}"

inc=$(mktemp -d)
trap 'rm -rf "$inc"' EXIT
llama=https://raw.githubusercontent.com/ggml-org/llama.cpp/$LLAMA
curl -fsS "$llama/include/llama.h" -o "$inc/llama.h"
for h in ggml ggml-alloc ggml-backend ggml-cpu ggml-opt gguf; do curl -fsS "$llama/ggml/include/$h.h" -o "$inc/$h.h"; done
curl -fsS "https://raw.githubusercontent.com/k2-fsa/sherpa-onnx/$SHERPA/sherpa-onnx/c-api/c-api.h" -o "$inc/sherpa.h"

generate() {  # library name, functions, header, output
    bindgen --no-layout-tests --no-doc-comments --rust-target 1.93 --rust-edition 2024 --dynamic-link-require-all \
        --dynamic-loading "$1" --allowlist-function "$2" "$inc/$3" -o "src/native/$4" -- "-I$inc"
}
generate Llama 'llama_(backend_init|log_set|supports_gpu_offload|model_default_params|context_default_params|model_load_from_file|model_free|init_from_model|free|get_memory|memory_clear|memory_seq_rm|memory_seq_pos_max|decode|get_logits_ith|model_get_vocab|model_chat_template|vocab_n_tokens|vocab_is_eog|tokenize|token_to_piece|chat_apply_template)' llama.h llama.rs
generate Sherpa 'SherpaOnnx(CreateOfflineRecognizer|DestroyOfflineRecognizer|CreateOfflineStream|DestroyOfflineStream|AcceptWaveformOffline|DecodeOfflineStream|GetOfflineStreamResult|DestroyOfflineRecognizerResult)' sherpa.h sherpa.rs
