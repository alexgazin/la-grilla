// 61 · HTDemucs v4 forward pass (group S, architect A1.3). Mirrors demucs 4.0.1 htdemucs.py, hdemucs.py,
// demucs.py (DConv) and transformer.py in eval mode; see HTDemucs.hpp for the layouts and the tiling.
#include "HTDemucs.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>

namespace lgstems {

namespace {

// --- Elementwise math ---------------------------------------------------------------------------
// exp with Cephes' range reduction and polynomial (≈ 1 ulp), written so compilers can vectorise it.
inline float fastExp(float x) {
    x = std::min(88.0f, std::max(-87.0f, x));
    const float scaled = x * 1.44269504088896341f;
    const int n = int(scaled + (scaled >= 0 ? 0.5f : -0.5f));
    const float k = float(n);
    float r = x - k * 0.693359375f;
    r = r - k * -2.12194440e-4f;
    const float z = r * r;
    float y = 1.9875691500e-4f;
    y = y * r + 1.3981999507e-3f;
    y = y * r + 8.3334519073e-3f;
    y = y * r + 4.1665795894e-2f;
    y = y * r + 1.6666665459e-1f;
    y = y * r + 5.0000001201e-1f;
    y = y * z + r + 1.0f;
    const uint32_t bits = uint32_t(n + 127) << 23;
    float scale;
    std::memcpy(&scale, &bits, 4);
    return y * scale;
}

inline float sigmoid(float x) { return 1.0f / (1.0f + fastExp(-x)); }

// erf by Abramowitz & Stegun 7.1.26 (|error| ≤ 1.5e-7), the formula PyTorch's vectorised GELU uses.
inline float erfApprox(float x) {
    const float a = std::fabs(x);
    const float t = 1.0f / (1.0f + 0.3275911f * a);
    float r = 1.061405429f;
    r = r * t - 1.453152027f;
    r = r * t + 1.421413741f;
    r = r * t - 0.284496736f;
    r = r * t + 0.254829592f;
    const float e = 1.0f - r * t * fastExp(-a * a);
    return x < 0 ? -e : e;
}

inline float gelu(float x) { return x * 0.5f * (1.0f + erfApprox(x * 0.70710678118654752f)); }

void geluInPlace(float *x, size_t n) {
    for (size_t i = 0; i < n; i++) x[i] = gelu(x[i]);
}

// exp(scale × x − max) in place; returns 1 / Σ (the caller normalises). Loops kept simple so they vectorise.
float softmaxRow(float *x, int n, float scale) {
    float largest = -3.0e38f;
    for (int j = 0; j < n; j++) largest = std::max(largest, x[j]);
    largest *= scale;
    for (int j = 0; j < n; j++) x[j] = fastExp(x[j] * scale - largest);
    double sum = 0;
    for (int j = 0; j < n; j++) sum += x[j];
    return float(1.0 / sum);
}

inline size_t align16(size_t floats) { return (floats + 15) & ~size_t(15); }

// Weights of one layer widened into one arena buffer for the duration of the layer.
struct Widened {
    Buffer buffer;
    const float *pointer[48] = {};
    Widened(Work &work, const TensorRef *const *refs, int count) {
        size_t total = 0;
        for (int i = 0; i < count; i++) total += refs[i] && *refs[i] ? align16(size_t(refs[i]->count)) : 0;
        buffer = Buffer(*work.arena, std::max<size_t>(total, 16));
        float *cursor = need(buffer);
        for (int i = 0; i < count; i++) {
            if (!refs[i] || !*refs[i]) continue;
            refs[i]->widen(cursor);
            pointer[i] = cursor;
            cursor += align16(size_t(refs[i]->count));
        }
    }
    const float *operator[](int i) const { return pointer[i]; }
};

// Per-worker scratch: `floats` for each worker, 64-byte aligned.
struct Scratch {
    Buffer buffer;
    size_t each = 0;
    Scratch(Work &work, size_t floats) : each(align16(floats)) { buffer = Buffer(*work.arena, each * size_t(work.pool->threads())); need(buffer); }
    float *at(int worker) const { return buffer.get() + each * size_t(worker); }
};

// Sum and sum of squares in double, folded in a fixed order.
struct Moments {
    double sum = 0, squares = 0;
    void add(const float *x, size_t n) {
        double s = 0, q = 0;
        for (size_t i = 0; i < n; i++) { s += x[i]; q += double(x[i]) * x[i]; }
        sum += s;
        squares += q;
    }
};

void addBias(float *x, const float *bias, int channels, size_t n, size_t ld) {
    for (int c = 0; c < channels; c++) {
        float *row = x + size_t(c) * ld;
        const float b = bias[c];
        for (size_t i = 0; i < n; i++) row[i] += b;
    }
}

// GroupNorm(1, channels) over x[channels][n] (stride ld), then the per-channel affine.
void groupNorm1(float *x, int channels, size_t n, size_t ld, const float *gamma, const float *beta) {
    Moments m;
    for (int c = 0; c < channels; c++) m.add(x + size_t(c) * ld, n);
    const double count = double(channels) * double(n);
    const double mean = m.sum / count;
    const double variance = std::max(0.0, m.squares / count - mean * mean);
    const double inverse = 1.0 / std::sqrt(variance + 1e-5);
    for (int c = 0; c < channels; c++) {
        float *row = x + size_t(c) * ld;
        const float a = float(inverse * gamma[c]);
        const float b = float(beta[c] - mean * inverse * gamma[c]);
        for (size_t i = 0; i < n; i++) row[i] = row[i] * a + b;
    }
}

// --- DConv ----------------------------------------------------------------------------------------
// demucs.DConv on frequency rows: z[C][rows × T] where each row is an independent (C × T) sequence.
// Weights: conv1 (hidden × C × 3), norm1, conv2 (2C × hidden × 1), norm2, scale (C).
size_t dconvRowsScratch(int channels, int hidden, size_t n) { return align16(size_t(channels) * 3 * n) + align16(size_t(hidden) * n) + align16(size_t(2 * channels) * n); }

void dconvRows(const float *const *w, int dilation, int channels, int hidden, float *z, int rows, int T, float *scratch, float *gemmScratch,
               const Gemm &gemm) {
    const size_t n = size_t(rows) * size_t(T);
    float *patches = scratch;
    float *h = patches + align16(size_t(channels) * 3 * n);
    float *g = h + align16(size_t(hidden) * n);
    for (int c = 0; c < channels; c++)
        for (int k = 0; k < 3; k++) {
            float *target = patches + (size_t(c) * 3 + size_t(k)) * n;
            const int shift = (k - 1) * dilation;
            for (int r = 0; r < rows; r++) {
                const float *source = z + size_t(c) * n + size_t(r) * T;
                float *line = target + size_t(r) * T;
                for (int t = 0; t < T; t++) {
                    const int u = t + shift;
                    line[t] = (u >= 0 && u < T) ? source[u] : 0.f;
                }
            }
        }
    gemm(false, false, hidden, int(n), channels * 3, w[0], channels * 3, patches, int(n), h, int(n), false, gemmScratch);
    addBias(h, w[1], hidden, n, n);
    for (int r = 0; r < rows; r++) groupNorm1(h + size_t(r) * T, hidden, size_t(T), n, w[2], w[3]);
    geluInPlace(h, size_t(hidden) * n);
    gemm(false, false, 2 * channels, int(n), hidden, w[4], hidden, h, int(n), g, int(n), false, gemmScratch);
    addBias(g, w[5], 2 * channels, n, n);
    for (int r = 0; r < rows; r++) groupNorm1(g + size_t(r) * T, 2 * channels, size_t(T), n, w[6], w[7]);
    for (int c = 0; c < channels; c++) {
        float *row = z + size_t(c) * n;
        const float *a = g + size_t(c) * n, *b = g + size_t(c + channels) * n;
        const float s = w[8][c];
        for (size_t i = 0; i < n; i++) row[i] += s * (a[i] * sigmoid(b[i]));
    }
}

// demucs.DConv on a time tensor z[C][T]: the group norms span the whole sequence, so the layer runs over
// column tiles in passes (moments, then the normalised values).
void dconvTime(const float *const *w, int dilation, int channels, int hidden, float *z, int T, Work &work) {
    Pool &pool = *work.pool;
    const int tileCols = 1024;
    const int tiles = (T + tileCols - 1) / tileCols;
    Tensor hTensor = makeTensor(*work.arena, hidden, 1, T);
    float *h = hTensor.data();
    Buffer partialBuffer(*work.arena, size_t(tiles) * 4);
    double *partial = reinterpret_cast<double *>(need(partialBuffer));
    Scratch scratch(work, align16(size_t(channels) * 3 * tileCols) + align16(size_t(2 * channels) * tileCols) + gemmScratchFloats());
    work.flops += 2.0 * hidden * channels * 3 * T + 2 * 2.0 * (2 * channels) * hidden * T;
    // conv1 → h, with its moments.
    parallelFor(pool, tiles, [&](int tile, int worker) {
        const int j0 = tile * tileCols, cols = std::min(tileCols, T - j0);
        float *patches = scratch.at(worker);
        float *gemmScratch = patches + align16(size_t(channels) * 3 * tileCols) + align16(size_t(2 * channels) * tileCols);
        for (int c = 0; c < channels; c++)
            for (int k = 0; k < 3; k++) {
                float *line = patches + (size_t(c) * 3 + size_t(k)) * size_t(cols);
                const float *source = z + size_t(c) * size_t(T);
                const int shift = (k - 1) * dilation;
                for (int j = 0; j < cols; j++) {
                    const int u = j0 + j + shift;
                    line[j] = (u >= 0 && u < T) ? source[u] : 0.f;
                }
            }
        work.gemm(false, false, hidden, cols, channels * 3, w[0], channels * 3, patches, cols, h + j0, T, false, gemmScratch);
        Moments m;
        for (int c = 0; c < hidden; c++) {
            float *row = h + size_t(c) * size_t(T) + size_t(j0);
            const float b = w[1][c];
            for (int j = 0; j < cols; j++) row[j] += b;
            m.add(row, size_t(cols));
        }
        partial[2 * tile] = m.sum;
        partial[2 * tile + 1] = m.squares;
    });
    double sum = 0, squares = 0;
    for (int tile = 0; tile < tiles; tile++) { sum += partial[2 * tile]; squares += partial[2 * tile + 1]; }
    double count = double(hidden) * T;
    double mean = sum / count, inverse = 1.0 / std::sqrt(std::max(0.0, squares / count - mean * mean) + 1e-5);
    parallelFor(pool, tiles, [&](int tile, int) {
        const int j0 = tile * tileCols, cols = std::min(tileCols, T - j0);
        for (int c = 0; c < hidden; c++) {
            float *row = h + size_t(c) * size_t(T) + size_t(j0);
            const float a = float(inverse * w[2][c]), b = float(w[3][c] - mean * inverse * w[2][c]);
            for (int j = 0; j < cols; j++) row[j] = gelu(row[j] * a + b);
        }
    });
    // conv2: moments first, then recompute, normalise, gate and add.
    parallelFor(pool, tiles, [&](int tile, int worker) {
        const int j0 = tile * tileCols, cols = std::min(tileCols, T - j0);
        float *g = scratch.at(worker) + align16(size_t(channels) * 3 * tileCols);
        float *gemmScratch = g + align16(size_t(2 * channels) * tileCols);
        work.gemm(false, false, 2 * channels, cols, hidden, w[4], hidden, h + j0, T, g, cols, false, gemmScratch);
        Moments m;
        for (int c = 0; c < 2 * channels; c++) {
            float *row = g + size_t(c) * size_t(cols);
            const float b = w[5][c];
            for (int j = 0; j < cols; j++) row[j] += b;
            m.add(row, size_t(cols));
        }
        partial[2 * tile] = m.sum;
        partial[2 * tile + 1] = m.squares;
    });
    sum = 0;
    squares = 0;
    for (int tile = 0; tile < tiles; tile++) { sum += partial[2 * tile]; squares += partial[2 * tile + 1]; }
    count = double(2 * channels) * T;
    mean = sum / count;
    inverse = 1.0 / std::sqrt(std::max(0.0, squares / count - mean * mean) + 1e-5);
    parallelFor(pool, tiles, [&](int tile, int worker) {
        const int j0 = tile * tileCols, cols = std::min(tileCols, T - j0);
        float *g = scratch.at(worker) + align16(size_t(channels) * 3 * tileCols);
        float *gemmScratch = g + align16(size_t(2 * channels) * tileCols);
        work.gemm(false, false, 2 * channels, cols, hidden, w[4], hidden, h + j0, T, g, cols, false, gemmScratch);
        for (int c = 0; c < 2 * channels; c++) {
            float *row = g + size_t(c) * size_t(cols);
            const float b = w[5][c];
            const float a = float(inverse * w[6][c]), shift = float(w[7][c] - mean * inverse * w[6][c]);
            for (int j = 0; j < cols; j++) row[j] = (row[j] + b) * a + shift;
        }
        for (int c = 0; c < channels; c++) {
            float *row = z + size_t(c) * size_t(T) + size_t(j0);
            const float *a = g + size_t(c) * size_t(cols), *b = g + size_t(c + channels) * size_t(cols);
            const float s = w[8][c];
            for (int j = 0; j < cols; j++) row[j] += s * (a[j] * sigmoid(b[j]));
        }
    });
}

int collectDConv(const std::vector<DConvLayer> &layers, const TensorRef **refs, int at) {
    for (const auto &layer : layers) {
        const TensorRef *list[9] = {&layer.conv1W, &layer.conv1B, &layer.norm1W, &layer.norm1B, &layer.conv2W,
                                    &layer.conv2B, &layer.norm2W, &layer.norm2B, &layer.scale};
        for (auto *ref : list) refs[at++] = ref;
    }
    return at;
}

int hiddenOf(const std::vector<DConvLayer> &layers) { return layers.empty() ? 0 : int(layers[0].conv1W.shape[0]); }

}  // namespace

Tensor makeTensor(Arena &arena, int channels, int rows, int cols) {
    Tensor t;
    t.channels = channels;
    t.rows = rows;
    t.cols = cols;
    t.buffer = Buffer(arena, size_t(channels) * size_t(rows) * size_t(cols));
    need(t.buffer);
    return t;
}

// --- Encoders -------------------------------------------------------------------------------------

Tensor runFreqEncoder(const EncoderLayer &L, const Tensor &in, Work &work) {
    const int ci = L.chin, co = L.chout, K = L.kernel, S = L.stride, P = L.pad;
    const int fin = in.rows, T = in.cols;
    const int fout = (fin + 2 * P - K) / S + 1;
    Tensor out = makeTensor(*work.arena, co, fout, T);
    const TensorRef *refs[48];
    refs[0] = &L.convW; refs[1] = &L.convB; refs[2] = &L.rewriteW; refs[3] = &L.rewriteB;
    const int count = collectDConv(L.dconv, refs, 4);
    Widened w(work, refs, count);
    const int hidden = hiddenOf(L.dconv);
    const int rowsPerTile = std::max(1, std::min(std::max(1, 1536 / T), fout / 8));
    const int tiles = (fout + rowsPerTile - 1) / rowsPerTile;
    const size_t cols = size_t(rowsPerTile) * size_t(T);
    const size_t patchFloats = align16(size_t(ci) * K * cols), zFloats = align16(size_t(co) * cols), rFloats = align16(size_t(2 * co) * cols);
    const size_t dFloats = L.dconv.empty() ? 0 : dconvRowsScratch(co, hidden, cols);
    Scratch scratch(work, patchFloats + zFloats + rFloats + dFloats + gemmScratchFloats());
    work.flops += 2.0 * co * ci * K * fout * T + 2.0 * (2 * co) * co * fout * T +
                  double(L.dconv.size()) * (2.0 * hidden * co * 3 + 2.0 * 2 * co * hidden) * fout * T;
    parallelFor(*work.pool, tiles, [&](int tile, int worker) {
        const int f0 = tile * rowsPerTile, rows = std::min(rowsPerTile, fout - f0);
        const size_t n = size_t(rows) * size_t(T);
        float *patches = scratch.at(worker);
        float *z = patches + patchFloats;
        float *r = z + zFloats;
        float *d = r + rFloats;
        float *gemmScratch = d + dFloats;
        for (int c = 0; c < ci; c++)
            for (int k = 0; k < K; k++) {
                float *target = patches + (size_t(c) * K + size_t(k)) * n;
                for (int row = 0; row < rows; row++) {
                    const int f = S * (f0 + row) + k - P;
                    float *line = target + size_t(row) * T;
                    if (f < 0 || f >= fin) std::memset(line, 0, size_t(T) * sizeof(float));
                    else std::memcpy(line, in.data() + (size_t(c) * fin + size_t(f)) * T, size_t(T) * sizeof(float));
                }
            }
        work.gemm(false, false, co, int(n), ci * K, w[0], ci * K, patches, int(n), z, int(n), false, gemmScratch);
        addBias(z, w[1], co, n, n);
        geluInPlace(z, size_t(co) * n);
        for (size_t layer = 0; layer < L.dconv.size(); layer++)
            dconvRows(&w.pointer[4 + 9 * layer], L.dconv[layer].dilation, co, hidden, z, rows, T, d, gemmScratch, work.gemm);
        work.gemm(false, false, 2 * co, int(n), co, w[2], co, z, int(n), r, int(n), false, gemmScratch);
        addBias(r, w[3], 2 * co, n, n);
        for (int c = 0; c < co; c++) {
            float *target = out.data() + (size_t(c) * fout + size_t(f0)) * T;
            const float *a = r + size_t(c) * n, *b = r + size_t(c + co) * n;
            for (size_t i = 0; i < n; i++) target[i] = a[i] * sigmoid(b[i]);
        }
    });
    return out;
}

Tensor runTimeEncoder(const EncoderLayer &L, const Tensor &in, Work &work) {
    const int ci = L.chin, co = L.chout, K = L.kernel, S = L.stride, P = L.pad;
    const int tin = in.cols;
    const int padded = (tin + S - 1) / S * S;  // demucs pads the end to a multiple of the stride
    const int tout = (padded + 2 * P - K) / S + 1;
    Tensor out = makeTensor(*work.arena, co, 1, tout);
    const TensorRef *refs[48];
    refs[0] = &L.convW; refs[1] = &L.convB; refs[2] = &L.rewriteW; refs[3] = &L.rewriteB;
    const int count = collectDConv(L.dconv, refs, 4);
    Widened w(work, refs, count);
    const int hidden = hiddenOf(L.dconv);
    const int tileCols = 1024;
    const int tiles = (tout + tileCols - 1) / tileCols;
    const size_t patchFloats = align16(size_t(ci) * K * tileCols), rFloats = align16(size_t(2 * co) * tileCols);
    Scratch scratch(work, patchFloats + rFloats + gemmScratchFloats());
    work.flops += 2.0 * co * ci * K * tout + 2.0 * (2 * co) * co * tout;
    parallelFor(*work.pool, tiles, [&](int tile, int worker) {
        const int j0 = tile * tileCols, cols = std::min(tileCols, tout - j0);
        float *patches = scratch.at(worker);
        float *gemmScratch = patches + patchFloats + rFloats;
        for (int c = 0; c < ci; c++)
            for (int k = 0; k < K; k++) {
                float *line = patches + (size_t(c) * K + size_t(k)) * size_t(cols);
                const float *source = in.data() + size_t(c) * size_t(tin);
                for (int j = 0; j < cols; j++) {
                    const int u = S * (j0 + j) + k - P;
                    line[j] = (u >= 0 && u < tin) ? source[u] : 0.f;
                }
            }
        float *z = out.data() + j0;
        work.gemm(false, false, co, cols, ci * K, w[0], ci * K, patches, cols, z, tout, false, gemmScratch);
        for (int c = 0; c < co; c++) {
            float *row = z + size_t(c) * size_t(tout);
            const float b = w[1][c];
            for (int j = 0; j < cols; j++) row[j] = gelu(row[j] + b);
        }
    });
    for (size_t layer = 0; layer < L.dconv.size(); layer++)
        dconvTime(&w.pointer[4 + 9 * layer], L.dconv[layer].dilation, co, hidden, out.data(), tout, work);
    // Rewrite (1×1) and GLU, in place column tile by column tile.
    parallelFor(*work.pool, tiles, [&](int tile, int worker) {
        const int j0 = tile * tileCols, cols = std::min(tileCols, tout - j0);
        float *r = scratch.at(worker) + patchFloats;
        float *gemmScratch = r + rFloats;
        float *z = out.data() + j0;
        work.gemm(false, false, 2 * co, cols, co, w[2], co, z, tout, r, cols, false, gemmScratch);
        for (int c = 0; c < co; c++) {
            float *row = z + size_t(c) * size_t(tout);
            const float *a = r + size_t(c) * size_t(cols), *b = r + size_t(c + co) * size_t(cols);
            const float ba = w[3][c], bb = w[3][c + co];
            for (int j = 0; j < cols; j++) row[j] = (a[j] + ba) * sigmoid(b[j] + bb);
        }
    });
    return out;
}

void addFreqEmbedding(const Spec &spec, Tensor &x, Work &work) {
    const int channels = x.channels, rows = x.rows, T = x.cols;
    const float scale = float(spec.config.freqEmb), boost = float(spec.config.embScale);
    const TensorRef *refs[1] = {&spec.freqEmb};
    Widened w(work, refs, 1);
    parallelFor(*work.pool, channels, [&](int c, int) {
        for (int f = 0; f < rows; f++) {
            const float e = scale * (w[0][size_t(f) * channels + c] * boost);
            float *line = x.data() + (size_t(c) * rows + size_t(f)) * T;
            for (int t = 0; t < T; t++) line[t] += e;
        }
    });
}

// --- Decoders -------------------------------------------------------------------------------------

Tensor runFreqDecoder(const DecoderLayer &L, const Tensor &in, const Tensor &skip, Work &work) {
    const int ci = L.chin, co = L.chout, K = L.kernel, S = L.stride, P = L.pad, RK = L.rewriteKernel, ctx = RK / 2;
    const int fin = in.rows, T = in.cols;
    const int fout = (fin - 1) * S + K - 2 * P;
    Tensor out = makeTensor(*work.arena, co, fout, T);
    std::memset(out.data(), 0, out.size() * sizeof(float));
    const TensorRef *refs[48];
    refs[0] = &L.convTrW; refs[1] = &L.convTrB; refs[2] = &L.rewriteW; refs[3] = &L.rewriteB;
    const int count = collectDConv(L.dconv, refs, 4);
    Widened w(work, refs, count);
    const int hidden = hiddenOf(L.dconv);
    const int rowsPerTile = std::max(1, std::min(std::max(1, 1536 / T), fin / 8));
    const int tiles = (fin + rowsPerTile - 1) / rowsPerTile;
    const size_t cols = size_t(rowsPerTile) * size_t(T);
    const size_t patchFloats = align16(size_t(ci) * RK * RK * cols), rFloats = align16(size_t(2 * ci) * cols), yFloats = align16(size_t(ci) * cols);
    const size_t zFloats = align16(size_t(co) * K * cols);
    const size_t dFloats = L.dconv.empty() ? 0 : dconvRowsScratch(ci, hidden, cols);
    Scratch scratch(work, patchFloats + rFloats + yFloats + std::max(zFloats, dFloats) + gemmScratchFloats());
    work.flops += 2.0 * (2 * ci) * ci * RK * RK * fin * T + 2.0 * co * K * ci * fin * T +
                  double(L.dconv.size()) * (2.0 * hidden * ci * 3 + 2.0 * 2 * ci * hidden) * fin * T;
    auto runTile = [&](int tile, int worker) {
        const int f0 = tile * rowsPerTile, rows = std::min(rowsPerTile, fin - f0);
        const size_t n = size_t(rows) * size_t(T);
        float *patches = scratch.at(worker);
        float *r = patches + patchFloats;
        float *y = r + rFloats;
        float *z = y + yFloats;  // dconv scratch first, then the transposed-conv columns
        float *gemmScratch = z + std::max(zFloats, dFloats);
        // im2col of (input + skip) for the (RK × RK) rewrite over (frequency, time), zero padded by ctx.
        for (int c = 0; c < ci; c++)
            for (int kf = 0; kf < RK; kf++)
                for (int kt = 0; kt < RK; kt++) {
                    float *target = patches + ((size_t(c) * RK + size_t(kf)) * RK + size_t(kt)) * n;
                    for (int row = 0; row < rows; row++) {
                        const int f = f0 + row + kf - ctx;
                        float *line = target + size_t(row) * T;
                        if (f < 0 || f >= fin) { std::memset(line, 0, size_t(T) * sizeof(float)); continue; }
                        const float *a = in.data() + (size_t(c) * fin + size_t(f)) * T;
                        const float *b = skip.data() + (size_t(c) * fin + size_t(f)) * T;
                        const int shift = kt - ctx;
                        for (int t = 0; t < T; t++) {
                            const int u = t + shift;
                            line[t] = (u >= 0 && u < T) ? a[u] + b[u] : 0.f;
                        }
                    }
                }
        work.gemm(false, false, 2 * ci, int(n), ci * RK * RK, w[2], ci * RK * RK, patches, int(n), r, int(n), false, gemmScratch);
        for (int c = 0; c < ci; c++) {
            const float *a = r + size_t(c) * n, *b = r + size_t(c + ci) * n;
            const float ba = w[3][c], bb = w[3][c + ci];
            float *line = y + size_t(c) * n;
            for (size_t i = 0; i < n; i++) line[i] = (a[i] + ba) * sigmoid(b[i] + bb);
        }
        for (size_t layer = 0; layer < L.dconv.size(); layer++)
            dconvRows(&w.pointer[4 + 9 * layer], L.dconv[layer].dilation, ci, hidden, y, rows, T, z, gemmScratch, work.gemm);
        // Transposed conv: columns (co × K) = Wᵀ · y, where W is stored (ci × co × K).
        work.gemm(true, false, co * K, int(n), ci, w[0], co * K, y, int(n), z, int(n), false, gemmScratch);
        for (int c = 0; c < co; c++)
            for (int k = 0; k < K; k++) {
                const float *source = z + (size_t(c) * K + size_t(k)) * n;
                for (int row = 0; row < rows; row++) {
                    const int o = S * (f0 + row) + k - P;
                    if (o < 0 || o >= fout) continue;
                    float *target = out.data() + (size_t(c) * fout + size_t(o)) * T;
                    const float *line = source + size_t(row) * T;
                    for (int t = 0; t < T; t++) target[t] += line[t];
                }
            }
    };
    // Neighbouring tiles share output rows: even tiles first, then odd ones.
    for (int phase = 0; phase < 2; phase++) {
        const int phaseTiles = (tiles - phase + 1) / 2;
        parallelFor(*work.pool, phaseTiles, [&](int index, int worker) { runTile(2 * index + phase, worker); });
    }
    parallelFor(*work.pool, co, [&](int c, int) {
        float *plane = out.data() + size_t(c) * fout * T;
        const float b = w[1][c];
        const size_t n = size_t(fout) * T;
        if (L.last) for (size_t i = 0; i < n; i++) plane[i] += b;
        else for (size_t i = 0; i < n; i++) plane[i] = gelu(plane[i] + b);
    });
    return out;
}

Tensor runTimeDecoder(const DecoderLayer &L, const Tensor &in, const Tensor &skip, int length, Work &work) {
    const int ci = L.chin, co = L.chout, K = L.kernel, S = L.stride, P = L.pad, RK = L.rewriteKernel, ctx = RK / 2;
    const int tin = in.cols;
    const TensorRef *refs[48];
    refs[0] = &L.convTrW; refs[1] = &L.convTrB; refs[2] = &L.rewriteW; refs[3] = &L.rewriteB;
    const int count = collectDConv(L.dconv, refs, 4);
    Widened w(work, refs, count);
    const int hidden = hiddenOf(L.dconv);
    const int tileCols = 1024;
    const int tiles = (tin + tileCols - 1) / tileCols;
    Tensor y = makeTensor(*work.arena, ci, 1, tin);
    work.flops += 2.0 * (2 * ci) * ci * RK * tin + 2.0 * co * K * ci * tin;
    {
        const size_t patchFloats = align16(size_t(ci) * RK * tileCols), rFloats = align16(size_t(2 * ci) * tileCols);
        Scratch scratch(work, patchFloats + rFloats + gemmScratchFloats());
        parallelFor(*work.pool, tiles, [&](int tile, int worker) {
            const int j0 = tile * tileCols, cols = std::min(tileCols, tin - j0);
            float *patches = scratch.at(worker);
            float *r = patches + patchFloats;
            float *gemmScratch = r + rFloats;
            for (int c = 0; c < ci; c++)
                for (int k = 0; k < RK; k++) {
                    float *line = patches + (size_t(c) * RK + size_t(k)) * size_t(cols);
                    const float *a = in.data() + size_t(c) * tin, *b = skip.data() + size_t(c) * tin;
                    for (int j = 0; j < cols; j++) {
                        const int u = j0 + j + k - ctx;
                        line[j] = (u >= 0 && u < tin) ? a[u] + b[u] : 0.f;
                    }
                }
            work.gemm(false, false, 2 * ci, cols, ci * RK, w[2], ci * RK, patches, cols, r, cols, false, gemmScratch);
            for (int c = 0; c < ci; c++) {
                const float *a = r + size_t(c) * cols, *b = r + size_t(c + ci) * cols;
                const float ba = w[3][c], bb = w[3][c + ci];
                float *line = y.data() + size_t(c) * tin + j0;
                for (int j = 0; j < cols; j++) line[j] = (a[j] + ba) * sigmoid(b[j] + bb);
            }
        });
    }
    for (size_t layer = 0; layer < L.dconv.size(); layer++)
        dconvTime(&w.pointer[4 + 9 * layer], L.dconv[layer].dilation, ci, hidden, y.data(), tin, work);
    Tensor out = makeTensor(*work.arena, co, 1, length);
    std::memset(out.data(), 0, out.size() * sizeof(float));
    {
        const size_t zFloats = align16(size_t(co) * K * tileCols);
        Scratch scratch(work, zFloats + gemmScratchFloats());
        auto runTile = [&](int tile, int worker) {
            const int j0 = tile * tileCols, cols = std::min(tileCols, tin - j0);
            float *z = scratch.at(worker);
            float *gemmScratch = z + zFloats;
            work.gemm(true, false, co * K, cols, ci, w[0], co * K, y.data() + j0, tin, z, cols, false, gemmScratch);
            for (int c = 0; c < co; c++) {
                float *target = out.data() + size_t(c) * length;
                for (int k = 0; k < K; k++) {
                    const float *line = z + (size_t(c) * K + size_t(k)) * size_t(cols);
                    for (int j = 0; j < cols; j++) {
                        const int o = S * (j0 + j) + k - P;
                        if (o >= 0 && o < length) target[o] += line[j];
                    }
                }
            }
        };
        for (int phase = 0; phase < 2; phase++) {
            const int phaseTiles = (tiles - phase + 1) / 2;
            parallelFor(*work.pool, phaseTiles, [&](int index, int worker) { runTile(2 * index + phase, worker); });
        }
    }
    parallelFor(*work.pool, co, [&](int c, int) {
        float *line = out.data() + size_t(c) * length;
        const float b = w[1][c];
        if (L.last) for (int i = 0; i < length; i++) line[i] += b;
        else for (int i = 0; i < length; i++) line[i] = gelu(line[i] + b);
    });
    return out;
}

Tensor runPointwise(const TensorRef &weight, const TensorRef &bias, const Tensor &input, Work &work) {
    const int co = int(weight.shape[0]), ci = int(weight.shape[1]);
    const int n = input.rows * input.cols;
    Tensor out = makeTensor(*work.arena, co, input.rows, input.cols);
    const TensorRef *refs[2] = {&weight, &bias};
    Widened w(work, refs, 2);
    const int tileCols = 512;
    const int tiles = (n + tileCols - 1) / tileCols;
    Scratch scratch(work, gemmScratchFloats());
    work.flops += 2.0 * co * ci * n;
    parallelFor(*work.pool, tiles, [&](int tile, int worker) {
        const int j0 = tile * tileCols, cols = std::min(tileCols, n - j0);
        work.gemm(false, false, co, cols, ci, w[0], ci, input.data() + j0, n, out.data() + j0, n, false, scratch.at(worker));
        for (int c = 0; c < co; c++) {
            float *row = out.data() + size_t(c) * n + j0;
            const float b = w[1][c];
            for (int j = 0; j < cols; j++) row[j] += b;
        }
    });
    return out;
}

// --- Transformer ------------------------------------------------------------------------------------

namespace {

// LayerNorm over the last axis of x[rows][C] into y.
void layerNorm(const float *x, float *y, int rows, int C, const float *gamma, const float *beta) {
    for (int r = 0; r < rows; r++) {
        const float *line = x + size_t(r) * C;
        double sum = 0, squares = 0;
        for (int c = 0; c < C; c++) { sum += line[c]; squares += double(line[c]) * line[c]; }
        const double mean = sum / C, variance = std::max(0.0, squares / C - mean * mean);
        const double inverse = 1.0 / std::sqrt(variance + 1e-5);
        float *out = y + size_t(r) * C;
        for (int c = 0; c < C; c++) out[c] = float((line[c] - mean) * inverse) * gamma[c] + beta[c];
    }
}

const int kTokenBlock = 128;

}  // namespace


void runTransformerLayer(const TransformerLayer &L, Tensor &tokens, const Tensor *other, Work &work) {
    const int N = tokens.channels, C = tokens.cols;
    const int hidden = int(L.linear1W.shape[0]);
    const int heads = L.heads, dh = C / heads;
    const TensorRef *refs[18] = {&L.inW, &L.inB, &L.outW, &L.outB, &L.linear1W, &L.linear1B, &L.linear2W, &L.linear2B, &L.norm1W,
                                 &L.norm1B, &L.norm2W, &L.norm2B, &L.norm3W, &L.norm3B, &L.normOutW, &L.normOutB, &L.gamma1, &L.gamma2};
    Widened w(work, refs, 18);
    Pool &pool = *work.pool;
    float *x = tokens.data();
    const int M = other ? other->channels : N;
    const int blocks = (N + kTokenBlock - 1) / kTokenBlock;
    const int otherBlocks = (M + kTokenBlock - 1) / kTokenBlock;
    // Projections: self-attention → QKV [N][3C]; cross-attention → Q [N][C] and KV [M][2C].
    const int qld = other ? C : 3 * C;
    Buffer qBuffer(*work.arena, size_t(N) * qld);
    float *q = need(qBuffer);
    Buffer kvBuffer;
    const float *kv = q + C;
    int kvld = 3 * C;
    {
        Scratch scratch(work, align16(size_t(kTokenBlock) * C) + gemmScratchFloats());
        work.flops += 2.0 * N * qld * C;
        parallelFor(pool, blocks, [&](int block, int worker) {
            const int r0 = block * kTokenBlock, rows = std::min(kTokenBlock, N - r0);
            float *normed = scratch.at(worker);
            float *gemmScratch = normed + align16(size_t(kTokenBlock) * C);
            layerNorm(x + size_t(r0) * C, normed, rows, C, w[8], w[9]);
            float *target = q + size_t(r0) * qld;
            work.gemm(false, true, rows, qld, C, normed, C, w[0], C, target, qld, false, gemmScratch);
            for (int r = 0; r < rows; r++)
                for (int c = 0; c < qld; c++) target[size_t(r) * qld + c] += w[1][c];
        });
        if (other) {
            kvBuffer = Buffer(*work.arena, size_t(M) * 2 * C);
            float *target0 = need(kvBuffer);
            kv = target0;
            kvld = 2 * C;
            work.flops += 2.0 * M * 2 * C * C;
            parallelFor(pool, otherBlocks, [&](int block, int worker) {
                const int r0 = block * kTokenBlock, rows = std::min(kTokenBlock, M - r0);
                float *normed = scratch.at(worker);
                float *gemmScratch = normed + align16(size_t(kTokenBlock) * C);
                layerNorm(other->data() + size_t(r0) * C, normed, rows, C, w[10], w[11]);
                float *target = target0 + size_t(r0) * 2 * C;
                work.gemm(false, true, rows, 2 * C, C, normed, C, w[0] + size_t(C) * C, C, target, 2 * C, false, gemmScratch);
                for (int r = 0; r < rows; r++)
                    for (int c = 0; c < 2 * C; c++) target[size_t(r) * 2 * C + c] += w[1][C + c];
            });
        }
    }
    // Attention, per head and block of query rows: softmax(q kᵀ / √dh) v.
    Buffer oBuffer(*work.arena, size_t(N) * C);
    float *o = need(oBuffer);
    {
        const int R = std::max(16, std::min(4096, work.attentionRows));
        const int queryBlocks = (N + R - 1) / R;
        Scratch scratch(work, align16(size_t(R) * M) + align16(size_t(R)) + gemmScratchFloats());
        const float scale = float(1.0 / std::sqrt(double(dh)));
        work.flops += 4.0 * N * M * C;
        parallelFor(pool, heads * queryBlocks, [&](int task, int worker) {
            const int h = task / queryBlocks, r0 = (task % queryBlocks) * R, rows = std::min(R, N - r0);
            float *s = scratch.at(worker);
            float *gemmScratch = s + align16(size_t(R) * M) + align16(size_t(R));
            work.gemm(false, true, rows, M, dh, q + size_t(r0) * qld + size_t(h) * dh, qld, kv + size_t(h) * dh, kvld, s, M, false, gemmScratch);
            float *inverse = s + align16(size_t(R) * M);
            for (int r = 0; r < rows; r++) inverse[r] = softmaxRow(s + size_t(r) * M, M, scale);
            float *target = o + size_t(r0) * C + size_t(h) * dh;
            work.gemm(false, false, rows, dh, M, s, M, kv + C + size_t(h) * dh, kvld, target, C, false, gemmScratch);
            // The softmax denominators are applied to the dh outputs rather than the M weights.
            for (int r = 0; r < rows; r++)
                for (int c = 0; c < dh; c++) target[size_t(r) * C + c] *= inverse[r];
        });
    }
    kvBuffer.reset();
    qBuffer.reset();
    // Output projection and the first residual.
    {
        Scratch scratch(work, align16(size_t(kTokenBlock) * C) + gemmScratchFloats());
        work.flops += 2.0 * N * C * C;
        parallelFor(pool, blocks, [&](int block, int worker) {
            const int r0 = block * kTokenBlock, rows = std::min(kTokenBlock, N - r0);
            float *f = scratch.at(worker);
            float *gemmScratch = f + align16(size_t(kTokenBlock) * C);
            work.gemm(false, true, rows, C, C, o + size_t(r0) * C, C, w[2], C, f, C, false, gemmScratch);
            for (int r = 0; r < rows; r++) {
                float *line = x + size_t(r0 + r) * C;
                const float *value = f + size_t(r) * C;
                for (int c = 0; c < C; c++) line[c] += (L.layerScale ? w[16][c] : 1.0f) * (value[c] + w[3][c]);
            }
        });
    }
    oBuffer.reset();
    // Feed-forward and the second residual, per token block.
    {
        const size_t normedFloats = align16(size_t(kTokenBlock) * C), hiddenFloats = align16(size_t(kTokenBlock) * hidden);
        Scratch scratch(work, 2 * normedFloats + hiddenFloats + gemmScratchFloats());
        const float *gamma = L.cross ? w[12] : w[10];
        const float *beta = L.cross ? w[13] : w[11];
        work.flops += 4.0 * N * hidden * C;
        parallelFor(pool, blocks, [&](int block, int worker) {
            const int r0 = block * kTokenBlock, rows = std::min(kTokenBlock, N - r0);
            float *normed = scratch.at(worker);
            float *h = normed + normedFloats;
            float *f = h + hiddenFloats;
            float *gemmScratch = f + normedFloats;
            layerNorm(x + size_t(r0) * C, normed, rows, C, gamma, beta);
            work.gemm(false, true, rows, hidden, C, normed, C, w[4], C, h, hidden, false, gemmScratch);
            for (int r = 0; r < rows; r++) {
                float *line = h + size_t(r) * hidden;
                for (int c = 0; c < hidden; c++) line[c] += w[5][c];
                if (L.gelu) geluInPlace(line, size_t(hidden));
                else for (int c = 0; c < hidden; c++) line[c] = std::max(0.0f, line[c]);
            }
            work.gemm(false, true, rows, C, hidden, h, hidden, w[6], hidden, f, C, false, gemmScratch);
            for (int r = 0; r < rows; r++) {
                float *line = x + size_t(r0 + r) * C;
                const float *value = f + size_t(r) * C;
                for (int c = 0; c < C; c++) line[c] += (L.layerScale ? w[17][c] : 1.0f) * (value[c] + w[7][c]);
            }
        });
    }
    // norm_out: GroupNorm(1, C) over every token and channel.
    if (L.normOut) {
        Buffer partialBuffer(*work.arena, size_t(blocks) * 4);
        double *partial = reinterpret_cast<double *>(need(partialBuffer));
        parallelFor(pool, blocks, [&](int block, int) {
            const int r0 = block * kTokenBlock, rows = std::min(kTokenBlock, N - r0);
            Moments m;
            m.add(x + size_t(r0) * C, size_t(rows) * C);
            partial[2 * block] = m.sum;
            partial[2 * block + 1] = m.squares;
        });
        double sum = 0, squares = 0;
        for (int block = 0; block < blocks; block++) { sum += partial[2 * block]; squares += partial[2 * block + 1]; }
        const double count = double(N) * C;
        const double mean = sum / count, inverse = 1.0 / std::sqrt(std::max(0.0, squares / count - mean * mean) + 1e-5);
        parallelFor(pool, blocks, [&](int block, int) {
            const int r0 = block * kTokenBlock, rows = std::min(kTokenBlock, N - r0);
            for (int r = 0; r < rows; r++) {
                float *line = x + size_t(r0 + r) * C;
                for (int c = 0; c < C; c++) line[c] = float((line[c] - mean) * inverse) * w[14][c] + w[15][c];
            }
        });
    }
}

namespace {

// demucs transformer.create_2d_sin_embedding, with torch's float32 roundings of the arguments.
void positions2D(int C, int f, int t, double maxPeriod, float *out) {
    const int half = C / 2;
    const float step = float(-(std::log(maxPeriod) / half));
    for (int i = 0; i < half / 2; i++) {
        const float div = float(std::exp(double(float(2 * i) * step)));
        const float pw = float(t) * div, ph = float(f) * div;
        out[2 * i] = float(std::sin(double(pw)));
        out[2 * i + 1] = float(std::cos(double(pw)));
        out[half + 2 * i] = float(std::sin(double(ph)));
        out[half + 2 * i + 1] = float(std::cos(double(ph)));
    }
}

// demucs transformer.create_sin_embedding (shift 0).
void positions1D(int C, int t, double maxPeriod, float *out) {
    const int half = C / 2;
    for (int c = 0; c < half; c++) {
        const float exponent = float(c) / float(half - 1);
        const float period = float(std::pow(maxPeriod, double(exponent)));
        const float phase = float(t) / period;
        out[c] = float(std::cos(double(phase)));
        out[half + c] = float(std::sin(double(phase)));
    }
}

}  // namespace

Tensor frequencyTokens(const Spec &spec, const Tensor &x, Work &work) {
    const int C = x.channels, F = x.rows, T = x.cols, N = F * T;
    Tensor tokens = makeTensor(*work.arena, N, 1, C);
    const TensorRef *refs[2] = {&spec.normInW, &spec.normInB};
    Widened w(work, refs, 2);
    const float weight = float(spec.config.tWeightPosEmbed);
    const double period = spec.config.tMaxPeriod;
    const int blocks = (N + kTokenBlock - 1) / kTokenBlock;
    Scratch scratch(work, size_t(C));
    parallelFor(*work.pool, blocks, [&](int block, int worker) {
        const int n0 = block * kTokenBlock, rows = std::min(kTokenBlock, N - n0);
        float *position = scratch.at(worker);
        for (int r = 0; r < rows; r++) {
            const int n = n0 + r, f = n / T, t = n % T;
            float *line = tokens.data() + size_t(n) * C;
            for (int c = 0; c < C; c++) line[c] = x.data()[(size_t(c) * F + size_t(f)) * T + size_t(t)];
            layerNorm(line, line, 1, C, w[0], w[1]);
            positions2D(C, f, t, period, position);
            for (int c = 0; c < C; c++) line[c] += weight * position[c];
        }
    });
    return tokens;
}

Tensor timeTokens(const Spec &spec, const Tensor &x, Work &work) {
    const int C = x.channels, N = x.cols;
    Tensor tokens = makeTensor(*work.arena, N, 1, C);
    const TensorRef *refs[2] = {&spec.normInTW, &spec.normInTB};
    Widened w(work, refs, 2);
    const float weight = float(spec.config.tWeightPosEmbed);
    const double period = spec.config.tMaxPeriod;
    const int blocks = (N + kTokenBlock - 1) / kTokenBlock;
    Scratch scratch(work, size_t(C));
    parallelFor(*work.pool, blocks, [&](int block, int worker) {
        const int n0 = block * kTokenBlock, rows = std::min(kTokenBlock, N - n0);
        float *position = scratch.at(worker);
        for (int r = 0; r < rows; r++) {
            const int n = n0 + r;
            float *line = tokens.data() + size_t(n) * C;
            for (int c = 0; c < C; c++) line[c] = x.data()[size_t(c) * N + size_t(n)];
            layerNorm(line, line, 1, C, w[0], w[1]);
            positions1D(C, n, period, position);
            for (int c = 0; c < C; c++) line[c] += weight * position[c];
        }
    });
    return tokens;
}

namespace {

// tokens [N][C] → [C][rows][cols] with N = rows × cols.
Tensor untoken(const Tensor &tokens, int rows, int cols, Work &work) {
    const int N = tokens.channels, C = tokens.cols;
    Tensor out = makeTensor(*work.arena, C, rows, cols);
    parallelFor(*work.pool, C, [&](int c, int) {
        float *plane = out.data() + size_t(c) * N;
        for (int n = 0; n < N; n++) plane[n] = tokens.data()[size_t(n) * C + size_t(c)];
    });
    return out;
}

// Mean and unbiased standard deviation, in double, over n floats split in fixed blocks.
void meanStd(const float *x, size_t n, Work &work, float &mean, float &std) {
    const int blocks = 64;
    double partial[2 * blocks];
    parallelFor(*work.pool, blocks, [&](int block, int) {
        const size_t a = n * size_t(block) / blocks, b = n * size_t(block + 1) / blocks;
        Moments m;
        m.add(x + a, b - a);
        partial[2 * block] = m.sum;
        partial[2 * block + 1] = m.squares;
    });
    double sum = 0, squares = 0;
    for (int block = 0; block < blocks; block++) { sum += partial[2 * block]; squares += partial[2 * block + 1]; }
    const double mu = sum / double(n);
    double variance = (squares - double(n) * mu * mu) / double(n > 1 ? n - 1 : 1);
    if (variance < 0) variance = 0;
    mean = float(mu);
    std = float(std::sqrt(variance));
}

}  // namespace

void forwardSegment(const Spec &spec, const FFT &fft, const std::vector<double> &window, const float *mix, float *out, Work &work) {
    const Config &config = spec.config;
    const int L = config.segmentFrames, F = spec.bins(), T = spec.frames(), A = config.audioChannels;
    const int sources = int(config.sources.size());
    Pool &pool = *work.pool;
    work.flops = 0;
    auto clock = std::chrono::steady_clock::now();
    auto stage = [&](const char *name) {
        if (!work.trace) return;
        const auto now = std::chrono::steady_clock::now();
        work.trace(work.traceContext, name, std::chrono::duration<double>(now - clock).count());
        clock = now;
    };
    // Spectrogram, complex as channels: [A × 2][F][T].
    Tensor z = makeTensor(*work.arena, 2 * A, F, T);
    {
        const int frameBlock = 16;
        const int blocks = (T + frameBlock - 1) / frameBlock;
        Scratch scratch(work, 2 * (size_t(fft.size()) * 3 + 8));
        parallelFor(pool, A * blocks, [&](int task, int worker) {
            const int c = task / blocks, first = (task % blocks) * frameBlock, count = std::min(frameBlock, T - first);
            double *buffer = reinterpret_cast<double *>(scratch.at(worker));
            spectrogram(fft, window.data(), mix + size_t(c) * L, L, 1, first, count, z.data() + size_t(2 * c) * F * T,
                        z.data() + size_t(2 * c + 1) * F * T, T, buffer);
        });
    }
    float mean = 0, std = 1;
    meanStd(z.data(), z.size(), work, mean, std);
    {
        const float denominator = 1e-5f + std;
        parallelFor(pool, 2 * A, [&](int c, int) {
            float *plane = z.data() + size_t(c) * F * T;
            for (size_t i = 0; i < size_t(F) * T; i++) plane[i] = (plane[i] - mean) / denominator;
        });
    }
    stage("stft");
    // Time branch input.
    Tensor xt0 = makeTensor(*work.arena, A, 1, L);
    float meanT = 0, stdT = 1;
    meanStd(mix, size_t(A) * L, work, meanT, stdT);
    {
        const float denominator = 1e-5f + stdT;
        for (size_t i = 0; i < size_t(A) * L; i++) xt0.data()[i] = (mix[i] - meanT) / denominator;
    }
    // Encoders. Fixed capacity: no allocation after the first segment.
    Tensor saved[8], savedT[8];
    int lengthsT[8] = {0};
    int savedCount = 0, savedTCount = 0, lengthCount = 0;
    for (int index = 0; index < config.depth; index++) {
        if (index < int(spec.tencoder.size())) {
            const Tensor &input = index == 0 ? xt0 : savedT[savedTCount - 1];
            lengthsT[lengthCount++] = input.cols;
            savedT[savedTCount] = runTimeEncoder(spec.tencoder[size_t(index)], input, work);
            savedTCount++;
            if (index == 0) xt0.buffer.reset();
            stage("tencoder");
        }
        const Tensor &input = index == 0 ? z : saved[savedCount - 1];
        saved[savedCount] = runFreqEncoder(spec.encoder[size_t(index)], input, work);
        savedCount++;
        if (index == 0) {
            z.buffer.reset();
            if (spec.freqEmb) addFreqEmbedding(spec, saved[0], work);
        }
        stage("encoder");
    }
    // Cross-domain transformer.
    Tensor x, xt;
    {
        const Tensor &bottom = saved[savedCount - 1];
        const Tensor &bottomT = savedT[savedTCount - 1];
        Tensor tokens, tokensT;
        if (config.bottomChannels > 0) {
            Tensor up = runPointwise(spec.upW, spec.upB, bottom, work);
            tokens = frequencyTokens(spec, up, work);
            up.buffer.reset();
            Tensor upT = runPointwise(spec.upTW, spec.upTB, bottomT, work);
            tokensT = timeTokens(spec, upT, work);
        } else {
            tokens = frequencyTokens(spec, bottom, work);
            tokensT = timeTokens(spec, bottomT, work);
        }
        stage("tokens");
        for (size_t index = 0; index < spec.layers.size(); index++) {
            if (!spec.layers[index].cross) {
                runTransformerLayer(spec.layers[index], tokens, nullptr, work);
                runTransformerLayer(spec.layersT[index], tokensT, nullptr, work);
                stage("self-attention layer");
            } else {
                Tensor old = makeTensor(*work.arena, tokens.channels, 1, tokens.cols);
                std::memcpy(old.data(), tokens.data(), old.size() * sizeof(float));
                runTransformerLayer(spec.layers[index], tokens, &tokensT, work);
                runTransformerLayer(spec.layersT[index], tokensT, &old, work);
                stage("cross-attention layer");
            }
        }
        Tensor back = untoken(tokens, bottom.rows, bottom.cols, work);
        tokens.buffer.reset();
        Tensor backT = untoken(tokensT, 1, bottomT.cols, work);
        tokensT.buffer.reset();
        if (config.bottomChannels > 0) {
            x = runPointwise(spec.downW, spec.downB, back, work);
            back.buffer.reset();
            xt = runPointwise(spec.downTW, spec.downTB, backT, work);
        } else {
            x = std::move(back);
            xt = std::move(backT);
        }
        stage("untokens");
    }
    // Decoders.
    const int offset = config.depth - int(spec.tdecoder.size());
    for (int index = 0; index < config.depth; index++) {
        Tensor skip = std::move(saved[--savedCount]);
        Tensor next = runFreqDecoder(spec.decoder[size_t(index)], x, skip, work);
        skip.buffer.reset();
        x = std::move(next);
        stage("decoder");
        if (index >= offset) {
            Tensor skipT = std::move(savedT[--savedTCount]);
            const int length = lengthsT[--lengthCount];
            Tensor nextT = runTimeDecoder(spec.tdecoder[size_t(index - offset)], xt, skipT, length, work);
            skipT.buffer.reset();
            xt = std::move(nextT);
            stage("tdecoder");
        }
    }
    // Output: undo the spectrogram normalisation, inverse STFT per source and channel, add the time branch.
    parallelFor(pool, x.channels, [&](int c, int) {
        float *plane = x.data() + size_t(c) * F * T;
        for (size_t i = 0; i < size_t(F) * T; i++) plane[i] = plane[i] * std + mean;
    });
    {
        const size_t doubles = inverseSpectrogramWork(fft.size(), L);
        Scratch scratch(work, 2 * doubles + 8);
        parallelFor(pool, sources * A, [&](int index, int worker) {
            const float *re = x.data() + size_t(2 * index) * F * T, *im = x.data() + size_t(2 * index + 1) * F * T;
            float *target = out + size_t(index) * L;
            inverseSpectrogram(fft, window.data(), re, im, T, L, target, reinterpret_cast<double *>(scratch.at(worker)));
            const float *time = xt.data() + size_t(index) * L;
            for (int n = 0; n < L; n++) target[n] = time[n] * stdT + meanT + target[n];
        });
    }
    stage("istft");
}

}  // namespace lgstems
