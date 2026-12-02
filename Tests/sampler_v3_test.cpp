// 59 · LGS3 banks (lg_sample_alloc_v3 / lg_sample_seal / lg_sample_bytes): the table is checked at
// alloc, the PCM is written in place, a bank plays only once sealed (submits refuse it before),
// a mono bank without tune, gain or flags plays bit-identically to the same LGS2 bank (layers,
// nearest zones, the 3-semitone borrow, variants), stereo is the mean of L and R, tune and gain
// apply at trigger, Hermite sounds only with its flag (and cuts the interpolation images), a loop
// ends at loopEnd, 16 layers and release zones in the table are accepted, and rendering never
// allocates.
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
#include <fstream>
#include <limits>
#include <new>
#include <sstream>
#include <string>
#include <vector>

static thread_local bool insideRender=false;
static std::atomic<unsigned> renderAllocations{0};
[[gnu::noinline]] void*operator new(std::size_t size){if(insideRender)renderAllocations++;if(auto*p=std::malloc(size?size:1))return p;throw std::bad_alloc();}
[[gnu::noinline]] void*operator new[](std::size_t size){return ::operator new(size);}
[[gnu::noinline]] void operator delete(void*p)noexcept{std::free(p);}[[gnu::noinline]] void operator delete[](void*p)noexcept{std::free(p);}
[[gnu::noinline]] void operator delete(void*p,std::size_t)noexcept{std::free(p);}[[gnu::noinline]] void operator delete[](void*p,std::size_t)noexcept{std::free(p);}

