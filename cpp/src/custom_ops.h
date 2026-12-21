#pragma once

// Custom CUDA operators shared between the dispatcher and the backend's
// capability query.
//
// ggml asks a backend "can you run this node?" (ggml_backend_supports_op) before
// it allocates and computes anything. The custom laya.* operators are only
// implemented in precision.cu, so the CUDA backend has to answer that question
// on their behalf.
//
// That answer used to live as a hand-written strcmp list injected into
// ggml-cuda.cu by CMake, while the real dispatch table lived in precision.cu.
// Two copies of one truth: the moment they drift, every predict dies with
// "Requested backend does not support CUSTOM" even though the GPU is fine and
// the kernel exists. laya_cuda_custom_supports() below is the single place that
// decides, and the dispatcher itself consults it, so drift is impossible.

struct ggml_tensor;

// True when *op* is one of the custom operators this build can execute on the
// CUDA device. Never launches a kernel: the capability query must be side
// effect free, it also runs while the graph is only being planned.
bool laya_cuda_custom_supports(const ggml_tensor * op);

// The same names, terminated by nullptr. Used by the startup capability probe so
// the service can prove on the serving machine that every operator it may emit is
// accepted by the backend, instead of discovering it on the first prediction.
const char * const * laya_cuda_custom_operator_names();
