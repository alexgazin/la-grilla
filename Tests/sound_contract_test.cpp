// 58 · The sound-realism API (lg_track_feel, lg_glue, lg_sample_create_v2), frozen in step 0.
// All-zero feel and glue off must stay bit-identical to never calling them, feel and glue on do
// change the sound, invalid arguments are refused, and a valid LGS2 bank is built and released.
#include "GrillaKernel.h"
#include "GrillaStream.h"
#include "GrillaTake.h"
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <limits>
#include <vector>

namespace {
constexpr double rate=48000;
struct Stereo {std::vector<float> l,r;};

Stereo run(void(*setup)(LGKernel*)){
    auto*k=lg_create(rate);assert(k);
    // A held chord, a bass note with a repeat, and a beat.
    std::vector<LGNote> notes{{0,1920,60,90,0,-1,0},{0,1920,64,90,0,-1,0},{0,1920,67,90,0,-1,0},
                              {0,900,40,100,2,-1,2},{960,900,40,70,2,-1,2},{1920,1920,62,40,0,-1,0}};
    for(int q=0;q<4;q++)notes.push_back({q*960,120,36,110,1,0,1});
    std::sort(notes.begin(),notes.end(),[](const LGNote&a,const LGNote&b){return a.tick<b.tick;});
    std::array<LGProjectTrack,3> tracks{{{{-6,0,1},2,0,0,101},{{-6,0,1},2,1,9,102},{{-6,0,1},2,2,1,103}}};
    assert(lg_submit_project(k,notes.data(),int(notes.size()),120,0,3840,1,1,1,tracks.data(),3,-3,0,0));
    if(setup)setup(k);
    lg_seek(k,0);std::array<float,1> a{},b{};lg_render(k,a.data(),b.data(),1);lg_play(k,1);
    const int frames=int(rate*2.5); // past the loop seam at 2 s
    Stereo out{std::vector<float>(size_t(frames)),std::vector<float>(size_t(frames))};
    for(int pos=0;pos<frames;pos+=256){const int n=std::min(256,frames-pos);lg_render(k,out.l.data()+pos,out.r.data()+pos,n);}
    lg_destroy(k);return out;
}
bool same(const Stereo&x,const Stereo&y){
    return x.l.size()==y.l.size()&&std::memcmp(x.l.data(),y.l.data(),x.l.size()*sizeof(float))==0&&std::memcmp(x.r.data(),y.r.data(),x.r.size()*sizeof(float))==0;
}
bool audible(const Stereo&x){for(float v:x.l)if(std::abs(v)>1e-4f)return true;return false;}
void zeroFeel(LGKernel*k){std::array<LGTrackFeel,3> feel{};assert(lg_track_feel(k,feel.data(),3)==1);}
void clearFeel(LGKernel*k){assert(lg_track_feel(k,nullptr,0)==1);}
void glueOff(LGKernel*k){assert(lg_glue(k,0)==1);}
void glueOnThenOff(LGKernel*k){assert(lg_glue(k,1)==1);assert(lg_glue(k,0)==1);}
}

