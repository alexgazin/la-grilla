// 61 · Stems layers with real weights (group S, architect B2 `stems_layers_test`, gate day 3): the first
// frequency and time encoder levels (with the frequency embedding), the last decoder levels and the
// transformer input stage, from the committed real-weight subset (Tests/Fixtures/stems/htdemucs-subset.lgdm),
// against PyTorch layer outputs ≤ 1e-5 relative (max error over max |reference|). Transformer layers 0
// (self-attention) and 1 (cross-attention), whose weights are 6 MB each and so not committed, run from the
// full model when it is cached (GRILLA_STEMS_MODEL or ~/.cache/la-grilla/stems/htdemucs-4s.lgdm), against
// committed goldens; GRILLA_STEMS_REQUIRE=1 makes a missing model a failure. Every layer is run with 1 and 3
// threads, which must agree bit for bit.
#include "HTDemucs.hpp"
#include "stems_test_support.hpp"
#include <cstring>

using namespace lgstems;
using namespace stemstest;

namespace {

Tensor input(Arena &arena, int channels, int rows, int cols, int seed) {
    Tensor t = makeTensor(arena, channels, rows, cols);
    const std::vector<float> values = testTensor(t.size(), seed);
    std::memcpy(t.data(), values.data(), values.size() * sizeof(float));
    return t;
}

struct Runner {
    Pool pool;
    Arena arena{0};
    Work work;
    explicit Runner(int threads) : pool(threads) {
        work.pool = &pool;
        work.arena = &arena;
    }
};

void expect(const char *name, const Tensor &ours, const LGDMFile &goldens, std::vector<float> *keep) {
    const std::vector<float> reference = golden(goldens, name, ours.size());
    if (reference.empty()) return;
    const Difference d = compare(ours.data(), reference.data(), reference.size());
    CHECK(d.relative() <= 1e-5, "%s: relative error %g (max %g)", name, d.relative(), d.maxAbs);
    std::printf("stems_layers: %-9s relative %.2g  (SNR %.0f dB)\n", name, d.relative(), d.snr);
    if (keep) keep->assign(ours.data(), ours.data() + ours.size());
}

void same(const char *name, const Tensor &ours, const std::vector<float> &other) {
    CHECK(other.size() == ours.size() && std::memcmp(other.data(), ours.data(), other.size() * sizeof(float)) == 0,
          "%s differs between 1 and 3 threads", name);
}

// Runs every subset layer; with `previous` filled it checks bit equality with an earlier run instead.
void subsetLayers(const Spec &spec, const LGDMFile &goldens, int threads, std::vector<std::vector<float>> &results, bool compareRuns) {
    Runner r(threads);
    std::vector<Tensor> outputs;
    {
        Tensor x = input(r.arena, 4, 2048, 4, 11);
        Tensor y = runFreqEncoder(spec.encoder[0], x, r.work);
        addFreqEmbedding(spec, y, r.work);
        outputs.push_back(std::move(y));
    }
    {
        Tensor x = input(r.arena, 2, 1, 4096, 12);
        outputs.push_back(runTimeEncoder(spec.tencoder[0], x, r.work));
    }
    {
        Tensor x = input(r.arena, 48, 512, 4, 13), skip = input(r.arena, 48, 512, 4, 14);
        outputs.push_back(runFreqDecoder(spec.decoder[3], x, skip, r.work));
    }
    {
        Tensor x = input(r.arena, 48, 1, 1024, 15), skip = input(r.arena, 48, 1, 1024, 16);
        outputs.push_back(runTimeDecoder(spec.tdecoder[3], x, skip, 4096, r.work));
    }
    {
        Tensor x = input(r.arena, 512, 4, 8, 17);
        outputs.push_back(frequencyTokens(spec, x, r.work));
    }
    {
        Tensor x = input(r.arena, 512, 1, 16, 18);
        outputs.push_back(timeTokens(spec, x, r.work));
    }
    const char *names[] = {"enc0", "tenc0", "dec3", "tdec3", "tokens", "tokens_t"};
    for (size_t i = 0; i < outputs.size(); i++) {
        if (compareRuns) same(names[i], outputs[i], results[i]);
        else {
            results.emplace_back();
            expect(names[i], outputs[i], goldens, &results.back());
        }
    }
}

void transformerLayers(const Spec &spec, const LGDMFile &goldens, int threads, std::vector<std::vector<float>> &results, bool compareRuns) {
    Runner r(threads);
    Tensor a = input(r.arena, 32, 1, 512, 19), b = input(r.arena, 16, 1, 512, 20);
    Tensor a0 = input(r.arena, 32, 1, 512, 19), b0 = input(r.arena, 16, 1, 512, 20);
    runTransformerLayer(spec.layers[0], a0, nullptr, r.work);
    runTransformerLayer(spec.layersT[0], b0, nullptr, r.work);
    Tensor a1 = input(r.arena, 32, 1, 512, 19), b1 = input(r.arena, 16, 1, 512, 20);
    runTransformerLayer(spec.layers[1], a1, &b, r.work);
    runTransformerLayer(spec.layersT[1], b1, &a, r.work);
    const Tensor *outputs[] = {&a0, &b0, &a1, &b1};
    const char *names[] = {"layer0", "layer0_t", "layer1", "layer1_t"};
    for (int i = 0; i < 4; i++) {
        if (compareRuns) same(names[i], *outputs[i], results[size_t(i)]);
        else {
            results.emplace_back();
            expect(names[i], *outputs[i], goldens, &results.back());
        }
    }
}

}  // namespace

int main() {
    std::string error;
    auto goldens = LGDMFile::open((std::string(fixtures()) + "layers-golden.lgdm").c_str(), true, &error);
    CHECK(goldens != nullptr, "layers-golden.lgdm: %s", error.c_str());
    auto subset = LGDMFile::open((std::string(fixtures()) + "htdemucs-subset.lgdm").c_str(), true, &error);
    CHECK(subset != nullptr, "htdemucs-subset.lgdm: %s", error.c_str());
    if (goldens && subset) {
        Spec spec;
        CHECK(spec.bind(*subset, &error, true), "subset bind: %s", error.c_str());
        // The subset is not a whole model: the strict bind refuses it.
        Spec strict;
        CHECK(!strict.bind(*subset, &error, false), "strict bind accepted a subset");
        std::vector<std::vector<float>> results;
        subsetLayers(spec, *goldens, 1, results, false);
        subsetLayers(spec, *goldens, 3, results, true);
    }
    const std::string full = fullModelPath();
    if (full.empty()) {
        std::printf("stems_layers: transformer layers skipped (no cached full model)\n");
        CHECK(!fullModelRequired(), "GRILLA_STEMS_REQUIRE=1 but the full model is not cached");
    } else if (goldens) {
        auto model = LGDMFile::open(full.c_str(), false, &error);
        CHECK(model != nullptr, "%s: %s", full.c_str(), error.c_str());
        Spec spec;
        if (model && spec.bind(*model, &error, false)) {
            std::vector<std::vector<float>> results;
            transformerLayers(spec, *goldens, 1, results, false);
            transformerLayers(spec, *goldens, 3, results, true);
        } else {
            CHECK(false, "full model bind: %s", error.c_str());
        }
    }
    if (failures) { std::printf("stems_layers_test: %d failure(s)\n", failures); return 1; }
    std::printf("stems_layers_test: OK\n");
    return 0;
}
