// 61 · Working-set estimate of one segment (group S, architect A1.4): walks forwardSegment's buffers in order
// (activations, skips, widened layer weights, per-worker tiles) and returns the peak of what is live at once.
// The tile sizes mirror HTDemucs.cpp; stems_memory_test keeps the two within 10 % of each other.
#include "HTDemucs.hpp"
#include <algorithm>

namespace lgstems {

namespace {

const int kTileCols = 1024, kTokenRows = 128;

double a16(double floats) { return double((size_t(floats) + 15) & ~size_t(15)); }

struct Tracker {
    double live = 0, peak = 0;
    void add(double floats) { live += a16(floats); peak = std::max(peak, live); }
    void sub(double floats) { live -= a16(floats); }
    void at(double extra) { peak = std::max(peak, live + extra); }
};

double sizes(std::initializer_list<const TensorRef *> refs) {
    double total = 0;
    for (const TensorRef *ref : refs) total += *ref ? a16(double(ref->count)) : 0;
    return std::max(total, 16.0);
}

double dconvSizes(const std::vector<DConvLayer> &layers) {
    double total = 0;
    for (const auto &l : layers)
        for (const TensorRef *ref : {&l.conv1W, &l.conv1B, &l.norm1W, &l.norm1B, &l.conv2W, &l.conv2B, &l.norm2W, &l.norm2B, &l.scale})
            total += *ref ? a16(double(ref->count)) : 0;
    return total;
}

int hidden(const std::vector<DConvLayer> &layers) { return layers.empty() ? 0 : int(layers[0].conv1W.shape[0]); }

double dconvRows(int channels, int width, double n) { return a16(channels * 3.0 * n) + a16(width * n) + a16(2.0 * channels * n); }

// dconvTime's own buffers beyond the live tensors.
double dconvTime(int channels, int width, int T, int threads) {
    const double tiles = (T + kTileCols - 1) / kTileCols;
    const double scratch = threads * a16(a16(channels * 3.0 * kTileCols) + a16(2.0 * channels * kTileCols) + double(gemmScratchFloats()));
    return a16(double(width) * T) + a16(tiles * 4) + scratch;
}

}  // namespace

int64_t estimatePeakBytes(const Spec &spec, int threads, int attentionRows) {
    const Config &c = spec.config;
    const double gemm = double(gemmScratchFloats());
    const int A = c.audioChannels, F = spec.bins(), T = spec.frames(), L = c.segmentFrames, S = int(c.sources.size());
    Tracker t;
    // Spectrogram and the time input.
    t.add(2.0 * A * F * T);
    t.at(threads * a16(2.0 * (3.0 * c.nfft + 8)));
    t.add(double(A) * L);
    std::vector<double> saved, savedT;
    std::vector<int> lengthsT;
    int fin = F, tin = L;
    for (int i = 0; i < c.depth; i++) {
        // Time encoder.
        {
            const EncoderLayer &e = spec.tencoder[size_t(i)];
            const int padded = (tin + e.stride - 1) / e.stride * e.stride;
            const int tout = (padded + 2 * e.pad - e.kernel) / e.stride + 1;
            const double out = double(e.chout) * tout;
            lengthsT.push_back(tin);
            t.add(out);
            const double weights = sizes({&e.convW, &e.convB, &e.rewriteW, &e.rewriteB}) + dconvSizes(e.dconv);
            const double scratch = threads * a16(a16(double(e.chin) * e.kernel * kTileCols) + a16(2.0 * e.chout * kTileCols) + gemm);
            t.at(weights + scratch + (e.dconv.empty() ? 0 : dconvTime(e.chout, hidden(e.dconv), tout, threads)));
            savedT.push_back(out);
            if (i == 0) t.sub(double(A) * L);
            tin = tout;
        }
        // Frequency encoder.
        {
            const EncoderLayer &e = spec.encoder[size_t(i)];
            const int fout = (fin + 2 * e.pad - e.kernel) / e.stride + 1;
            const double out = double(e.chout) * fout * T;
            t.add(out);
            const int rows = std::max(1, std::min(std::max(1, 1536 / T), fout / 8));
            const double cols = double(rows) * T;
            const double tile = a16(double(e.chin) * e.kernel * cols) + a16(e.chout * cols) + a16(2.0 * e.chout * cols) +
                                (e.dconv.empty() ? 0 : dconvRows(e.chout, hidden(e.dconv), cols)) + gemm;
            t.at(sizes({&e.convW, &e.convB, &e.rewriteW, &e.rewriteB}) + dconvSizes(e.dconv) + threads * a16(tile));
            saved.push_back(out);
            if (i == 0) t.sub(2.0 * A * F * T);
            fin = fout;
        }
    }
    // Transformer.
    const int D = spec.transformerChannels, top = spec.encoder.back().chout;
    const double N1 = double(fin) * T, N2 = double(tin);
    auto pointwise = [&](double co, double ci, double n) { t.add(co * n); t.at(a16(co * ci) + a16(co) + threads * a16(gemm)); };
    if (c.bottomChannels > 0) {
        pointwise(D, top, N1);
        t.add(N1 * D);
        t.sub(double(D) * N1);
        pointwise(D, top, N2);
        t.add(N2 * D);
        t.sub(double(D) * N2);
    } else {
        t.add(N1 * D);
        t.add(N2 * D);
    }
    const int R = std::max(16, std::min(4096, attentionRows));
    for (size_t index = 0; index < spec.layers.size(); index++) {
        const TransformerLayer &layer = spec.layers[index];
        const int H = int(layer.linear1W.shape[0]);
        const double weights = sizes({&layer.inW, &layer.inB, &layer.outW, &layer.outB, &layer.linear1W, &layer.linear1B, &layer.linear2W,
                                      &layer.linear2B, &layer.norm1W, &layer.norm1B, &layer.norm2W, &layer.norm2B, &layer.norm3W,
                                      &layer.norm3B, &layer.normOutW, &layer.normOutB, &layer.gamma1, &layer.gamma2});
        if (layer.cross) t.add(N1 * D);  // the frequency tokens before the layer, for the time branch
        for (int branch = 0; branch < 2; branch++) {
            const double N = branch == 0 ? N1 : N2, M = layer.cross ? (branch == 0 ? N2 : N1) : N;
            const double q = a16(N * (layer.cross ? D : 3.0 * D)), kv = layer.cross ? a16(M * 2.0 * D) : 0, o = a16(N * D);
            t.at(weights + q + kv + threads * a16(a16(kTokenRows * double(D)) + gemm));
            t.at(weights + q + kv + o + threads * a16(a16(double(R) * M) + a16(R) + gemm));
            t.at(weights + o + threads * a16(a16(kTokenRows * double(D)) + gemm));
            t.at(weights + threads * a16(2 * a16(kTokenRows * double(D)) + a16(kTokenRows * double(H)) + gemm));
        }
        if (layer.cross) t.sub(N1 * D);
    }
    t.add(double(D) * N1);
    t.sub(N1 * D);
    t.add(double(D) * N2);
    t.sub(N2 * D);
    if (c.bottomChannels > 0) {
        pointwise(top, D, N1);
        t.sub(double(D) * N1);
        pointwise(top, D, N2);
        t.sub(double(D) * N2);
    }
    double x = double(top) * N1, xt = double(top) * N2;
    // Decoders.
    const int offset = c.depth - int(spec.tdecoder.size());
    int rows = fin;
    for (int j = 0; j < c.depth; j++) {
        const DecoderLayer &d = spec.decoder[size_t(j)];
        const int fout = (rows - 1) * d.stride + d.kernel - 2 * d.pad;
        const double out = double(d.chout) * fout * T;
        t.add(out);
        const int tileRows = std::max(1, std::min(std::max(1, 1536 / T), rows / 8));
        const double cols = double(tileRows) * T;
        const double tile = a16(double(d.chin) * d.rewriteKernel * d.rewriteKernel * cols) + a16(2.0 * d.chin * cols) + a16(d.chin * cols) +
                            std::max(a16(double(d.chout) * d.kernel * cols), d.dconv.empty() ? 0.0 : dconvRows(d.chin, hidden(d.dconv), cols)) + gemm;
        t.at(sizes({&d.convTrW, &d.convTrB, &d.rewriteW, &d.rewriteB}) + dconvSizes(d.dconv) + threads * a16(tile));
        t.sub(saved.back());
        saved.pop_back();
        t.sub(x);
        x = out;
        rows = fout;
        if (j >= offset) {
            const DecoderLayer &e = spec.tdecoder[size_t(j - offset)];
            const int length = lengthsT.back();
            lengthsT.pop_back();
            const int tinD = int(xt / e.chin);
            const double weights = sizes({&e.convTrW, &e.convTrB, &e.rewriteW, &e.rewriteB}) + dconvSizes(e.dconv);
            const double y = double(e.chin) * tinD;
            t.add(y);
            t.at(weights + threads * a16(a16(double(e.chin) * e.rewriteKernel * kTileCols) + a16(2.0 * e.chin * kTileCols) + gemm));
            if (!e.dconv.empty()) t.at(weights + dconvTime(e.chin, hidden(e.dconv), tinD, threads));
            const double outT = double(e.chout) * length;
            t.add(outT);
            t.at(weights + threads * a16(a16(double(e.chout) * e.kernel * kTileCols) + gemm));
            t.sub(y);
            t.sub(savedT.back());
            savedT.pop_back();
            t.sub(xt);
            xt = outT;
        }
    }
    (void)S;
    t.at(threads * a16(2.0 * double(inverseSpectrogramWork(c.nfft, L)) + 8));
    return int64_t(t.peak * sizeof(float));
}

}  // namespace lgstems