int main(){
    // Bypass: all-zero feel, a cleared feel and glue off are bit-identical to never calling them.
    const auto base=run(nullptr);
    assert(audible(base));
    assert(same(base,run(zeroFeel)));
    assert(same(base,run(clearFeel)));
    assert(same(base,run(glueOff)));
    assert(same(base,run(glueOnThenOff)));
    assert(!same(base,run([](LGKernel*k){assert(lg_glue(k,1)==1);})));
    assert(!same(base,run([](LGKernel*k){LGTrackFeel f{};f.velocityCurve=1.8f;f.loopReleaseSeconds=0.15f;std::array<LGTrackFeel,3> feel{{f,f,f}};assert(lg_track_feel(k,feel.data(),3)==1);})));

    // Validation.
    auto*k=lg_create(rate);assert(k);
    std::array<LGTrackFeel,8> feel{};
    feel[0].releaseSeconds=0.6f;feel[0].sameNoteFadeMs=40;feel[0].velocityCurve=1.8f;feel[0].velocityTone=0.5f;
    feel[0].pitchCents=5;feel[0].gainDB=1.5f;feel[0].toneSpread=0.1f;feel[0].loopReleaseSeconds=0.15f;feel[0].seedOrigin=3840;
    assert(lg_track_feel(k,feel.data(),8)==1);
    assert(lg_track_feel(nullptr,feel.data(),1)==0);
    assert(lg_track_feel(k,feel.data(),9)==0);
    assert(lg_track_feel(k,feel.data(),-1)==0);
    assert(lg_track_feel(k,nullptr,1)==0);
    auto bad=feel;bad[1].gainDB=-1;assert(lg_track_feel(k,bad.data(),2)==0);
    bad=feel;bad[0].releaseSeconds=std::numeric_limits<float>::quiet_NaN();assert(lg_track_feel(k,bad.data(),1)==0);
    bad=feel;bad[0].seedOrigin=-1;assert(lg_track_feel(k,bad.data(),1)==0);
    assert(lg_track_feel(k,nullptr,0)==1);
    assert(lg_glue(k,1)==1&&lg_glue(k,0)==1);
    assert(lg_glue(k,2)==0&&lg_glue(k,-1)==0&&lg_glue(nullptr,0)==0);
    lg_destroy(k);

    // LGS2: invalid banks are refused; a valid one is either built or NULL, and always releasable.
    std::vector<int16_t> pcm(4096);
    for(size_t i=0;i<pcm.size();i++)pcm[i]=int16_t(8000*std::sin(double(i)*0.05));
    const std::array<LGSampleZone2,3> zones{{{60,60,0,0,1024,0},{60,127,0,1024,1024,0},{72,127,0,2048,1024,0}}};
    assert(lg_sample_create_v2(32000,zones.data(),0,pcm.data(),int32_t(pcm.size()),0)==nullptr);
    assert(lg_sample_create_v2(32000,nullptr,3,pcm.data(),int32_t(pcm.size()),0)==nullptr);
    assert(lg_sample_create_v2(32000,zones.data(),3,nullptr,int32_t(pcm.size()),0)==nullptr);
    const std::array<LGSampleZone2,2> unordered{{{72,127,0,0,1024,0},{60,127,0,1024,1024,0}}};
    assert(lg_sample_create_v2(32000,unordered.data(),2,pcm.data(),int32_t(pcm.size()),0)==nullptr);
    LGSampleBank*bank=lg_sample_create_v2(32000,zones.data(),3,pcm.data(),int32_t(pcm.size()),1);
    assert(bank);
    lg_sample_release(bank);
    lg_sample_release(nullptr);

    // 59 · The library API frozen in step 0 (group A): zero expression, empty note curves and an
    // idle stream engine are bit-identical to never calling them; invalid values are refused; an
    // LGS3 bank is allocated, filled in place and sealed, and plays only once sealed.
    assert(same(base,run([](LGKernel*k){std::array<LGTrackExpression,3> e{};assert(lg_track_expression(k,e.data(),3)==1);assert(lg_note_curves(k,nullptr,0,nullptr,0,1)==1);})));
    assert(same(base,run([](LGKernel*k){assert(lg_stream_config(k,48,32768,8192)==1&&lg_stream_start(k,1)==1);})));
    assert(!same(base,run([](LGKernel*k){std::array<LGTrackExpression,3> e{};e[0].vibratoCents=40;assert(lg_track_expression(k,e.data(),3)==1);})));
    k=lg_create(rate);assert(k);
    {
        LGTrackExpression e{};e.vibratoCents=201;assert(lg_track_expression(k,&e,1)==0);
        e=LGTrackExpression{};e.releaseGainDB=-61;assert(lg_track_expression(k,&e,1)==0);
        std::array<LGTrackExpression,9> nine{};assert(lg_track_expression(k,nine.data(),9)==0);
        const LGCurvePoint point{0,2401,0};const LGNoteCurve curve{0,0,60,0,1,0,0,0};
        assert(lg_note_curves(k,&curve,1,&point,1,1)==0&&lg_note_curves(k,nullptr,4097,nullptr,0,1)==0&&lg_note_curves(k,&curve,1,&point,1,-1)==0);
        LGStreamStats stats{};assert(lg_stream_stats(k,&stats)==1&&stats.requests==0);
        LGSampleZone3 zone{};zone.pitch=60;zone.velocityTop=127;zone.frames=1024;zone.residentFrames=1024;
        int16_t*samples=nullptr;
        LGSampleBank*v3=lg_sample_alloc_v3(32000,&zone,1,1024,0,&samples);assert(v3&&samples);
        for(int i=0;i<1024;i++)samples[i]=pcm[size_t(i)];
        std::array<LGSampleBank*,8> instruments{v3};std::array<LGSampleBank*,16> pads{};const LGNote note{0,480,60,100,0,-1,0};
        assert(lg_submit_samples(k,&note,1,120,0,3840,1,1,instruments.data(),pads.data())==0);
        assert(lg_sample_seal(v3)==1&&lg_submit_samples(k,&note,1,120,0,3840,1,1,instruments.data(),pads.data())==1);
        zone.velocityTop=100;assert(lg_sample_alloc_v3(32000,&zone,1,1024,0,&samples)==nullptr&&samples==nullptr);
        lg_sample_release(v3);
    }
    lg_destroy(k);

    // 60 · The audio-2.0 API (group K) unused, zero or disabled is bit-identical: a tempo delay nobody
    // sends to, no vocoder, no tune, chord masks, a monitor ring without a route (even with input
    // pushed), take streams, the low-latency flag, a probe with no repeats, an empty lane layout, the
    // render-load counters; arguments are validated.
    assert(same(base,run([](LGKernel*k){
        assert(lg_send_delay(k,1,0.6f,4000)==1);
        assert(lg_audio_vocoder(k,0,nullptr)==1);LGVocoder off{};assert(lg_audio_vocoder(k,3,&off)==1);
        assert(lg_audio_tune(k,0,nullptr)==1);LGLiveTune quiet{};assert(lg_audio_tune(k,7,&quiet)==1);
        const LGTuneChord chords[2]={{0,1920,0x091},{1920,1920,0x0A4}};assert(lg_tune_chords(k,chords,2,1)==1);
        assert(lg_monitor_config(k,2,8192)==1);LGMonitorRoute route{};route.lane=0;route.punchIn=route.punchOut=-1;route.crossfadeMs=10;assert(lg_monitor_route(k,&route)==1);
        std::array<float,512> noise{};for(size_t i=0;i<noise.size();i++)noise[i]=float(std::sin(double(i)))*0.5f;const float*channels[2]={noise.data(),noise.data()};
        assert(lg_monitor_push(k,channels,2,512,1000)==512);
        assert(lg_take_stream_config(k,48,16384,4096)==1&&lg_stream_start(k,0)==1);
        assert(lg_low_latency(k,1)==1);
        assert(lg_latency_probe(k,LG_PROBE_CHIRP,-12,0,0)==1);
        assert(lg_audio_submit2(k,nullptr,nullptr,nullptr,0,nullptr,0)==1);
        LGRenderLoad load{};assert(lg_render_load(k,&load,1)==1);
    })));
    k=lg_create(rate);assert(k);
    {
        LGMonitorRoute route{};route.lane=8;route.enabled=1;route.crossfadeMs=10;route.punchIn=route.punchOut=-1;
        assert(lg_monitor_config(k,3,8192)==0&&lg_monitor_config(k,1,1000)==0&&lg_monitor_route(k,&route)==0);
        route.lane=0;route.punchIn=960;route.punchOut=480;assert(lg_monitor_route(k,&route)==0);
        route.punchOut=-1;route.crossfadeMs=0;assert(lg_monitor_route(k,&route)==0);
        LGVocoder bad{};bad.enabled=1;bad.bands=40;assert(lg_audio_vocoder(k,0,&bad)==0&&lg_audio_vocoder(k,8,nullptr)==0);
        LGLiveTune tune{};tune.enabled=1;tune.pitchClassMask=0xAB5;tune.retuneMs=40;tune.minHz=100;tune.maxHz=800;tune.mix=1;tune.referenceHz=440;
#if __has_include("LiveTune.hpp")
        assert(lg_audio_tune(k,0,&tune)==1&&lg_tune_latency(k,0)==480&&lg_tune_latency(k,1)==0);   // ceil(48000 / 100)
#else
        assert(lg_audio_tune(k,0,&tune)==0&&lg_tune_latency(k,0)==0);   // the insert is group T's LiveTune.hpp: not merged yet
#endif
        tune.pitchClassMask=5000;assert(lg_audio_tune(k,1,&tune)==0&&lg_tune_latency(k,1)==0);
        tune.pitchClassMask=0xAB5;tune.minHz=30;assert(lg_audio_tune(k,1,&tune)==0);
        const LGTuneChord unsorted[2]={{1920,960,1},{0,960,1}};assert(lg_tune_chords(k,unsorted,2,1)==0&&lg_tune_chords(k,nullptr,0,-1)==0);
        assert(lg_latency_probe(k,2,-12,1,48000)==0&&lg_latency_probe(k,LG_PROBE_CLICK,6,1,48000)==0&&lg_latency_probe(k,LG_PROBE_CHIRP,-12,33,48000)==0&&lg_latency_probe(k,LG_PROBE_CHIRP,-12,2,100)==0);
        assert(lg_take_stream_config(k,0,16384,4096)==0&&lg_take_stream_config(k,48,10000,4096)==0&&lg_take_stream_config(k,48,16384,16384)==0);
        assert(lg_low_latency(k,2)==0&&lg_render_load(k,nullptr,0)==0&&lg_touch_stamps(k,nullptr,4)==0);
    }
    lg_destroy(k);
    std::puts("sound_contract_test: zero feel and glue off are bit-identical, feel and glue on change the sound; the 58 API validates its arguments and builds LGS2 banks; the 59 API (expression, curves, streams, LGS3) is bit-identical when idle and validates its arguments; the 60 API (sends, vocoder, tune, chords, monitor ring, take streams, low latency, probe, render load) is bit-identical when idle and validates its arguments");
    return 0;
}
