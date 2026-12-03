#ifndef GRILLA_STEMS_HTDEMUCS_HPP
#define GRILLA_STEMS_HTDEMUCS_HPP
// 61 · HTDemucs v4 forward pass (group S, architect A1.3), equal to demucs 4.0.1 `HTDemucs.forward` in eval
// mode for the configurations the exporter accepts: complex-as-channels, no Wiener filter, no group norm
// in the encoder/decoder layers, no "empty" merge layer, sinusoidal positions, norm-first transformer.
//
// Layouts: frequency tensors are [C][F][T] (T = STFT frames, contiguous), time tensors [C][T]. The
// transformer works on tokens [N][C]. Every layer is split over fixed tiles (frequency rows, column
// blocks, token blocks, attention heads × query blocks): a result never depends on the thread count.
#include "Gemm.hpp"
#include "LGDM.hpp"
#include "STFT.hpp"
#include "Tensor.hpp"
#include <string>
#include <vector>

namespace lgstems {

struct Config {
    std::vector<std::string> sources;
    int audioChannels = 2, samplerate = 44100, segmentFrames = 0, nfft = 4096, depth = 4, channels = 48, growth = 2;
    int kernelSize = 8, stride = 4, context = 1, contextEnc = 0, normStarts = 4, dconvMode = 1, dconvDepth = 2, dconvComp = 8;
    int bottomChannels = 0, tLayers = 5, tHeads = 8;
    double freqEmb = 0.2, embScale = 10, tHiddenScale = 4, tMaxPeriod = 10000, tWeightPosEmbed = 1;
    bool tNormOut = true, tLayerScale = true, tGelu = true, tCrossFirst = false;
    int64_t parameters = 0;
    // Parses and checks the header JSON; false (with a reason) for anything the port does not implement.
    bool parse(const std::string &json, std::string *error);
};

struct DConvLayer { TensorRef conv1W, conv1B, norm1W, norm1B, conv2W, conv2B, norm2W, norm2B, scale; int dilation = 1; };
struct EncoderLayer {
    bool freq = true;
    int chin = 0, chout = 0, kernel = 8, stride = 4, pad = 2, rewriteKernel = 1;
    TensorRef convW, convB, rewriteW, rewriteB;
    std::vector<DConvLayer> dconv;
};
struct DecoderLayer {
    bool freq = true, last = false;
    int chin = 0, chout = 0, kernel = 8, stride = 4, pad = 2, rewriteKernel = 3;
    TensorRef convTrW, convTrB, rewriteW, rewriteB;
    std::vector<DConvLayer> dconv;
};
struct TransformerLayer {
    bool cross = false, normOut = true, layerScale = true, gelu = true;
    int heads = 8;
    TensorRef inW, inB, outW, outB, linear1W, linear1B, linear2W, linear2B;
    TensorRef norm1W, norm1B, norm2W, norm2B, norm3W, norm3B, normOutW, normOutB, gamma1, gamma2;
};

// The model bound to an .lgdm file: every tensor found and its shape checked.
struct Spec {
    Config config;
    std::vector<EncoderLayer> encoder, tencoder;
    std::vector<DecoderLayer> decoder, tdecoder;  // in execution order
    TensorRef freqEmb;
    TensorRef upW, upB, downW, downB, upTW, upTB, downTW, downTB;
    TensorRef normInW, normInB, normInTW, normInTB;
    std::vector<TransformerLayer> layers, layersT;
    int transformerChannels = 0;
    int bins() const { return config.nfft / 2; }
    int frames() const { return (config.segmentFrames + config.nfft / 4 - 1) / (config.nfft / 4); }
    // partial: tensors may be missing (the test subsets); otherwise every tensor of the model must be
    // present with its shape, and nothing else.
    bool bind(const LGDMFile &file, std::string *error, bool partial = false);
};

// What a forward pass runs on.
struct Work {
    Pool *pool = nullptr;
    Arena *arena = nullptr;
    Gemm gemm;
    int attentionRows = 256;
    double flops = 0;  // matrix-product FLOPs of the last forward (statistics)
    // Optional: called after each stage of forwardSegment with its wall time (StemsLab's profile).
    void (*trace)(void *context, const char *stage, double seconds) = nullptr;
    void *traceContext = nullptr;
};

// Activation tensors are arena buffers.
struct Tensor {
    Buffer buffer;
    int channels = 0, rows = 1, cols = 0;  // [channels][rows][cols]; rows = 1 for time tensors
    float *data() const { return buffer.get(); }
    size_t size() const { return size_t(channels) * size_t(rows) * size_t(cols); }
};
Tensor makeTensor(Arena &arena, int channels, int rows, int cols);

// Layers, also used one by one by the parity tests.
Tensor runFreqEncoder(const EncoderLayer &layer, const Tensor &input, Work &work);
Tensor runTimeEncoder(const EncoderLayer &layer, const Tensor &input, Work &work);
// Frequency embedding after the first frequency encoder: x[c][f][t] += scale × (E[f][c] × embScale).
void addFreqEmbedding(const Spec &spec, Tensor &x, Work &work);
Tensor runFreqDecoder(const DecoderLayer &layer, const Tensor &input, const Tensor &skip, Work &work);
Tensor runTimeDecoder(const DecoderLayer &layer, const Tensor &input, const Tensor &skip, int length, Work &work);
// 1×1 convolution (weights co × ci) over a [ci][n] tensor.
Tensor runPointwise(const TensorRef &weight, const TensorRef &bias, const Tensor &input, Work &work);
// One transformer layer on token tensors [n][c] (channels = n, cols = c), in place. `other` is the other
// branch for a cross-attention layer (NULL for self-attention).
void runTransformerLayer(const TransformerLayer &layer, Tensor &tokens, const Tensor *other, Work &work);
// The input norm and positional embeddings: frequency tokens from a [C][F][T] tensor, time tokens from [C][T].
Tensor frequencyTokens(const Spec &spec, const Tensor &x, Work &work);
Tensor timeTokens(const Spec &spec, const Tensor &x, Work &work);

// Peak working memory of one forwardSegment (the arena's live bytes), from the configuration, the worker
// count and the attention block (Memory.cpp).
int64_t estimatePeakBytes(const Spec &spec, int threads, int attentionRows);

// One segment: mix is planar stereo [2][segmentFrames] (already normalised by the job); out receives
// [sources × 2][segmentFrames], the model's output for the segment.
void forwardSegment(const Spec &spec, const FFT &fft, const std::vector<double> &window, const float *mix, float *out, Work &work);

}  // namespace lgstems
#endif
