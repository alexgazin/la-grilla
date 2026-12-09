#pragma once
// 60 · The tempo delay the audio lanes' post-fader sends feed (lg_send_delay, group K): a dotted eighth or
// a quarter note at the song's tempo, feedback 0...0.7 through a one-pole high cut, returned to the
// master ahead of the master FX. The line (2 s) is allocated with the kernel; the audio thread never
// allocates. Until a lane sends, it is never touched, so the output stays bit-identical.
#include <algorithm>
#include <cmath>
#include <vector>

namespace grilla {

class SendDelay {
public:
    explicit SendDelay(double rate) : sr(rate), size(int(std::ceil(rate * 2)) + 2), line(size_t(size), 0.f) { idle = size; }
    // Audio thread: settings published by lg_send_delay (division 0 dotted eighth, 1 quarter).
    void configure(int division, float feedbackValue, float highCutHz) {
        beats = division == 1 ? 1.0 : 0.75;
        feedback = std::clamp(feedbackValue, 0.f, 0.7f);
        coefficient = float(1 - std::exp(-2 * 3.14159265358979323846 * std::clamp(double(highCutHz), 200.0, sr * 0.45) / sr));
    }
    // Forgets the repeats without clearing the line (the counters make old contents unreadable).
    void reset() { write = 0; available = 0; low = 0; idle = size; }
    // True while there is input or the repeats still sound.
    bool active(float input) const { return input != 0.f || idle < size; }
    void process(float input, double bpm, float &left, float &right) {
        const int frames = std::clamp(int(std::lround(beats * 60 / std::max(1.0, bpm) * sr)), 1, size - 1);
        const int read = (write + size - frames) % size;
        const float echo = available >= frames ? line[size_t(read)] : 0.f;
        low += coefficient * (echo - low);
        line[size_t(write)] = input + low * feedback;
        write = (write + 1) % size; available = std::min(size, available + 1);
        left += low; right += low;
        if (input != 0.f || std::abs(low) > 1e-7f) idle = 0; else if (idle < size) idle++;
    }
private:
    double sr, beats = 0.75;
    int size, write = 0, available = 0, idle = 0;
    float feedback = 0.35f, coefficient = 1, low = 0;
    std::vector<float> line;
};

}  // namespace grilla
