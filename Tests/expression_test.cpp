// 59 · Per-track expression (lg_track_expression): count 0, all-zero tracks and a cleared table are
// bit-identical to never calling it (built-in, synth, LGS1, LGS2 and LGS3 voices, with feel);
// vibrato bends by its depth at its rate after its delay; tremolo moves the level; a mono track
// plays one voice; legato slurs with an equal-power crossfade and skips the new note's attack;
// portamento glides the sounding voice instead; invalid values are refused; rendering never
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
#include <limits>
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
struct Stereo {std::vector<float> l,r;};
bool same(const Stereo &a,const Stereo &b){return a.l.size()==b.l.size()&&std::memcmp(a.l.data(),b.l.data(),a.l.size()*sizeof(float))==0&&std::memcmp(a.r.data(),b.r.data(),a.r.size()*sizeof(float))==0;}

// A 4 s sine bank at 32 kHz on A4 (LGS3), optionally with a 3 kHz burst in its first 60 ms.
LGSampleBank *sineBank(bool burst=false){
    LGSampleZone3 z{};z.pitch=69;z.velocityTop=127;z.frames=128000;z.residentFrames=128000;
    int16_t *pcm=nullptr;auto *b=lg_sample_alloc_v3(32000,&z,1,128000,0,&pcm);assert(b&&pcm);
    for(int i=0;i<128000;i++){
        const double t=i/32000.0;double x=std::sin(2*Pi*440*t);
        if(burst&&t<0.06)x+=std::sin(2*Pi*3000*t);
        pcm[i]=int16_t(std::lround(9000*x*std::min(1.0,(128000-i)/320.0)));
    }
    assert(lg_sample_seal(b)==1);return b;
}

// The bypass fixture: built-in voices and pads, an LGS1 track, an LGS2 track, an LGS3 track and a
// synth track, with feel on two of them.
Stereo bypass(void(*setup)(LGKernel*)){
    std::vector<int16_t> pcm(32000);for(int i=0;i<32000;i++)pcm[size_t(i)]=int16_t(8000*std::sin(2*Pi*330*i/32000.0)*std::min(1.0,(32000-i)/320.0));
    const LGSampleZone one{60,0,32000,0};auto *lgs1=lg_sample_create(32000,&one,1,pcm.data(),32000);
    const LGSampleZone2 two{62,127,0,0,32000,0};auto *lgs2=lg_sample_create_v2(32000,&two,1,pcm.data(),32000,0);
    auto *lgs3=sineBank();
    auto *k=lg_create(rate);assert(k&&lgs1&&lgs2);
    std::vector<LGNote> notes;
    for(int q=0;q<4;q++){notes.push_back({q*960,120,36,110,1,0,1});notes.push_back({q*960+480,120,38,90,1,2,1});}
    for(int t:{0,2,3,4,5})for(int n=0;n<4;n++)notes.push_back({n*960,700+n*100,55+t*2+n,60+n*15,t,-1,t==0?0:2});
    std::sort(notes.begin(),notes.end(),[](const LGNote&a,const LGNote&b){return a.tick<b.tick;});
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[2]=lgs1;instruments[3]=lgs2;instruments[4]=lgs3;
    std::array<LGProjectTrack,6> tracks{{{{-6,0,1},2,0,0,101},{{-6,0,1},2,1,9,102},{{-6,0,1},2,2,1,103},{{-6,0,1},2,0,2,104},{{-6,0,1},2,3,3,105},{{-6,0,1},2,0,4,106}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840,1,1,1,tracks.data(),6,-3,0,0,instruments.data(),pads.data()));
    LGSynthPatch patch{0,0.6f,0.3f,0.01f,0.2f,0.6f,0.3f};assert(lg_synth(k,5,&patch));
    std::array<LGTrackFeel,6> feel{};feel[3].releaseSeconds=0.6f;feel[3].velocityCurve=1.2f;feel[4].sameNoteFadeMs=40;feel[4].velocityTone=1;
    assert(lg_track_feel(k,feel.data(),6));
    if(setup)setup(k);
    lg_seek(k,0);std::array<float,1> a{},b{};lg_render(k,a.data(),b.data(),1);lg_play(k,1);
    const int frames=int(rate*2.5);
    Stereo out{std::vector<float>(size_t(frames)),std::vector<float>(size_t(frames))};
    for(int pos=0;pos<frames;pos+=256){const int n=std::min(256,frames-pos);insideRender=true;lg_render(k,out.l.data()+pos,out.r.data()+pos,n);insideRender=false;}
    lg_destroy(k);lg_sample_release(lgs1);lg_sample_release(lgs2);lg_sample_release(lgs3);
    return out;
}