namespace {
constexpr double rate=48000,Pi=3.14159265358979323846;
constexpr int ZoneFrames=24000;   // 0.75 s at 32 kHz
constexpr int Marker[3]={2,3,5};
double hz(int pitch){return 440*std::pow(2.0,(pitch-69)/12.0);}

// The velocity-layers fixture of velocity_layers_test (LGS2), so both tables describe one bank.
struct Source {std::vector<LGSampleZone2> zones;std::vector<int16_t> pcm;};
void addZone(Source &b,int pitch,int top,int variant,int layer){
    const int offset=int(b.pcm.size());b.pcm.resize(b.pcm.size()+ZoneFrames);
    const double f=hz(pitch);
    for(int i=0;i<ZoneFrames;i++){
        const double t=i/32000.0;const double x=std::sin(2*Pi*f*t)+0.5*std::sin(2*Pi*f*Marker[layer]*t)+(variant?0.3*std::sin(2*Pi*f*7*t):0);
        b.pcm[size_t(offset+i)]=int16_t(9000*x*std::min(1.0,(ZoneFrames-i)/320.0));
    }
    b.zones.push_back({pitch,top,variant,offset,ZoneFrames,0});
}
Source layered(){
    Source b;
    addZone(b,57,104,0,1);addZone(b,57,127,0,2);
    addZone(b,69,60,0,0);addZone(b,69,104,0,1);addZone(b,69,127,0,2);addZone(b,69,127,1,2);
    addZone(b,81,104,0,1);addZone(b,81,127,0,2);
    return b;
}
LGSampleZone3 zone3(const LGSampleZone2 &z){
    LGSampleZone3 r{};r.pitch=z.pitch;r.velocityTop=z.velocityTop;r.variant=z.variant;r.kind=LG_ZONE_NOTE;r.offset=z.offset;r.frames=z.frames;
    r.residentFrames=z.frames;r.loopStart=z.loopStart;return r;
}
// An LGS3 bank of `zones` whose PCM is written in place by `fill` (frame, channel) → sample.
template<class Fill>
LGSampleBank *build(int32_t rate32,const std::vector<LGSampleZone3> &zones,int32_t frames,int32_t flags,Fill fill,bool seal=true){
    int16_t *pcm=nullptr;
    LGSampleBank *bank=lg_sample_alloc_v3(rate32,zones.data(),int32_t(zones.size()),frames,flags,&pcm);
    if(!bank)return nullptr;
    assert(pcm);
    const int channels=(flags&LG_V3_STEREO)?2:1;
    for(int i=0;i<frames;i++)for(int c=0;c<channels;c++)pcm[size_t(i*channels+c)]=fill(i,c);
    if(seal)assert(lg_sample_seal(bank)==1);
    return bank;
}
LGSampleBank *fromSource(const Source &s,int32_t flags=0){
    std::vector<LGSampleZone3> zones;for(const auto &z:s.zones)zones.push_back(zone3(z));
    return build(32000,zones,int32_t(s.pcm.size()),flags,[&](int i,int){return s.pcm[size_t(i)];});
}
std::vector<float> play(LGSampleBank *bank,const std::vector<LGNote> &notes,int frames,const LGTrackFeel *feel=nullptr){
    auto *k=lg_create(rate);assert(k);
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=bank;
    std::array<LGProjectTrack,1> tracks={{{{0,0,1},2,0,0,77}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840*16,0,1,1,tracks.data(),1,0,0,0,instruments.data(),pads.data()));
    if(feel)assert(lg_track_feel(k,feel,1));
    lg_seek(k,0);std::array<float,1> a{},c{};lg_render(k,a.data(),c.data(),1);lg_play(k,1);
    std::vector<float> l(static_cast<size_t>(frames)),r(static_cast<size_t>(frames));
    for(int pos=0;pos<frames;pos+=512){insideRender=true;lg_render(k,l.data()+pos,r.data()+pos,std::min(512,frames-pos));insideRender=false;}
    lg_destroy(k);return l;
}
double goertzel(const std::vector<float> &v,int from,int count,double f){
    std::complex<double> sum=0,phasor=1;const auto step=std::polar(1.0,-2*Pi*f/rate);
    for(int i=0;i<count;i++){const double w=0.5-0.5*std::cos(2*Pi*i/count);sum+=double(v[size_t(from+i)])*w*phasor;phasor*=step;}
    return std::abs(sum);
}
double peak(const std::vector<float> &v,int from,int count,double expected){
    double best=0,at=0;
    for(double c=-80;c<=80;c+=1){const double m=goertzel(v,from,count,expected*std::pow(2.0,c/1200));if(m>best){best=m;at=c;}}
    const double centre=at;
    for(double c=centre-1;c<=centre+1;c+=0.05){const double m=goertzel(v,from,count,expected*std::pow(2.0,c/1200));if(m>best){best=m;at=c;}}
    return at;   // cents from `expected`
}
double rms(const std::vector<float> &v,int from,int count){double s=0;for(int i=0;i<count;i++)s+=double(v[size_t(from+i)])*v[size_t(from+i)];return std::sqrt(s/count);}
int frameOfTick(int tick){return int(std::lround(tick/960.0*0.5*rate));}
bool same(const std::vector<float> &a,const std::vector<float> &b){return a.size()==b.size()&&std::memcmp(a.data(),b.data(),a.size()*sizeof(float))==0;}
// A core zone table of the sound library (Tests/Fixtures/core_tables, copied verbatim from
// Resources/Instruments/core on b59-sounds): the top-level rate, channels, frames (the decoded
// stream after priming, 2048-frame gaps included) and flags, and every zone's LGS3 fields.
struct Table {int rate=0,channels=0,frames=0,flags=0;std::vector<LGSampleZone3> zones;};
Table readTable(const std::string &path){
    std::ifstream file(path);std::stringstream all;all<<file.rdbuf();const std::string text=all.str();
    const auto number=[&](const std::string &scope,const char *key){
        const auto at=scope.find(std::string("\"")+key+"\": ");assert(at!=std::string::npos);
        return std::strtod(scope.c_str()+at+std::strlen(key)+4,nullptr);
    };
    const size_t zonesAt=text.rfind("\"zones\": [");assert(zonesAt!=std::string::npos);   // the last key ("digest" has its own)
    const std::string head=text.substr(0,zonesAt);
    Table t;t.rate=int(number(head,"rate"));t.channels=int(number(head,"channels"));t.frames=int(number(head,"frames"));t.flags=int(number(head,"flags"));
    // Each zone is a flat object (its strings are paths without braces).
    for(size_t at=text.find('{',zonesAt);at!=std::string::npos;at=text.find('{',at+1)){
        const size_t end=text.find('}',at);const std::string z=text.substr(at,end-at);
        LGSampleZone3 x{};x.pitch=int(number(z,"pitch"));x.velocityTop=int(number(z,"velocityTop"));x.variant=int(number(z,"variant"));x.kind=int(number(z,"kind"));
        x.offset=int(number(z,"offset"));x.frames=int(number(z,"frames"));x.residentFrames=x.frames;x.loopStart=int(number(z,"loopStart"));x.loopEnd=int(number(z,"loopEnd"));
        x.tuneCents=float(number(z,"tuneCents"));x.gainDB=float(number(z,"gainDB"));
        t.zones.push_back(x);at=end;
    }
    return t;
}
// A single-zone LGS3 bank of a sine at `f` Hz (32 kHz), 1 s.
LGSampleBank *sine(double f,int32_t flags,float tune=0,float gain=0,int pitch=69){
    std::vector<LGSampleZone3> zones(1);auto &z=zones[0];
    z.pitch=pitch;z.velocityTop=127;z.frames=32000;z.residentFrames=32000;z.tuneCents=tune;z.gainDB=gain;
    return build(32000,zones,32000,flags,[&](int i,int){return int16_t(std::lround(12000*std::sin(2*Pi*f*i/32000.0)*std::min(1.0,(32000-i)/320.0)));});
}
}

