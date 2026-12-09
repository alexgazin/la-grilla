// 61 · HTDemucs configuration and weight binding (group S, architect A1.5): the header JSON is checked
// against what the port implements, and every tensor of the model is looked up by its PyTorch name with
// the shape demucs' constructor gives it.
#include "HTDemucs.hpp"
#include <cmath>
#include <map>
#include <set>

namespace lgstems {

namespace {

bool reject(std::string *error, const std::string &reason) {
    if (error) *error = reason;
    return false;
}

struct Fields {
    explicit Fields(const std::map<std::string, JSONValue> &source) : values(source) {}
    const std::map<std::string, JSONValue> &values;
    bool ok = true;
    std::string missing;
    double number(const char *key) {
        const auto found = values.find(key);
        if (found == values.end() || found->second.kind != JSONValue::Number) { ok = false; missing = key; return 0; }
        return found->second.number;
    }
    int integer(const char *key) {
        const double value = number(key);
        if (value != std::floor(value) || std::fabs(value) > 1e9) { ok = false; missing = key; }
        return int(value);
    }
    bool flag(const char *key) {
        const auto found = values.find(key);
        if (found == values.end() || found->second.kind != JSONValue::Bool) { ok = false; missing = key; return false; }
        return found->second.flag;
    }
};

}  // namespace

bool Config::parse(const std::string &json, std::string *error) {
    std::map<std::string, JSONValue> values;
    if (!parseFlatJSON(json, values)) return reject(error, "config is not valid JSON");
    Fields f(values);
    const auto found = values.find("sources");
    if (found == values.end() || found->second.kind != JSONValue::Strings) return reject(error, "config: sources");
    sources = found->second.items;
    audioChannels = f.integer("audio_channels");
    samplerate = f.integer("samplerate");
    segmentFrames = f.integer("segment_frames");
    nfft = f.integer("nfft");
    depth = f.integer("depth");
    channels = f.integer("channels");
    growth = f.integer("growth");
    kernelSize = f.integer("kernel_size");
    stride = f.integer("stride");
    context = f.integer("context");
    contextEnc = f.integer("context_enc");
    normStarts = f.integer("norm_starts");
    freqEmb = f.number("freq_emb");
    embScale = f.number("emb_scale");
    dconvMode = f.integer("dconv_mode");
    dconvDepth = f.integer("dconv_depth");
    dconvComp = f.integer("dconv_comp");
    bottomChannels = f.integer("bottom_channels");
    tLayers = f.integer("t_layers");
    tHeads = f.integer("t_heads");
    tHiddenScale = f.number("t_hidden_scale");
    tMaxPeriod = f.number("t_max_period");
    tWeightPosEmbed = f.number("t_weight_pos_embed");
    tNormOut = f.flag("t_norm_out");
    tLayerScale = f.flag("t_layer_scale");
    tGelu = f.flag("t_gelu");
    tCrossFirst = f.flag("t_cross_first");
    const bool cac = f.flag("cac"), rewrite = f.flag("rewrite");
    parameters = int64_t(f.number("parameters"));
    if (!f.ok) return reject(error, "config: missing or bad " + f.missing);
    const auto emb = values.find("t_emb");
    if (emb == values.end() || emb->second.kind != JSONValue::String || emb->second.text != "sin") return reject(error, "config: t_emb");
    if (sources.empty() || sources.size() > 8) return reject(error, "config: sources");
    if (audioChannels != 2 || !cac || !rewrite) return reject(error, "config: needs stereo, complex-as-channels and rewrite");
    if (samplerate <= 0 || segmentFrames < 4096 || segmentFrames > 4000000) return reject(error, "config: rate or segment");
    if (nfft < 64 || nfft > 16384 || (nfft & (nfft - 1)) != 0) return reject(error, "config: nfft");
    if (depth < 1 || depth > 8 || channels < 1 || growth < 1 || kernelSize < 4 || stride < 2 || kernelSize % 4 != 0)
        return reject(error, "config: structure");
    if (contextEnc != 0 || context < 0 || context > 3) return reject(error, "config: context");
    if (normStarts < depth) return reject(error, "config: group norm in the encoder is not supported");
    if (dconvMode < 0 || dconvMode > 3 || dconvDepth < 0 || dconvDepth > 4 || dconvComp < 1) return reject(error, "config: dconv");
    if (bottomChannels < 0 || tLayers < 0 || tLayers > 16 || tHeads < 1 || tHiddenScale <= 0 || tMaxPeriod <= 1)
        return reject(error, "config: transformer");
    // Every level must stay a frequency level (no "empty" merge layer).
    int freqs = nfft / 2;
    for (int index = 0; index < depth; index++) {
        if (freqs <= kernelSize) return reject(error, "config: depth reaches the merge layer");
        freqs /= stride;
    }
    const int width = bottomChannels > 0 ? bottomChannels : channels * int(std::pow(growth, depth - 1));
    if (tLayers > 0 && (width % tHeads != 0 || width % 4 != 0)) return reject(error, "config: transformer width");
    return true;
}

bool Spec::bind(const LGDMFile &file, std::string *error, bool partial) {
    if (file.architecture() != "htdemucs") return reject(error, "architecture is not htdemucs");
    if (!config.parse(file.config(), error)) return false;
    const Config &c = config;
    std::set<std::string> used;
    std::string bad;
    auto get = [&](const std::string &name, std::initializer_list<int64_t> shape, TensorRef &out) {
        const TensorRef *ref = file.find(name);
        if (!ref) {
            if (!partial && bad.empty()) bad = "missing " + name;
            return;
        }
        if (!ref->hasShape(shape)) {
            if (bad.empty()) bad = "shape of " + name;
            return;
        }
        out = *ref;
        used.insert(name);
    };
    auto dconv = [&](const std::string &prefix, int channels, std::vector<DConvLayer> &layers) {
        const int hidden = channels / c.dconvComp;
        layers.resize(size_t(c.dconvDepth));
        for (int d = 0; d < c.dconvDepth; d++) {
            const std::string p = prefix + ".dconv.layers." + std::to_string(d) + ".";
            DConvLayer &layer = layers[size_t(d)];
            layer.dilation = 1 << d;
            get(p + "0.weight", {hidden, channels, 3}, layer.conv1W);
            get(p + "0.bias", {hidden}, layer.conv1B);
            get(p + "1.weight", {hidden}, layer.norm1W);
            get(p + "1.bias", {hidden}, layer.norm1B);
            get(p + "3.weight", {2 * channels, hidden, 1}, layer.conv2W);
            get(p + "3.bias", {2 * channels}, layer.conv2B);
            get(p + "4.weight", {2 * channels}, layer.norm2W);
            get(p + "4.bias", {2 * channels}, layer.norm2B);
            get(p + "6.scale", {channels}, layer.scale);
        }
        if (hidden < 1) bad = "dconv width";
    };
    const int K = c.kernelSize, S = c.stride, sources = int(c.sources.size()), A = c.audioChannels;
    encoder.assign(size_t(c.depth), EncoderLayer());
    tencoder.assign(size_t(c.depth), EncoderLayer());
    decoder.assign(size_t(c.depth), DecoderLayer());
    tdecoder.assign(size_t(c.depth), DecoderLayer());
    int growthPower = 1;
    for (int index = 0; index < c.depth; index++) {
        const int chout = c.channels * growthPower;
        const int chinZ = index == 0 ? 2 * A : chout / c.growth;
        const int chin = index == 0 ? A : chout / c.growth;
        // Encoders.
        EncoderLayer &enc = encoder[size_t(index)];
        enc.freq = true;
        enc.chin = chinZ; enc.chout = chout; enc.kernel = K; enc.stride = S; enc.pad = K / 4; enc.rewriteKernel = 1;
        const std::string e = "encoder." + std::to_string(index);
        get(e + ".conv.weight", {chout, chinZ, K, 1}, enc.convW);
        get(e + ".conv.bias", {chout}, enc.convB);
        get(e + ".rewrite.weight", {2 * chout, chout, 1, 1}, enc.rewriteW);
        get(e + ".rewrite.bias", {2 * chout}, enc.rewriteB);
        if (c.dconvMode & 1) dconv(e, chout, enc.dconv);
        EncoderLayer &tenc = tencoder[size_t(index)];
        tenc.freq = false;
        tenc.chin = chin; tenc.chout = chout; tenc.kernel = K; tenc.stride = S; tenc.pad = K / 4; tenc.rewriteKernel = 1;
        const std::string t = "tencoder." + std::to_string(index);
        get(t + ".conv.weight", {chout, chin, K}, tenc.convW);
        get(t + ".conv.bias", {chout}, tenc.convB);
        get(t + ".rewrite.weight", {2 * chout, chout, 1}, tenc.rewriteW);
        get(t + ".rewrite.bias", {2 * chout}, tenc.rewriteB);
        if (c.dconvMode & 1) dconv(t, chout, tenc.dconv);
        // Decoders: execution position depth − 1 − index mirrors encoder `index`.
        const int position = c.depth - 1 - index;
        const int RK = 1 + 2 * c.context;
        DecoderLayer &dec = decoder[size_t(position)];
        dec.freq = true; dec.last = index == 0;
        dec.chin = chout; dec.chout = index == 0 ? sources * A * 2 : chinZ;
        dec.kernel = K; dec.stride = S; dec.pad = K / 4; dec.rewriteKernel = RK;
        const std::string d = "decoder." + std::to_string(position);
        get(d + ".conv_tr.weight", {dec.chin, dec.chout, K, 1}, dec.convTrW);
        get(d + ".conv_tr.bias", {dec.chout}, dec.convTrB);
        get(d + ".rewrite.weight", {2 * dec.chin, dec.chin, RK, RK}, dec.rewriteW);
        get(d + ".rewrite.bias", {2 * dec.chin}, dec.rewriteB);
        if (c.dconvMode & 2) dconv(d, dec.chin, dec.dconv);
        DecoderLayer &tdec = tdecoder[size_t(position)];
        tdec.freq = false; tdec.last = index == 0;
        tdec.chin = chout; tdec.chout = index == 0 ? sources * A : chin;
        tdec.kernel = K; tdec.stride = S; tdec.pad = K / 4; tdec.rewriteKernel = RK;
        const std::string td = "tdecoder." + std::to_string(position);
        get(td + ".conv_tr.weight", {tdec.chin, tdec.chout, K}, tdec.convTrW);
        get(td + ".conv_tr.bias", {tdec.chout}, tdec.convTrB);
        get(td + ".rewrite.weight", {2 * tdec.chin, tdec.chin, RK}, tdec.rewriteW);
        get(td + ".rewrite.bias", {2 * tdec.chin}, tdec.rewriteB);
        if (c.dconvMode & 2) dconv(td, tdec.chin, tdec.dconv);
        growthPower *= c.growth;
    }
    if (c.freqEmb > 0) get("freq_emb.embedding.weight", {c.nfft / 2 / S, c.channels}, freqEmb);
    const int top = c.channels * (growthPower / c.growth);
    transformerChannels = c.bottomChannels > 0 ? c.bottomChannels : top;
    const int D = transformerChannels;
    if (c.bottomChannels > 0) {
        get("channel_upsampler.weight", {D, top, 1}, upW);
        get("channel_upsampler.bias", {D}, upB);
        get("channel_downsampler.weight", {top, D, 1}, downW);
        get("channel_downsampler.bias", {top}, downB);
        get("channel_upsampler_t.weight", {D, top, 1}, upTW);
        get("channel_upsampler_t.bias", {D}, upTB);
        get("channel_downsampler_t.weight", {top, D, 1}, downTW);
        get("channel_downsampler_t.bias", {top}, downTB);
    }
    layers.clear();
    layersT.clear();
    if (c.tLayers > 0) {
        get("crosstransformer.norm_in.weight", {D}, normInW);
        get("crosstransformer.norm_in.bias", {D}, normInB);
        get("crosstransformer.norm_in_t.weight", {D}, normInTW);
        get("crosstransformer.norm_in_t.bias", {D}, normInTB);
        const int hidden = int(D * c.tHiddenScale);
        const int classic = c.tCrossFirst ? 1 : 0;
        for (int branch = 0; branch < 2; branch++) {
            std::vector<TransformerLayer> &list = branch == 0 ? layers : layersT;
            list.assign(size_t(c.tLayers), TransformerLayer());
            for (int index = 0; index < c.tLayers; index++) {
                TransformerLayer &layer = list[size_t(index)];
                layer.cross = index % 2 != classic;
                layer.normOut = c.tNormOut;
                layer.layerScale = c.tLayerScale;
                layer.gelu = c.tGelu;
                layer.heads = c.tHeads;
                const std::string p = std::string("crosstransformer.") + (branch == 0 ? "layers." : "layers_t.") + std::to_string(index) + ".";
                const std::string a = p + (layer.cross ? "cross_attn." : "self_attn.");
                get(a + "in_proj_weight", {3 * D, D}, layer.inW);
                get(a + "in_proj_bias", {3 * D}, layer.inB);
                get(a + "out_proj.weight", {D, D}, layer.outW);
                get(a + "out_proj.bias", {D}, layer.outB);
                get(p + "linear1.weight", {hidden, D}, layer.linear1W);
                get(p + "linear1.bias", {hidden}, layer.linear1B);
                get(p + "linear2.weight", {D, hidden}, layer.linear2W);
                get(p + "linear2.bias", {D}, layer.linear2B);
                get(p + "norm1.weight", {D}, layer.norm1W);
                get(p + "norm1.bias", {D}, layer.norm1B);
                get(p + "norm2.weight", {D}, layer.norm2W);
                get(p + "norm2.bias", {D}, layer.norm2B);
                if (layer.cross) {
                    get(p + "norm3.weight", {D}, layer.norm3W);
                    get(p + "norm3.bias", {D}, layer.norm3B);
                }
                if (c.tNormOut) {
                    get(p + "norm_out.weight", {D}, layer.normOutW);
                    get(p + "norm_out.bias", {D}, layer.normOutB);
                }
                if (c.tLayerScale) {
                    get(p + "gamma_1.scale", {D}, layer.gamma1);
                    get(p + "gamma_2.scale", {D}, layer.gamma2);
                }
            }
        }
    }
    if (!bad.empty()) return reject(error, bad);
    if (!partial && used.size() != file.tensorCount()) return reject(error, "unexpected tensors in the file");
    if (!partial) {
        int64_t total = 0;
        for (size_t i = 0; i < file.tensorCount(); i++) total += file.find(file.name(i))->count;
        if (total != c.parameters) return reject(error, "parameter count does not match the config");
    }
    return true;
}

}  // namespace lgstems