std::vector<float> play(LGSampleBank *bank,const std::vector<LGNote> &notes,int frames,const LGTrackExpression *expression,std::vector<int> *voices=nullptr){
    auto *k=lg_create(rate);assert(k);
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=bank;
    std::array<LGProjectTrack,1> tracks={{{{0,0,1},2,0,0,77}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840*16,0,1,1,tracks.data(),1,0,0,0,instruments.data(),pads.data()));
    if(expression)assert(lg_track_expression(k,expression,1));
    lg_seek(k,0);std::array<float,1> a{},c{};lg_render(k,a.data(),c.data(),1);lg_play(k,1);
    std::vector<float> l(static_cast<size_t>(frames)),r(static_cast<size_t>(frames));
    for(int pos=0;pos<frames;pos+=64){
        insideRender=true;lg_render(k,l.data()+pos,r.data()+pos,std::min(64,frames-pos));insideRender=false;
        if(voices)voices->push_back(lg_voices(k,0));
    }
    lg_destroy(k);return l;
}
// Frequency between successive rising zero crossings (linear interpolation), with their times.
struct Crossing {double time,hz;};
std::vector<Crossing> track(const std::vector<float> &v,int from,int to){
    std::vector<Crossing> out;double last=-1;
    for(int i=std::max(1,from);i<to;i++)if(v[size_t(i-1)]<0&&v[size_t(i)]>=0){
        const double t=(i-1)+v[size_t(i-1)]/(v[size_t(i-1)]-v[size_t(i)]);
        if(last>=0)out.push_back({t/rate,rate/(t-last)});
        last=t;
    }
    return out;
}
double cents(double f,double reference){return 1200*std::log2(f/reference);}
double goertzel(const std::vector<float> &v,int from,int count,double f){
    std::complex<double> sum=0,phasor=1;const auto step=std::polar(1.0,-2*Pi*f/rate);
    for(int i=0;i<count;i++){const double w=0.5-0.5*std::cos(2*Pi*i/count);sum+=double(v[size_t(from+i)])*w*phasor;phasor*=step;}
    return std::abs(sum);
}
int frameOfTick(int tick){return int(std::lround(tick/960.0*0.5*rate));}
}

