// 59 · Basic Pitch C++ port (group E). See BasicPitch.cpp for the licence and NOTICE.
#pragma once
#include "GrillaVoice.h"
#include "VoiceDSP.hpp"
#include <cstdint>
#include <vector>

namespace lgvoice {

class BasicPitch {
public:
    static bool available();
    bool init(double inputRate, int maxSeconds, bool keepContour);
    void push(const float *mono, int frames);
    void finish();
    int frameCount() const;
    int posteriorgram(int which, float *out, int capacityFrames) const;
    int notes(LGVoiceNote *out, int capacity);
    // Test hook: the CQT + harmonic stacking (172 × 264 × 8) and the first conv layer outputs
    // (contour branch, 172 × 264 × 8, after BN + ReLU) of one 43 844-sample window.
    static bool firstLayers(const float *window, std::vector<float> &stacked, std::vector<float> &conv1);

private:
    struct Impl;
    Impl *impl = nullptr;
public:
    BasicPitch() = default;
    BasicPitch(const BasicPitch &) = delete;
    BasicPitch &operator=(const BasicPitch &) = delete;
    ~BasicPitch();
};

}  // namespace lgvoice