int main(){
    // Refusals at alloc: the out pointer, rate, count, flags, order, variants, layers, limits.
    {
        std::vector<LGSampleZone3> ok(1);ok[0].pitch=60;ok[0].velocityTop=127;ok[0].frames=1024;ok[0].residentFrames=1024;
        int16_t *pcm=reinterpret_cast<int16_t*>(1);
        const auto refused=[&](std::vector<LGSampleZone3> zones,int32_t frames=4096,int32_t flags=0,int32_t r=32000){
            int16_t *p=reinterpret_cast<int16_t*>(1);LGSampleBank *b=lg_sample_alloc_v3(r,zones.data(),int32_t(zones.size()),frames,flags,&p);
            if(b){assert(p);lg_sample_release(b);return false;}
            assert(p==nullptr);return true;
        };
        assert(lg_sample_alloc_v3(32000,ok.data(),1,4096,0,nullptr)==nullptr);
        assert(lg_sample_alloc_v3(32000,nullptr,1,4096,0,&pcm)==nullptr&&pcm==nullptr);
        assert(!refused(ok));
        assert(refused(ok,4096,0,7999)&&refused(ok,4096,0,96001)&&refused(ok,0)&&refused(ok,16000001)&&refused(ok,4096,64)&&refused(ok,4096,-1));
        assert(refused({}));
        auto z=ok;z[0].velocityTop=100;assert(refused(z));                                  // the hardest layer must be 127
        z=ok;z[0].variant=1;assert(refused(z));                                             // variants start at 0
        z=ok;z[0].kind=2;assert(refused(z));
        z=ok;z[0].frames=31;z[0].residentFrames=31;assert(refused(z));
        z=ok;z[0].offset=4000;assert(refused(z));                                           // past the resident PCM
        z=ok;z[0].residentFrames=512;assert(refused(z));                                    // longer than resident without STREAMED
        assert(!refused(z,4096,LG_V3_STREAMED));
        z[0].loopStart=100;assert(refused(z,4096,LG_V3_STREAMED));                          // a streamed zone never loops
        z=ok;z[0].frames=4000;z[0].residentFrames=4000;z[0].loopStart=2000;assert(!refused(z));
        assert(refused(z,4096,LG_V3_RINGS_OUT));                                            // a loop cannot ring out
        z[0].loopEnd=2500;assert(refused(z));z[0].loopEnd=3100;assert(!refused(z));z[0].loopEnd=4001;assert(refused(z));
        z=ok;z[0].loopEnd=100;assert(refused(z));                                           // loopEnd without a loop
        z=ok;z[0].tuneCents=2401;assert(refused(z));z[0].tuneCents=-1200;assert(!refused(z));z[0].tuneCents=-2400;assert(!refused(z));
        z=ok;z[0].gainDB=12.5f;assert(refused(z));z[0].gainDB=std::numeric_limits<float>::quiet_NaN();assert(refused(z));
        z=ok;z[0].pitch=16;assert(refused(z,4096,LG_V3_KIT));z[0].pitch=15;assert(!refused(z,4096,LG_V3_KIT));
        z=ok;z.push_back(ok[0]);assert(refused(z));                                         // a repeated (pitch, top, variant)
        z[1].variant=1;assert(!refused(z));z[1].variant=2;assert(refused(z));               // a gap in the variants
        z=ok;z.push_back(ok[0]);z[1].pitch=59;assert(refused(z));                           // pitch goes down
        // Each kind has its own order, layers and tops; kinds may interleave in the table.
        z=ok;z.push_back(ok[0]);z[1].kind=LG_ZONE_RELEASE;z[1].pitch=40;assert(!refused(z));
        z[1].velocityTop=90;assert(refused(z));                                             // the release layers must reach 127 too
        z=ok;z[0].kind=LG_ZONE_RELEASE;assert(refused(z));                                  // a bank needs note zones
        // 16 layers pass, a 17th fails; 16 variants pass, a 17th fails.
        std::vector<LGSampleZone3> layers;for(int l=0;l<17;l++){auto x=ok[0];x.velocityTop=111+l;layers.push_back(x);}
        assert(refused(layers));layers.erase(layers.begin());assert(!refused(layers));
        std::vector<LGSampleZone3> variants;for(int v=0;v<17;v++){auto x=ok[0];x.variant=v;variants.push_back(x);}
        assert(refused(variants));variants.pop_back();assert(!refused(variants));
    }

    // In place: the PCM pointer is the bank's; seal is idempotent; an unsealed bank is refused by
    // every submit; sealed, it is accepted. Older banks are born sealed.
    {
        std::vector<LGSampleZone3> zones(1);zones[0].pitch=69;zones[0].velocityTop=127;zones[0].frames=32000;zones[0].residentFrames=32000;
        LGSampleBank *bank=build(32000,zones,32000,0,[](int i,int){return int16_t(8000*std::sin(2*Pi*440*i/32000.0));},false);
        assert(bank);
        assert(lg_sample_bytes(bank)>=32000*2);
        auto *k=lg_create(rate);assert(k);
        std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=bank;
        const LGNote note{0,960,69,100,0,-1,0};
        std::array<LGProjectTrack,1> tracks={{{{0,0,1},2,0,0,77}}};
        assert(lg_submit_samples(k,&note,1,120,0,3840,1,1,instruments.data(),pads.data())==0);
        assert(lg_submit_project_samples(k,&note,1,120,0,3840,1,1,1,tracks.data(),1,0,0,0,instruments.data(),pads.data())==0);
        instruments[0]=nullptr;pads[3]=bank;
        assert(lg_submit_samples(k,&note,1,120,0,3840,1,1,instruments.data(),pads.data())==0);
        assert(lg_sample_seal(bank)==1&&lg_sample_seal(bank)==1);
        assert(lg_submit_samples(k,&note,1,120,0,3840,1,1,instruments.data(),pads.data())==1);
        instruments[0]=bank;pads[3]=nullptr;
        assert(lg_submit_project_samples(k,&note,1,120,0,3840,1,2,1,tracks.data(),1,0,0,0,instruments.data(),pads.data())==1);
        lg_destroy(k);
        assert(lg_sample_seal(nullptr)==0&&lg_sample_bytes(nullptr)==0);
        std::vector<int16_t> pcm(4096,0);const LGSampleZone2 two{60,127,0,0,1024,0};
        auto *v2=lg_sample_create_v2(32000,&two,1,pcm.data(),4096,0);assert(v2&&lg_sample_seal(v2)==1);
        assert(lg_sample_bytes(v2)>=4096*2);lg_sample_release(v2);
        lg_sample_release(bank);
    }

    // A mono LGS3 bank without tune, gain or flags is the LGS2 bank: layers switch at the same tops,
    // each layer finds the same nearest zone, the borrow rule picks the same zones, variants follow
    // the same seed — sample for sample.
    const auto source=layered();
    auto *v2=lg_sample_create_v2(32000,source.zones.data(),int(source.zones.size()),source.pcm.data(),int(source.pcm.size()),0);assert(v2);
    auto *v3=fromSource(source);assert(v3);
    {
        std::vector<LGNote> notes;int tick=0;
        for(int velocity:{1,40,60,61,104,105,127})for(int pitch:{45,50,57,58,62,66,69,75,81,90}){notes.push_back({tick,700,pitch,velocity,0,-1,0});tick+=480;}
        const int frames=frameOfTick(tick+960);
        LGTrackFeel identity{};identity.identity=0x1234;
        assert(same(play(v2,notes,frames),play(v3,notes,frames)));
        assert(same(play(v2,notes,frames,&identity),play(v3,notes,frames,&identity)));
        LGTrackFeel feel{};feel.releaseSeconds=0.6f;feel.velocityCurve=1.2f;feel.velocityTone=1;feel.pitchCents=5;feel.gainDB=1.5f;feel.identity=9;
        assert(same(play(v2,notes,frames,&feel),play(v3,notes,frames,&feel)));
        assert(renderAllocations==0);
    }

    // Stereo: L = R plays exactly the mono bank; L = 2x, R = 0 plays exactly the mono x (the mean).
    {
        std::vector<LGSampleZone3> zones;for(const auto &z:source.zones)zones.push_back(zone3(z));
        auto *twin=build(32000,zones,int32_t(source.pcm.size()),LG_V3_STEREO,[&](int i,int){return source.pcm[size_t(i)];});
        auto *halfSource=build(32000,zones,int32_t(source.pcm.size()),0,[&](int i,int){return int16_t(source.pcm[size_t(i)]/2);});
        auto *leftOnly=build(32000,zones,int32_t(source.pcm.size()),LG_V3_STEREO,[&](int i,int c){return int16_t(c==0?(source.pcm[size_t(i)]/2)*2:0);});
        const std::vector<LGNote> notes={{0,700,57,100,0,-1,0},{480,700,69,40,0,-1,0},{960,700,75,127,0,-1,0}};
        const int frames=frameOfTick(1920+960);
        assert(same(play(v3,notes,frames),play(twin,notes,frames)));
        assert(same(play(halfSource,notes,frames),play(leftOnly,notes,frames)));
        assert(lg_sample_bytes(twin)>=int64_t(source.pcm.size())*4);
        lg_sample_release(twin);lg_sample_release(halfSource);lg_sample_release(leftOnly);
    }

    // Tune and gain at trigger: +50 cents and −6 dB on the zone.
    double tuneError=0,gainError=0;
    {
        auto *plain=sine(440,0),*tuned=sine(440,0,50,-6);
        const std::vector<LGNote> a4={{0,1440,69,100,0,-1,0}};
        const auto x=play(plain,a4,frameOfTick(1920)),y=play(tuned,a4,frameOfTick(1920));
        const double centsPlain=peak(x,4800,19200,440),centsTuned=peak(y,4800,19200,440);
        tuneError=std::abs(centsTuned-centsPlain-50);assert(std::abs(centsPlain)<1&&tuneError<1);
        gainError=std::abs(20*std::log10(rms(y,4800,19200)/rms(x,4800,19200))+6);assert(gainError<0.2);
        lg_sample_release(plain);lg_sample_release(tuned);
    }

    // Hermite only with its flag: without it the bank is the LGS2 read; with it the interpolation
    // images of a 5 kHz tone (27 kHz at the source rate, folded to 21 kHz) drop.
    double imageLinear=0,imageHermite=0,toneGain=0;
    {
        auto *linear=sine(5000,0),*hermite=sine(5000,LG_V3_HERMITE);
        const std::vector<LGNote> a4={{0,1440,69,100,0,-1,0}};
        const auto x=play(linear,a4,frameOfTick(1920)),y=play(hermite,a4,frameOfTick(1920));
        assert(!same(x,y));
        imageLinear=goertzel(x,4800,19200,21000)/goertzel(x,4800,19200,5000);
        imageHermite=goertzel(y,4800,19200,21000)/goertzel(y,4800,19200,5000);
        assert(imageHermite<0.5*imageLinear);
        // Linear interpolation dulls the tone itself (about −0.8 dB at 5 kHz from 32 kHz); Hermite
        // keeps more of it.
        toneGain=20*std::log10(goertzel(y,4800,19200,5000)/goertzel(x,4800,19200,5000));
        assert(toneGain>0&&toneGain<1.5);
        lg_sample_release(linear);lg_sample_release(hermite);
    }

    // A loop ends at loopEnd: 440 Hz up to loopEnd, 1 kHz after it (never played). A 3 s note keeps
    // the 440 Hz loop; the 1 kHz tail never sounds.
    {
        std::vector<LGSampleZone3> zones(1);auto &z=zones[0];
        z.pitch=69;z.velocityTop=127;z.frames=32000;z.residentFrames=32000;z.loopStart=8000;z.loopEnd=8000+32000/440*40;
        const int end=z.loopEnd;
        auto *bank=build(32000,zones,32000,0,[&](int i,int){return int16_t(std::lround(9000*std::sin(2*Pi*(i<end?440.0:1000.0)*i/32000.0)));});
        const std::vector<LGNote> held={{0,960*6,69,100,0,-1,0}};
        const auto x=play(bank,held,frameOfTick(960*6));
        const int late=int(rate*2.5);
        assert(goertzel(x,late,9600,440)>10*goertzel(x,late,9600,1000));
        assert(goertzel(x,late,9600,440)>20);
        lg_sample_release(bank);
    }

    // Release zones in the table never play as notes (only at note-off, release_samples_test).
    {
        std::vector<LGSampleZone3> zones;for(const auto &z:source.zones)zones.push_back(zone3(z));
        LGSampleZone3 release=zones[0];release.kind=LG_ZONE_RELEASE;release.pitch=69;release.velocityTop=127;release.variant=0;
        zones.insert(zones.begin()+3,release);
        auto *withRelease=build(32000,zones,int32_t(source.pcm.size()),0,[&](int i,int){return source.pcm[size_t(i)];});
        assert(withRelease);
        // Played without note-offs inside the window, the notes are the same as the plain bank.
        const std::vector<LGNote> notes={{0,3000,57,100,0,-1,0},{0,3000,69,40,0,-1,0}};
        const int frames=frameOfTick(2400);
        assert(same(play(v3,notes,frames),play(withRelease,notes,frames)));
        lg_sample_release(withRelease);
    }
    // 59 · Real tables of the sound library (group B), with synthetic PCM at their offsets: every zone
    // a sine at its own marker. Piccolo (Hermite, loops ending at loopEnd = frames, tuneCents −15…+8):
    // each note plays its zone in tune, before and while it loops. Brush kit (flags 7, tuneCents
    // −1200, gainDB +1.11, 3 layers × 3 variants, pad 15 only hard, pads 4/11/13/14 absent): a pad
    // plays one of its own zones of the right layer an octave down, a missing layer borrows the same
    // pad, a missing pad plays its built-in sound, and gainDB is a float gain.
    int kitChecks=0;double piccoloWorst=0;
    {
        const Table piccolo=readTable("Tests/Fixtures/core_tables/piccolo.json");
        assert(piccolo.rate==32000&&piccolo.channels==1&&piccolo.flags==LG_V3_HERMITE&&piccolo.zones.size()==5);
        auto *bank=build(piccolo.rate,piccolo.zones,piccolo.frames,piccolo.flags,[&](int i,int){
            for(const auto &z:piccolo.zones)if(i>=z.offset&&i<z.offset+z.frames){
                const double f=hz(z.pitch)*std::exp2(-double(z.tuneCents)/1200);   // recorded off by the tune the table corrects
                return int16_t(std::lround(9000*std::sin(2*Pi*f*(i-z.offset)/32000.0)));
            }
            return int16_t(0);
        });
        assert(bank);
        for(const auto &z:piccolo.zones){
            const auto v=play(bank,{{0,960*8,z.pitch,100,0,-1,0}},int(rate*3));
            const double early=peak(v,int(rate*0.1),9600,hz(z.pitch)),late=peak(v,int(rate*2.4),9600,hz(z.pitch));
            piccoloWorst=std::max({piccoloWorst,std::abs(early),std::abs(late)});
            assert(std::abs(early)<1&&std::abs(late)<3&&rms(v,int(rate*2.4),9600)>0.01);
        }
        lg_sample_release(bank);

        const Table kit=readTable("Tests/Fixtures/core_tables/kit-brushes.json");
        assert(kit.rate==32000&&kit.flags==(LG_V3_RINGS_OUT|LG_V3_HERMITE|LG_V3_KIT)&&kit.zones.size()==102);
        const auto marker=[](size_t z){return 400.0+40.0*double(z);};
        const auto fill=[&](int i,int){
            for(size_t z=0;z<kit.zones.size();z++){const auto &x=kit.zones[z];if(i>=x.offset&&i<x.offset+x.frames)return int16_t(std::lround(8000*std::sin(2*Pi*marker(z)*(i-x.offset)/32000.0)));}
            return int16_t(0);
        };
        auto *drums=build(kit.rate,kit.zones,kit.frames,kit.flags,fill);
        auto flat=kit.zones;for(auto &z:flat)z.gainDB=0;
        auto *flatDrums=build(kit.rate,flat,kit.frames,kit.flags,fill);
        assert(drums&&flatDrums);
        const auto hit=[&](LGSampleBank *b,int pad,int velocity){
            auto *k=lg_create(rate);assert(k);
            std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};if(b)pads.fill(b);
            std::array<LGProjectTrack,1> tracks={{{{0,0,1},2,1,9,88}}};const LGNote note{0,120,36,velocity,0,pad,1};
            assert(lg_submit_project_samples(k,&note,1,120,0,3840,0,1,1,tracks.data(),1,0,0,0,instruments.data(),pads.data()));
            lg_seek(k,0);std::array<float,1> a{},c{};lg_render(k,a.data(),c.data(),1);lg_play(k,1);
            std::vector<float> l(14400),r(14400);insideRender=true;lg_render(k,l.data(),r.data(),14400);insideRender=false;
            lg_destroy(k);return l;
        };
        std::vector<int32_t> tops={60,104,127};
        for(int pad=0;pad<16;pad++){
            std::vector<size_t> own;for(size_t z=0;z<kit.zones.size();z++)if(kit.zones[z].pitch==pad)own.push_back(z);
            if(own.empty()){assert(same(hit(drums,pad,100),hit(nullptr,pad,100)));kitChecks++;continue;}
            bool longEnough=true;for(size_t z:own)longEnough&=kit.zones[z].frames>=9600;
            if(!longEnough)continue;
            for(int velocity:{40,90,127}){
                // The layer by velocity; a layer the pad lacks borrows its nearest layer (softer first).
                int layer=0;while(tops[size_t(layer)]<velocity)layer++;
                std::vector<int> have;for(size_t z:own)if(kit.zones[z].variant==0)have.push_back(int(std::find(tops.begin(),tops.end(),kit.zones[z].velocityTop)-tops.begin()));
                int chosen=-1;for(int d=0;d<3&&chosen<0;d++)for(int c:{layer-d,layer+d})if(chosen<0&&std::find(have.begin(),have.end(),c)!=have.end())chosen=c;
                const auto v=hit(drums,pad,velocity);
                size_t best=0;double strongest=0;
                for(size_t z=0;z<kit.zones.size();z++){const double m=goertzel(v,480,9600,marker(z)/2);if(m>strongest){strongest=m;best=z;}}
                assert(kit.zones[best].pitch==pad&&kit.zones[best].velocityTop==tops[size_t(chosen)]);
                kitChecks++;
            }
        }
        const auto loud=hit(drums,0,127),plain=hit(flatDrums,0,127);
        assert(std::abs(20*std::log10(rms(loud,480,9600)/rms(plain,480,9600))-1.11)<0.01);
        lg_sample_release(drums);lg_sample_release(flatDrums);
    }
    assert(renderAllocations==0);
    lg_sample_release(v2);lg_sample_release(v3);
    std::printf("sampler_v3: alloc refuses bad tables; PCM in place; unsealed banks refused by submits; mono LGS3 = LGS2 sample for sample (layers, borrow, variants, feel); stereo = mean of L and R; tune %.2f / gain %.2f dB off; Hermite images %.4f vs linear %.4f (tone +%.2f dB); loops end at loopEnd; real tables: piccolo in tune within %.2f cents, brush kit %d pad checks; 0 render allocations\n",tuneError,gainError,imageHermite,imageLinear,toneGain,piccoloWorst,kitChecks);
}
