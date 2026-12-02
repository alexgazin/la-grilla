// 60 · Step-0 checks: group K replaces this file with the real test (8 lanes and 1,024 clips; a zero
// strip through lg_audio_submit2 equals lg_audio_submit byte for byte; per-clip pan, stereo balance,
// equal-power crossfade; room and delay sends only when > 0).
// Step 0 checks the shim: a layout with every 60 field zero renders byte for byte like
// lg_audio_submit, the raised limits accept 8 lanes and 1,024 clips, and any 60 field is refused
// until group K lands.
#include "GrillaKernel.h"
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>

static std::vector<float> render(bool second, const std::vector<float> &take) {
    LGKernel *k = lg_create(48000);
    const LGNote none[1] = {};
    assert(lg_submit(k, none, 0, 120, 0, 15360, 0, 1));
    LGAudioBuffer *buffer = lg_audio_create(take.data(), int32_t(take.size()), 48000);
    if (second) {
        LGAudioClip2 clips[2] = {};
        clips[0].lane = 0; clips[0].startTick = 960; clips[0].endTick = 960 + 3840; clips[0].offsetSeconds = 0.01; clips[0].gainDB = -3; clips[0].fadeInSeconds = 0.05;
        clips[1].lane = 1; clips[1].startTick = 2000; clips[1].endTick = 6000; clips[1].fadeOutSeconds = 0.2;
        LGAudioLane lanes[2] = {};
        lanes[0].gainDB = -2; lanes[0].pan = -0.4f; lanes[0].audible = 1;
        lanes[1].gainDB = 1; lanes[1].pan = 0.7f; lanes[1].audible = 1; lanes[1].compRatio = 1;   // ratio <= 1 is off
        LGAudioBuffer *buffers[2] = {buffer, buffer};
        assert(lg_audio_submit2(k, clips, buffers, nullptr, 2, lanes, 2) == 1);
    } else {
        LGAudioClip clips[2] = {{0, 960, 960 + 3840, 0.01, -3, 0.05f, 0}, {1, 2000, 6000, 0, 0, 0, 0.2f}};
        LGTrackMix lanes[2] = {{-2, -0.4f, 1}, {1, 0.7f, 1}};
        LGAudioBuffer *buffers[2] = {buffer, buffer};
        assert(lg_audio_submit(k, clips, buffers, 2, lanes, 2) == 1);
    }
    lg_audio_release(buffer);
    lg_seek(k, 0); lg_play(k, 1);
    std::vector<float> out, l(256), r(256);
    for (int done = 0; done < 48000 * 3; done += 256) { lg_render(k, l.data(), r.data(), 256); out.insert(out.end(), l.begin(), l.end()); out.insert(out.end(), r.begin(), r.end()); }
    lg_destroy(k);
    return out;
}

int main() {
    std::vector<float> take(48000 * 3);
    for (size_t i = 0; i < take.size(); i++) take[i] = float(std::sin(double(i) * 0.031) * 0.4);
    const auto a = render(false, take), b = render(true, take);
    assert(a.size() == b.size() && std::memcmp(a.data(), b.data(), a.size() * sizeof(float)) == 0);
    float peak = 0; for (float v : a) peak = std::fmax(peak, std::fabs(v));
    assert(peak > 0.05f);

    // The raised limits: 8 lanes and 1,024 clips are accepted by both entry points; 9 and 1,025 are not.
    LGKernel *k = lg_create(48000);
    LGAudioBuffer *buffer = lg_audio_create(take.data(), int32_t(take.size()), 48000);
    std::vector<LGAudioClip> clips(1025, LGAudioClip{0, 0, 100, 0, 0, 0, 0});
    std::vector<LGAudioBuffer *> buffers(1025, buffer);
    std::vector<LGTrackMix> mixes(9, LGTrackMix{0, 0, 1});
    for (int i = 0; i < 1024; i++) clips[size_t(i)].lane = i % 8;
    assert(lg_audio_submit(k, clips.data(), buffers.data(), 1024, mixes.data(), 8) == 1);
    assert(lg_audio_submit(k, clips.data(), buffers.data(), 1025, mixes.data(), 8) == 0 && lg_audio_submit(k, clips.data(), buffers.data(), 10, mixes.data(), 9) == 0);
    std::vector<LGAudioClip2> clips2(1024);
    for (int i = 0; i < 1024; i++) { clips2[size_t(i)].lane = i % 8; clips2[size_t(i)].endTick = 100; }
    std::vector<LGAudioLane> lanes(8);
    for (auto &lane : lanes) lane.audible = 1;
    assert(lg_audio_submit2(k, clips2.data(), buffers.data(), nullptr, 1024, lanes.data(), 8) == 1);
    // Any 60 field is refused for now: a strip, a send, stereo, a clip pan, an equal-power fade, ADT, a take file.
    lanes[3].sendRoom = 0.1f; assert(lg_audio_submit2(k, clips2.data(), buffers.data(), nullptr, 8, lanes.data(), 8) == 0); lanes[3].sendRoom = 0;
    lanes[2].eq[1].kind = 1; assert(lg_audio_submit2(k, clips2.data(), buffers.data(), nullptr, 8, lanes.data(), 8) == 0); lanes[2].eq[1].kind = 0;
    lanes[0].stereo = 1; assert(lg_audio_submit2(k, clips2.data(), buffers.data(), nullptr, 8, lanes.data(), 8) == 0); lanes[0].stereo = 0;
    clips2[4].pan = 0.5f; assert(lg_audio_submit2(k, clips2.data(), buffers.data(), nullptr, 8, lanes.data(), 8) == 0); clips2[4].pan = 0;
    clips2[5].fadeShape = 1; assert(lg_audio_submit2(k, clips2.data(), buffers.data(), nullptr, 8, lanes.data(), 8) == 0); clips2[5].fadeShape = 0;
    clips2[6].adtCents = 10; assert(lg_audio_submit2(k, clips2.data(), buffers.data(), nullptr, 8, lanes.data(), 8) == 0); clips2[6].adtCents = 0;
    LGTakeFile *const files[1] = {reinterpret_cast<LGTakeFile *>(buffer)};
    assert(lg_audio_submit2(k, clips2.data(), buffers.data(), files, 1, lanes.data(), 1) == 0);
    LGLaneMeter meter{1, 1, 1, 1}; assert(lg_audio_lane_meter(k, 0, &meter) == 0 && meter.peakL == 0 && meter.compGainDB == 0);
    assert(lg_send_delay(k, 0, 0.3f, 6000) == 0);
    lg_audio_release(buffer);
    lg_destroy(k);
    std::printf("audio_lanes: step-0 checks (a zero strip through lg_audio_submit2 = lg_audio_submit byte for byte; 8 lanes and 1,024 clips accepted; 60 fields refused) until group K lands\n");
}
