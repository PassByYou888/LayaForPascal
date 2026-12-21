#pragma once
#include "ggml.h"

namespace laya {
// Blocked FP32 linear projection for the CPU backend.
//
// ggml's generic F32 mul_mat walks one token at a time and streams the whole
// weight matrix for every token, which makes the ModernBERT projections memory
// bound. This op packs the token block once and runs a register-blocked GEMM
// (AVX-512, AVX2 or scalar) so each weight row is reused across a token tile.
// Returns nullptr when the operands are not a supported contiguous F32 pair.
ggml_tensor* cpu_linear(ggml_context* ctx, ggml_tensor* weight, ggml_tensor* input);

// QKV split + rotary embedding for the CPU backend. The original kernel walked
// the packed layout element by element with four integer divisions and a modulo
// per float; this version loops the natural (component, row, head, token) order
// and rotates a head in four AVX-512 registers.
void cpu_qkv_pack(ggml_tensor* dst, int ith, int nth, void* userdata);
}