int main(){
    // Bypass.
    const auto base=bypass(nullptr);
    assert(same(base,bypass([](LGKernel*k){assert(lg_track_expression(k,nullptr,0)==1);})));
    assert(same(base,bypass([](LGKernel*k){std::array<LGTrackExpression,8> zero{};assert(lg_track_expression(k,zero.data(),8)==1);})));
    assert(same(base,bypass([](LGKernel*k){LGTrackExpression e{};e.vibratoCents=40;e.mono=1;e.legatoSeconds=0.1f;assert(lg_track_expression(k,&e,1)==1);assert(lg_track_expression(k,nullptr,0)==1);})));
    assert(!same(base,bypass([](LGKernel*k){std::array<LGTrackExpression,6> e{};e[4].vibratoCents=30;e[4].vibratoRateHz=5;assert(lg_track_expression(k,e.data(),6)==1);})));
    assert(renderAllocations==0);

    // Validation.
    {
        auto *k=lg_create(rate);assert(k);
        LGTrackExpression e{};e.vibratoRateHz=12;e.vibratoCents=200;e.vibratoDelaySeconds=4;e.tremoloDB=6;e.legatoSeconds=0.2f;e.attackSkipSeconds=0.2f;
        e.portamentoSeconds=2;e.releaseGainDB=-60;e.chokeFadeMs=500;e.mono=1;
        assert(lg_track_expression(k,&e,1)==1);
        std::array<LGTrackExpression,9> nine{};assert(lg_track_expression(k,nine.data(),9)==0);
        assert(lg_track_expression(nullptr,&e,1)==0&&lg_track_expression(k,nullptr,1)==0&&lg_track_expression(k,&e,-1)==0);
        const auto bad=[&](auto change){auto x=e;change(x);return lg_track_expression(k,&x,1)==0;};
        assert(bad([](LGTrackExpression &x){x.vibratoRateHz=12.5f;}));assert(bad([](LGTrackExpression &x){x.vibratoCents=201;}));
        assert(bad([](LGTrackExpression &x){x.vibratoDelaySeconds=-1;}));assert(bad([](LGTrackExpression &x){x.tremoloDB=7;}));
        assert(bad([](LGTrackExpression &x){x.legatoSeconds=0.3f;}));assert(bad([](LGTrackExpression &x){x.attackSkipSeconds=0.25f;}));
        assert(bad([](LGTrackExpression &x){x.portamentoSeconds=2.5f;}));assert(bad([](LGTrackExpression &x){x.releaseGainDB=13;}));
        assert(bad([](LGTrackExpression &x){x.releaseGainDB=-61;}));assert(bad([](LGTrackExpression &x){x.chokeFadeMs=501;}));
        assert(bad([](LGTrackExpression &x){x.mono=2;}));assert(bad([](LGTrackExpression &x){x.vibratoCents=std::numeric_limits<float>::quiet_NaN();}));
        lg_destroy(k);
    }

    auto *bank=sineBank(),*burst=sineBank(true);
    // Vibrato 50 cents at 5 Hz after 0.5 s: steady before the delay, ±50 cents once ramped in, at
    // 5 Hz (±3 % per voice).
    double depth=0,measuredRate=0;
    {
        LGTrackExpression e{};e.vibratoCents=50;e.vibratoRateHz=5;e.vibratoDelaySeconds=0.5f;
        const auto v=play(bank,{{0,960*6,69,100,0,-1,0}},int(rate*3),&e);
        for(const auto &c:track(v,int(rate*0.05),int(rate*0.45)))assert(std::abs(cents(c.hz,440))<1);
        // The vibrato's rate: upward passes through +20 cents after a dip under −20 (hysteresis).
        double low=1e9,high=-1e9;std::vector<double> peaks;bool armed=false;
        const auto crossings=track(v,int(rate*1.0),int(rate*2.9));
        for(const auto &x:crossings){
            const double c=cents(x.hz,440);low=std::min(low,c);high=std::max(high,c);
            if(c<-20)armed=true;
            if(armed&&c>20){peaks.push_back(x.time);armed=false;}
        }
        depth=(high-low)/2;assert(std::abs(depth-50)<5);assert(std::abs(high+low)<6);
        measuredRate=double(peaks.size()-1)/(peaks.back()-peaks.front());assert(std::abs(measuredRate-5)<0.2);
    }
    // Tremolo 3 dB: the level moves by about ±3 dB once ramped in.
    double tremolo=0;
    {
        LGTrackExpression e{};e.tremoloDB=3;e.vibratoRateHz=4;
        const auto v=play(bank,{{0,960*6,69,100,0,-1,0}},int(rate*3),&e);
        double low=1e9,high=0;
        for(int at=int(rate*1.0);at<int(rate*2.5);at+=480){double s=0;for(int i=0;i<480;i++)s+=double(v[size_t(at+i)])*v[size_t(at+i)];const double r=std::sqrt(s/480);low=std::min(low,r);high=std::max(high,r);}
        tremolo=20*std::log10(high/low)/2;assert(std::abs(tremolo-3)<0.5);
    }

    // Two overlapping notes, A4 then C#5 at 0.5 s (A4 lasts to 0.6 s).
    const std::vector<LGNote> overlap={{0,1152,69,100,0,-1,0},{960,1440,73,100,0,-1,0}};
    const int second=frameOfTick(960),frames=frameOfTick(2880);
    // Not mono: both voices sound together; the second note starts with its 3 kHz burst.
    std::vector<int> polyVoices;
    const auto poly=play(burst,overlap,frames,nullptr,&polyVoices);
    const double burstPoly=goertzel(poly,second+96,1920,3000*std::pow(2.0,4/12.0));
    assert(*std::max_element(polyVoices.begin(),polyVoices.end())==2);
    // Mono without legato: the first voice fades within 10 ms of the second note.
    {
        LGTrackExpression e{};e.mono=1;std::vector<int> voices;
        play(burst,overlap,frames,&e,&voices);
        const size_t at=size_t(second/64)+size_t(rate*0.015/64);
        for(size_t i=at;i<size_t(frameOfTick(1700)/64);i++)assert(voices[i]==1);
    }
    // Legato: an equal-power crossfade over 40 ms, then one voice; the new note skips its attack
    // (no burst) and the first note's level hands over smoothly.
    double burstLegato=0;
    {
        LGTrackExpression e{};e.mono=1;e.legatoSeconds=0.05f;e.attackSkipSeconds=0.08f;std::vector<int> voices;
        const auto v=play(burst,overlap,frames,&e,&voices);
        burstLegato=goertzel(v,second+96,1920,3000*std::pow(2.0,4/12.0));
        assert(burstLegato<0.05*burstPoly);
        const size_t start=size_t(second/64);
        assert(voices[start+2]==2);                                         // crossfading
        for(size_t i=start+size_t(rate*0.05/64);i<size_t(frameOfTick(1700)/64);i++)assert(voices[i]==1);
        // Equal power: the RMS through the crossfade stays within 1.5 dB of the RMS after it.
        double s=0,t=0;for(int i=0;i<960;i++){s+=double(v[size_t(second+480+i)])*v[size_t(second+480+i)];t+=double(v[size_t(second+4800+i)])*v[size_t(second+4800+i)];}
        assert(std::abs(10*std::log10(s/t))<1.5);
        // A gap shorter than legatoSeconds slurs too.
        const std::vector<LGNote> gap={{0,940,69,100,0,-1,0},{960,1440,73,100,0,-1,0}};
        const auto g=play(burst,gap,frames,&e);
        assert(goertzel(g,second+96,1920,3000*std::pow(2.0,4/12.0))<0.05*burstPoly);
    }
    // Portamento 0.2 s: the sounding voice glides A4 → C#5; no second voice starts.
    double glideMid=0;
    {
        LGTrackExpression e{};e.mono=1;e.legatoSeconds=0.05f;e.portamentoSeconds=0.2f;std::vector<int> voices;
        const auto v=play(bank,overlap,frames,&e,&voices);
        for(int count:voices)assert(count<=1);
        const double target=440*std::pow(2.0,4/12.0);
        const auto before=track(v,second-4800,second-480),mid=track(v,second+4320,second+5280),after=track(v,second+14400,second+19200);
        for(const auto &c:before)assert(std::abs(cents(c.hz,440))<1);
        for(const auto &c:after)assert(std::abs(cents(c.hz,target))<1);
        glideMid=cents(mid[mid.size()/2].hz,440);assert(glideMid>100&&glideMid<300);
    }
    assert(renderAllocations==0);
    lg_sample_release(bank);lg_sample_release(burst);
    std::printf("expression: zero/cleared bit-identical; vibrato ±%.1f cents at %.2f Hz after its delay; tremolo ±%.2f dB; mono keeps one voice; legato crossfades and skips the attack (burst %.4f vs %.4f); portamento glides (+%.0f cents half-way); 0 render allocations\n",depth,measuredRate,tremolo,burstLegato,burstPoly,glideMid);
}
