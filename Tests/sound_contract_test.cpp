// 58 · The sound-realism API (lg_track_feel, lg_glue, lg_sample_create_v2), frozen in step 0.
// All-zero feel and glue off must stay bit-identical to never calling them, feel and glue on do
// change the sound, invalid arguments are refused, and a valid LGS2 bank is built and released.
#include "GrillaKernel.h"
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
    std::puts("sound_contract_test: zero feel and glue off are bit-identical, feel and glue on change the sound; the 58 API validates its arguments and builds LGS2 banks");
    return 0;
}
