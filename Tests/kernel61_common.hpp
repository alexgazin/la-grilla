#pragma once
// 61 · Step 0: a small song every build-61 kernel test can render (a chord, a bass line and a beat, looped),
// in 256-frame blocks, so a test can compare one kernel's output with another's sample for sample.
#include "GrillaKernel.h"
#include <algorithm>
#include <cassert>
#include <cstring>
#include <functional>
#include <vector>

namespace kernel61 {

constexpr double Rate = 48000;

inline std::vector<LGNote> song() {
    std::vector<LGNote> notes;
    for (int bar = 0; bar < 4; bar++) {
        const int at = bar * 3840;
        for (int pitch : {60, 64, 67}) notes.push_back({at, 3600, pitch + (bar % 2) * 2, 92, 0, -1, 0});
        notes.push_back({at, 1800, 36 + (bar % 2) * 5, 100, 2, -1, 2});
        for (int beat = 0; beat < 4; beat++) notes.push_back({at + beat * 960, 120, 36, beat % 2 ? 96 : 110, 1, beat % 2 ? 1 : 0, 1});
    }
    std::sort(notes.begin(), notes.end(), [](const LGNote &a, const LGNote &b) { return a.tick < b.tick; });
    return notes;
}

/// Renders `frames` of the song (looped, 120 BPM) with the limiter and the glue on; `setup` runs after the submit,
/// `block` renders one block (default: lg_render_midi without a hub).
inline std::vector<float> render(const std::function<void(LGKernel *)> &setup, int frames = 48000 * 3,
                                 const std::function<void(LGKernel *, float *, float *, int)> &block = nullptr) {
    LGKernel *k = lg_create(Rate);
    assert(k);
    const auto notes = song();
    assert(lg_submit(k, notes.data(), int(notes.size()), 120, 0, 4 * 3840, 1, 1));
    LGTrackDynamics none[3] = {};
    assert(lg_dynamics(k, none, 3, 1, -1.0f));
    assert(lg_glue(k, 1));
    if (setup) setup(k);
    lg_seek(k, 0);
    lg_play(k, 1);
    std::vector<float> out(size_t(frames) * 2), l(256), r(256);
    for (int at = 0; at < frames; at += 256) {
        const int n = std::min(256, frames - at);
        if (block) block(k, l.data(), r.data(), n); else lg_render_midi(k, nullptr, 0, 0, l.data(), r.data(), n);
        for (int i = 0; i < n; i++) { out[size_t(at + i) * 2] = l[size_t(i)]; out[size_t(at + i) * 2 + 1] = r[size_t(i)]; }
    }
    lg_destroy(k);
    return out;
}

inline bool identical(const std::vector<float> &a, const std::vector<float> &b) {
    return a.size() == b.size() && std::memcmp(a.data(), b.data(), a.size() * sizeof(float)) == 0;
}

inline float peak(const std::vector<float> &a) {
    float value = 0;
    for (float x : a) value = std::max(value, x < 0 ? -x : x);
    return value;
}

}
