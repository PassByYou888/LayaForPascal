#include "laya/cpu_gemm.hpp"

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#if defined(__AVX512F__) || defined(__AVX2__)
#include <immintrin.h>
#endif

#if defined(LAYA_HAVE_OPENBLAS)
#include <cblas.h>

extern "C" void openblas_set_num_threads(int);
#endif

namespace laya {
namespace {

#if defined(__AVX512F__)
constexpr int kRows = 12;
constexpr int kTokens = 16;
#elif defined(__AVX2__)
constexpr int kRows = 12;
constexpr int kTokens = 8;
#else
constexpr int kRows = 4;
constexpr int kTokens = 4;
#endif

constexpr int kTile = 32;

// dst[n + padded*k] = input[k + K*n]; padding lanes are zero so the GEMM inner
// loop can always load a full token tile. Tiled so the transpose stays cache
// friendly: every source line is touched once per 32x32 block.
void pack_cpu(ggml_tensor* dst, int ith, int nth, void*) {
    const ggml_tensor* input = dst->src[0];
    const auto* source = static_cast<const float*>(input->data);
    auto* packed = static_cast<float*>(dst->data);
    const int64_t K = input->ne[0];
    const int64_t tokens = input->ne[1];
    const int64_t padded = dst->ne[0];
    const int64_t chunk = (padded + nth - 1) / nth;
    const int64_t n_begin = std::min(padded, int64_t(ith) * chunk);
    const int64_t n_end = std::min(padded, n_begin + chunk);
    for (int64_t kb = 0; kb < K; kb += kTile) {
        const int64_t k_end = std::min(K, kb + kTile);
        for (int64_t nb = n_begin; nb < n_end; nb += kTile) {
            const int64_t nb_end = std::min(n_end, nb + kTile);
            for (int64_t k = kb; k < k_end; ++k) {
                const float* row = source + k;
                float* out = packed + k * padded;
                for (int64_t n = nb; n < nb_end; ++n)
                    out[n] = n < tokens ? row[K * n] : 0.f;
            }
        }
    }
}

// dst[m + M*n] = sum_k weight[k + K*m] * packed[n + padded*k].
void gemm_cpu(ggml_tensor* dst, int ith, int nth, void*) {
    const ggml_tensor* weight = dst->src[0];
    const ggml_tensor* packed = dst->src[1];
    const int64_t K = weight->ne[0];
    const int64_t M = weight->ne[1];
    const int64_t N = dst->ne[1];
    const int64_t P = packed->ne[0];
    const auto* W = static_cast<const float*>(weight->data);
    const auto* B = static_cast<const float*>(packed->data);
    auto* C = static_cast<float*>(dst->data);

    // Contiguous row blocks per worker: neighbouring workers must not share
    // output cache lines, or the transposed stores thrash between cores.
    const int64_t blocks = (M + kRows - 1) / kRows;
    const int64_t per = (blocks + nth - 1) / nth;
    const int64_t first = std::min(blocks, int64_t(ith) * per);
    const int64_t last = std::min(blocks, first + per);
    const int64_t full_tokens = N - (N % kTokens);
    const int64_t panel = int64_t(kTokens) * 8;

    // Token panels outer, row blocks inner: the packed token panel stays in L2
    // while the weight slice for each row block is reused across the panel.
    for (int64_t np = 0; np < full_tokens; np += panel) {
        const int64_t np_end = std::min(full_tokens, np + panel);
        for (int64_t bi = first; bi < last; ++bi) {
            const int64_t m0 = bi * kRows;
            if (M - m0 < kRows) continue;
#if defined(__AVX512F__)
            for (int64_t n0 = np; n0 < np_end; n0 += kTokens) {
                __m512 acc[kRows];
                const float* w[kRows];
                const float* b = B + n0;
#pragma unroll
                for (int r = 0; r < kRows; ++r) {
                    acc[r] = _mm512_setzero_ps();
                    w[r] = W + (m0 + r) * K;
                }
                for (int64_t k = 0; k < K; ++k) {
                    const __m512 v = _mm512_loadu_ps(b + k * P);
                    _mm_prefetch(reinterpret_cast<const char*>(b + (k + 8) * P), _MM_HINT_T1);
#pragma unroll
                    for (int r = 0; r < kRows; ++r)
                        acc[r] = _mm512_fmadd_ps(_mm512_set1_ps(w[r][k]), v, acc[r]);
                }
                alignas(64) float tile[kRows][kTokens];
#pragma unroll
                for (int r = 0; r < kRows; ++r) _mm512_store_ps(tile[r], acc[r]);
                for (int r = 0; r < kRows; ++r) {
                    float* out = C + (m0 + r);
                    for (int j = 0; j < kTokens; ++j) out[M * (n0 + j)] = tile[r][j];
                }
            }
#elif defined(__AVX2__)
            for (int64_t n0 = np; n0 < np_end; n0 += kTokens) {
                __m256 acc[kRows];
                const float* w[kRows];
                const float* b = B + n0;
#pragma unroll
                for (int r = 0; r < kRows; ++r) {
                    acc[r] = _mm256_setzero_ps();
                    w[r] = W + (m0 + r) * K;
                }
                for (int64_t k = 0; k < K; ++k) {
                    const __m256 v = _mm256_loadu_ps(b + k * P);
#pragma unroll
                    for (int r = 0; r < kRows; ++r)
                        acc[r] = _mm256_fmadd_ps(_mm256_set1_ps(w[r][k]), v, acc[r]);
                }
                alignas(32) float tile[kRows][kTokens];
#pragma unroll
                for (int r = 0; r < kRows; ++r) _mm256_store_ps(tile[r], acc[r]);
                for (int r = 0; r < kRows; ++r) {
                    float* out = C + (m0 + r);
                    for (int j = 0; j < kTokens; ++j) out[M * (n0 + j)] = tile[r][j];
                }
            }
#else
            for (int64_t n0 = np; n0 < np_end; n0 += kTokens)
                for (int r = 0; r < kRows; ++r)
                    for (int j = 0; j < kTokens; ++j) {
                        float sum = 0.f;
                        for (int64_t k = 0; k < K; ++k) sum += W[k + (m0 + r) * K] * B[(n0 + j) + k * P];
                        C[(m0 + r) + M * (n0 + j)] = sum;
                    }
#endif
        }
    }

    // Remainder rows and the tokens past the last full tile.
    for (int64_t bi = first; bi < last; ++bi) {
        const int64_t m0 = bi * kRows;
        const int64_t rows = std::min<int64_t>(kRows, M - m0);
        for (int64_t m = m0 + (rows == kRows ? kRows : 0); m < m0 + rows; ++m)
            for (int64_t n = 0; n < N; ++n) {
                float sum = 0.f;
                for (int64_t k = 0; k < K; ++k) sum += W[k + m * K] * B[n + k * P];
                C[m + M * n] = sum;
            }
        if (rows == kRows)
            for (int r = 0; r < kRows; ++r)
                for (int64_t n = full_tokens; n < N; ++n) {
                    float sum = 0.f;
                    for (int64_t k = 0; k < K; ++k) sum += W[k + (m0 + r) * K] * B[n + k * P];
                    C[(m0 + r) + M * n] = sum;
                }
    }
    if (ith == 0 && std::getenv("LAYA_GEMM_DEBUG")) {
        std::fprintf(stderr, "[laya.gemm] M=%lld N=%lld K=%lld\n", (long long)M, (long long)N, (long long)K);
    }
}

} // namespace

void cpu_qkv_pack(ggml_tensor* dst, int ith, int nth, void*) {
    const auto* input = static_cast<const float*>(dst->src[0]->data);
    auto* output = static_cast<float*>(dst->data);
    const auto* cosine = dst->src[1] ? static_cast<const float*>(dst->src[1]->data) : nullptr;
    const auto* sine = dst->src[2] ? static_cast<const float*>(dst->src[2]->data) : nullptr;
    const int64_t length = dst->ne[1];
    const int64_t heads = dst->ne[2];
    const int64_t batch = dst->ne[3] / 3;
    if (dst->ne[0] != 64 || length < 1 || heads < 1 || batch < 1) return;
    const int64_t source_stride = 3 * heads * 64;   // one token in the fused QKV
    const int64_t output_stride = heads * 64;       // one token in the packed head
    const int64_t threads = nth > 0 ? nth : 1;
    for (int64_t component = 0; component < 3; ++component) {
        for (int64_t row = 0; row < batch; ++row) {
            for (int64_t head = 0; head < heads; ++head) {
                const float* source = input + ((row * length) * 3 * heads + component * heads + head) * 64;
                float* target = output + (((component * batch + row) * length) * heads + head) * 64;
                for (int64_t token = ith; token < length; token += threads) {
                    const float* src = source + token * source_stride;
                    float* out = target + token * output_stride;
                    if (component == 2 || !cosine || !sine) {
                        std::memcpy(out, src, 64 * sizeof(float));
                        continue;
                    }
                    const float* c = cosine + token * 64;
                    const float* s = sine + token * 64;
#if defined(__AVX512F__)
                    const __m512 a = _mm512_loadu_ps(src), b = _mm512_loadu_ps(src + 16);
                    const __m512 cc = _mm512_loadu_ps(src + 32), dd = _mm512_loadu_ps(src + 48);
                    // Round each product before adding: the scalar reference keeps
                    // the two products in separate floats, so no FMA contraction.
                    _mm512_storeu_ps(out,      _mm512_sub_ps(_mm512_mul_ps(a,  _mm512_loadu_ps(c)),
                                                              _mm512_mul_ps(cc, _mm512_loadu_ps(s))));
                    _mm512_storeu_ps(out + 16, _mm512_sub_ps(_mm512_mul_ps(b,  _mm512_loadu_ps(c + 16)),
                                                              _mm512_mul_ps(dd, _mm512_loadu_ps(s + 16))));
                    _mm512_storeu_ps(out + 32, _mm512_add_ps(_mm512_mul_ps(cc, _mm512_loadu_ps(c + 32)),
                                                              _mm512_mul_ps(a,  _mm512_loadu_ps(s + 32))));
                    _mm512_storeu_ps(out + 48, _mm512_add_ps(_mm512_mul_ps(dd, _mm512_loadu_ps(c + 48)),
                                                              _mm512_mul_ps(b,  _mm512_loadu_ps(s + 48))));
#else
                    for (int d = 0; d < 32; ++d) {
                        const float first = src[d] * c[d];
                        const float second = -src[d + 32] * s[d];
                        out[d] = first + second;
                    }
                    for (int d = 32; d < 64; ++d) {
                        const float first = src[d] * c[d];
                        const float second = src[d - 32] * s[d];
                        out[d] = first + second;
                    }
#endif
                }
            }
        }
    }
}

#if defined(LAYA_HAVE_OPENBLAS)
// Row slices: every worker owns a contiguous run of output rows that is a
// multiple of a cache line (16 floats), so no output line is shared and the
// packing buffers the library serialises internally are never hit concurrently
// with a different thread count.
void sgemm_cpu(ggml_tensor* dst, int ith, int nth, void*) {
    openblas_set_num_threads(1);
    const ggml_tensor* weight = dst->src[0];
    const ggml_tensor* input = dst->src[1];
    const int64_t K = weight->ne[0];
    const int64_t M = weight->ne[1];
    const int64_t N = dst->ne[1];
    const int64_t threads = nth > 0 ? nth : 1;
    const int64_t chunk = ((M + threads - 1) / threads + 15) / 16 * 16;
    const int64_t m0 = std::min(M, int64_t(ith) * chunk);
    const int64_t rows = std::min(chunk, M - m0);
    if (rows < 1) return;
    // C is column major with M contiguous; the weight already is K x M column
    // major, so it only needs a transpose flag and no repacking at all. Row m0 of
    // op(A) is column m0 of A, hence the K*m0 pointer offset.
    cblas_sgemm(CblasColMajor, CblasTrans, CblasNoTrans, (int)rows, (int)N, (int)K,
                1.0f, static_cast<const float*>(weight->data) + K * m0, (int)K,
                static_cast<const float*>(input->data), (int)K, 0.0f,
                static_cast<float*>(dst->data) + m0, (int)M);
}
#endif

ggml_tensor* cpu_linear(ggml_context* ctx, ggml_tensor* weight, ggml_tensor* input) {
    if (!weight || !input) return nullptr;
    if (weight->type != GGML_TYPE_F32 || input->type != GGML_TYPE_F32) return nullptr;
    if (!ggml_is_contiguous(weight) || !ggml_is_contiguous(input)) return nullptr;
    if (weight->ne[2] != 1 || weight->ne[3] != 1 || input->ne[2] != 1 || input->ne[3] != 1) return nullptr;
    if (input->ne[0] != weight->ne[0] || weight->ne[0] < 1 || weight->ne[1] < 1 || input->ne[1] < 1) return nullptr;

#if defined(LAYA_HAVE_OPENBLAS)
    ggml_tensor* blas_args[]{weight, input};
    ggml_tensor* result = ggml_custom_4d(ctx, GGML_TYPE_F32, weight->ne[1], input->ne[1], 1, 1,
                                        blas_args, 2, sgemm_cpu, GGML_N_TASKS_MAX, nullptr);
    ggml_set_name(result, "laya.cpu-linear-blas");
    return result;
#else
    const int64_t padded = (input->ne[1] + kTokens - 1) / kTokens * kTokens;
    ggml_tensor* pack_args[]{input};
    ggml_tensor* packed = ggml_custom_4d(ctx, GGML_TYPE_F32, padded, weight->ne[0], 1, 1,
                                        pack_args, 1, pack_cpu, GGML_N_TASKS_MAX, nullptr);
    ggml_set_name(packed, "laya.cpu-pack");
    ggml_tensor* gemm_args[]{weight, packed};
    ggml_tensor* result = ggml_custom_4d(ctx, GGML_TYPE_F32, weight->ne[1], input->ne[1], 1, 1,
                                        gemm_args, 2, gemm_cpu, GGML_N_TASKS_MAX, nullptr);
    ggml_set_name(result, "laya.cpu-linear");
    return result;
#endif
}

} // namespace laya
