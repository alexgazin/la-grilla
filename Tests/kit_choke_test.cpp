// 59 · Recorded kits (LGS3 with LG_V3_KIT): a pad plays its own zones only — a pad the kit lacks
// plays exactly what it played without the kit, a layer a pad lacks borrows the nearest layer of
// the same pad — velocity layers and round robin per pad follow the seed; the closed hat chokes
// the open hat with a 5 ms fade instead of a cut, chokeFadeMs lengthens it (also for choke groups
// and the built-in kit), and with zero expression the built-in kits keep their 3 ms cut.
#include "GrillaKernel.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <cassert>
#include <cmath>
#include <complex>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <vector>

static thread_local bool insideRender=false;
static std::atomic<unsigned> renderAllocations{0};
[[gnu::noinline]] void*operator new(std::size_t size){if(insideRender)renderAllocations++;if(auto*p=std::malloc(size?size:1))return p;throw std::bad_alloc();}
[[gnu::noinline]] void*operator new[](std::size_t size){return ::operator new(size);}
[[gnu::noinline]] void operator delete(void*p)noexcept{std::free(p);}[[gnu::noinline]] void operator delete[](void*p)noexcept{std::free(p);}
[[gnu::noinline]] void operator delete(void*p,std::size_t)noexcept{std::free(p);}[[gnu::noinline]] void operator delete[](void*p,std::size_t)noexcept{std::free(p);}

namespace {
constexpr double rate=48000,Pi=3.14159265358979323846;
struct Pad {int pad,top,variant;double hz;int frames;};
// Each zone is a steady sine at its marker frequency (so a choke shows as the marker fading).
LGSampleBank *kit(const std::vector<Pad> &spec){
    std::vector<LGSampleZone3> zones;int32_t total=0;
    for(const auto &s:spec){LGSampleZone3 z{};z.pitch=s.pad;z.velocityTop=s.top;z.variant=s.variant;z.offset=total;z.frames=s.frames;z.residentFrames=s.frames;zones.push_back(z);total+=s.frames;}
    int16_t *pcm=nullptr;auto *b=lg_sample_alloc_v3(48000,zones.data(),int32_t(zones.size()),total,LG_V3_KIT,&pcm);assert(b&&pcm);
    for(size_t z=0;z<spec.size();z++)for(int i=0;i<spec[z].frames;i++)
        pcm[size_t(zones[z].offset+i)]=int16_t(std::lround(9000*std::sin(2*Pi*spec[z].hz*i/48000.0)*std::min(1.0,(spec[z].frames-i)/240.0)));
    assert(lg_sample_seal(b)==1);return b;
}
struct Setup {const LGTrackExpression *expression=nullptr;const LGTrackDynamics *dynamics=nullptr;};
std::vector<float> play(LGSampleBank *bank,const std::vector<LGNote> &notes,int frames,Setup setup={},bool route=true){
    auto *k=lg_create(rate);assert(k);
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};
    if(route)pads.fill(bank);
    std::array<LGProjectTrack,1> tracks={{{{0,0,1},2,1,9,55}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840*16,0,1,1,tracks.data(),1,0,0,0,instruments.data(),pads.data()));
    if(setup.expression)assert(lg_track_expression(k,setup.expression,1));
    if(setup.dynamics)assert(lg_dynamics(k,setup.dynamics,1,0,-1));
    lg_seek(k,0);std::array<float,1> a{},c{};lg_render(k,a.data(),c.data(),1);lg_play(k,1);
    std::vector<float> l(static_cast<size_t>(frames)),r(static_cast<size_t>(frames));
    for(int pos=0;pos<frames;pos+=128){insideRender=true;lg_render(k,l.data()+pos,r.data()+pos,std::min(128,frames-pos));insideRender=false;}
    lg_destroy(k);return l;
}
double goertzel(const std::vector<float> &v,int from,int count,double f){
    std::complex<double> sum=0,phasor=1;const auto step=std::polar(1.0,-2*Pi*f/rate);
    for(int i=0;i<count;i++){sum+=double(v[size_t(from+i)])*phasor;phasor*=step;}
    return std::abs(sum)/count;
}
double rms(const std::vector<float> &v,int from,int count){double s=0;for(int i=0;i<count;i++)s+=double(v[size_t(from+i)])*v[size_t(from+i)];return std::sqrt(s/count);}
int frameOfTick(int tick){return int(std::lround(tick/960.0*0.5*rate));}
bool same(const std::vector<float> &a,const std::vector<float> &b){return a.size()==b.size()&&std::memcmp(a.data(),b.data(),a.size()*sizeof(float))==0;}
LGNote hit(int tick,int pad,int velocity){return {tick,120,36,velocity,0,pad,1};}
}

int main(){
    // Kick (pad 0): soft 100 Hz, hard 150 Hz. Closed hat (pad 2): only a soft layer, 5 kHz. Open hat
    // (pad 3): only a hard layer, 7 kHz, 2 s. Snare (pad 1) is missing. Pad 5 has two variants.
    auto *bank=kit({{0,64,0,100,24000},{0,127,0,150,24000},{2,64,0,5000,9600},{3,127,0,7000,96000},{5,127,0,600,24000},{5,127,1,900,24000},{6,127,0,1200,48000}});
    const int window=4800;   // 100 ms: 100, 150, 5000 and 7000 Hz are whole cycles

    // Velocity layers per pad; a missing layer borrows the same pad, never a neighbour.
    {
        const auto v=play(bank,{hit(0,0,40),hit(960,0,120),hit(1920,3,30),hit(2880,2,127)},frameOfTick(3840));
        assert(goertzel(v,frameOfTick(0)+480,window,100)>10*goertzel(v,frameOfTick(0)+480,window,150));
        assert(goertzel(v,frameOfTick(960)+480,window,150)>10*goertzel(v,frameOfTick(960)+480,window,100));
        assert(goertzel(v,frameOfTick(1920)+480,window,7000)>10*goertzel(v,frameOfTick(1920)+480,window,5000));   // open hat, soft
        assert(goertzel(v,frameOfTick(2880)+480,window,5000)>0.01);                                               // closed hat, hard
    }
    // A pad the kit lacks (the snare) plays what it played without the kit (the built-in snare).
    {
        const std::vector<LGNote> snare={hit(0,1,100),hit(960,1,60)};
        assert(same(play(bank,snare,frameOfTick(1920)),play(nullptr,snare,frameOfTick(1920),{},false)));
    }
    // Round robin per pad: both variants of pad 5 sound over 16 hits, repeatably.
    int variant1=0;
    {
        std::vector<LGNote> hits;for(int i=0;i<16;i++)hits.push_back(hit(i*480,5,110));
        const auto a=play(bank,hits,frameOfTick(16*480)),b=play(bank,hits,frameOfTick(16*480));
        assert(same(a,b));
        for(int i=0;i<16;i++){const int at=frameOfTick(i*480)+240;variant1+=goertzel(a,at,2400,900)>goertzel(a,at,2400,600);}
        assert(variant1>0&&variant1<16);
    }

    // The closed hat chokes the open hat over 5 ms: still sounding 1 ms in, gone (< −60 dB) by 6 ms.
    const std::vector<LGNote> hats={hit(0,3,110),hit(960,2,60)};
    const int choke=frameOfTick(960);
    double before=0,at1=0,after6=0;
    {
        const auto v=play(bank,hats,frameOfTick(1920));
        before=goertzel(v,choke-960,480,7000);at1=goertzel(v,choke+24,48,7000);after6=goertzel(v,choke+288,480,7000);
        assert(before>0.05);
        assert(at1>0.1*before&&at1<0.95*before);
        assert(after6<1e-3*before);
    }
    // chokeFadeMs 25: still sounding 10 ms in, gone by 30 ms.
    {
        LGTrackExpression e{};e.chokeFadeMs=25;
        const auto v=play(bank,hats,frameOfTick(1920),{&e,nullptr});
        assert(goertzel(v,choke+480,48,7000)>0.05*before);
        assert(goertzel(v,choke+1440,480,7000)<1e-3*before);
    }
    // Choke groups (lg_dynamics) fade the same way: pad 6 (1.2 kHz) silenced by pad 5.
    {
        LGTrackDynamics d{};d.choke[5]=1;d.choke[6]=1;
        const auto v=play(bank,{hit(0,6,110),hit(960,5,110)},frameOfTick(1920),{nullptr,&d});
        const double was=goertzel(v,choke-960,480,1200);
        assert(goertzel(v,choke+24,48,1200)>0.1*was&&goertzel(v,choke+288,480,1200)<1e-3*was);
    }
    // The built-in kit: zero expression keeps the classic 3 ms cut; chokeFadeMs 25 lets the open hat
    // ring through the fade (the closed hat is the same in both, so the difference is that tail).
    {
        const std::vector<LGNote> early={hit(0,3,110),hit(120,2,60)};
        const int at=frameOfTick(120),frames=frameOfTick(960);
        const auto cut=play(nullptr,early,frames,{},false);
        LGTrackExpression zero{};
        assert(same(cut,play(nullptr,early,frames,{&zero,nullptr},false)));
        LGTrackExpression e{};e.chokeFadeMs=25;
        const auto faded=play(nullptr,early,frames,{&e,nullptr},false);
        std::vector<float> tail(faded.size());for(size_t i=0;i<tail.size();i++)tail[i]=faded[i]-cut[i];
        assert(rms(tail,0,at)==0);
        assert(rms(tail,at+48,192)>0.2*rms(cut,at-480,480));
        assert(rms(tail,at+1920,480)<1e-3*rms(cut,at-480,480));
    }
    assert(renderAllocations==0);
    lg_sample_release(bank);
    std::printf("kit_choke: pads play only their own zones (missing pad = built-in sound, missing layer = same pad); round robin %d of 16 on variant 1; closed hat fades the open hat over 5 ms (%.0f%% at 1 ms, %.1e at 6 ms); chokeFadeMs and choke groups fade; zero expression keeps the classic cut; 0 render allocations\n",variant1,100*at1/before,after6/before);
}
