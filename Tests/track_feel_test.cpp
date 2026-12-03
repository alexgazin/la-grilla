// 58 · lg_track_feel: all-zero feel is bit-identical to never calling it (sampled, built-in,
// synth and pad voices across a loop seam); A2 velocity curve and tone (RMS(40)/RMS(120) ≤ −18 dB,
// centroid(40)/centroid(120) ≤ 0.75, velocity 100 unchanged); A3 per-hit spread (±5 cents,
// ±1.5 dB, tone ±10 %) that repeats exactly from (identity, tick + seedOrigin, pitch), differs
// between ticks, and lines a range export up with the song through seedOrigin.
#include "GrillaKernel.h"
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <complex>
#include <cstdio>
#include <cstring>
#include <vector>

namespace {
constexpr double rate=48000,Pi=3.14159265358979323846;
struct Stereo {std::vector<float> l,r;};

// A bright 200 Hz tone at 32 kHz: 40 harmonics at 1/n (saw-like), looped over whole cycles.
LGSampleBank *brightTone(){
    std::vector<int16_t> pcm(64000);
    for(size_t i=0;i<pcm.size();i++){double x=0;for(int h=1;h<=40;h++)x+=std::sin(2*Pi*h*double(i)/160)/h;pcm[i]=int16_t(9000*x/1.85);}
    const LGSampleZone zone={55,0,int(pcm.size()),1344};
    return lg_sample_create(32000,&zone,1,pcm.data(),int(pcm.size()));
}
// A pure 200 Hz tone for pitch measurements.
LGSampleBank *pureTone(){
    std::vector<int16_t> pcm(64000);
    for(size_t i=0;i<pcm.size();i++)pcm[i]=int16_t(12000*std::sin(2*Pi*double(i)/160));
    const LGSampleZone zone={55,0,int(pcm.size()),1344};
    return lg_sample_create(32000,&zone,1,pcm.data(),int(pcm.size()));
}
LGSampleBank *padSample(){
    std::vector<int16_t> pcm(16000);uint32_t noise=0x2545F491;
    for(size_t i=0;i<pcm.size();i++){noise^=noise<<13;noise^=noise>>17;noise^=noise<<5;pcm[i]=int16_t((int32_t(noise>>16)-32768)/3*std::exp(-double(i)/3000));}
    const LGSampleZone zone={0,0,int(pcm.size()),0};
    return lg_sample_create(32000,&zone,1,pcm.data(),int(pcm.size()));
}

struct Setup {
    std::vector<LGTrackFeel> feel;bool callFeel=false,clearAfter=false,synth=false;
    LGSampleBank *melodic=nullptr,*pad=nullptr;int loop=0,end=3840*8;
};
Stereo run(std::vector<LGNote> notes,int frames,const Setup &setup){
    auto *k=lg_create(rate);assert(k);
    std::sort(notes.begin(),notes.end(),[](const LGNote &a,const LGNote &b){return a.tick<b.tick;});
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};
    instruments[0]=setup.melodic;pads[0]=setup.pad;pads[1]=setup.pad;
    // 0 sampled harmony, 1 drums (pad samples 0–1, built-in v3 kit otherwise), 2 built-in v3
    // bass, 3 melody (built-in or the I55 synth).
    std::array<LGProjectTrack,4> tracks{{{{-6,0,1},2,0,0,101},{{-6,0,1},3,1,9,102},{{-6,0,1},3,2,1,103},{{-6,0,1},2,3,2,104}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,setup.end,setup.loop,1,1,tracks.data(),4,0,0,0,instruments.data(),pads.data()));
    if(setup.synth){const LGSynthPatch patch{0,0.6f,0.3f,0.01f,0.2f,0.6f,0.3f};assert(lg_synth(k,3,&patch));}
    if(setup.callFeel)assert(lg_track_feel(k,setup.feel.data(),int(setup.feel.size()))==1);
    if(setup.clearAfter)assert(lg_track_feel(k,nullptr,0)==1);
    lg_seek(k,0);std::array<float,1> a{},b{};lg_render(k,a.data(),b.data(),1);lg_play(k,1);
    Stereo out{std::vector<float>(size_t(frames)),std::vector<float>(size_t(frames))};
    for(int pos=0;pos<frames;pos+=256){const int n=std::min(256,frames-pos);lg_render(k,out.l.data()+pos,out.r.data()+pos,n);}
    for(int i=0;i<frames;i++)assert(std::isfinite(out.l[size_t(i)])&&std::isfinite(out.r[size_t(i)]));
    lg_destroy(k);return out;
}
bool same(const Stereo &x,const Stereo &y){return x.l.size()==y.l.size()&&std::memcmp(x.l.data(),y.l.data(),x.l.size()*sizeof(float))==0&&std::memcmp(x.r.data(),y.r.data(),x.r.size()*sizeof(float))==0;}
double rms(const std::vector<float> &v,int from,int to){double s=0;for(int i=from;i<to;i++)s+=double(v[size_t(i)])*v[size_t(i)];return std::sqrt(s/std::max(1,to-from));}
double maxDiff(const std::vector<float> &a,int fromA,const std::vector<float> &b,int fromB,int count){double d=0;for(int i=0;i<count;i++)d=std::max(d,double(std::abs(a[size_t(fromA+i)]-b[size_t(fromB+i)])));return d;}
double db(double x){return 20*std::log10(std::max(1e-12,x));}
int frameOf(double seconds){return int(std::lround(seconds*rate));}
int frameOfTick(int tick){return int(std::lround(tick/960.0*0.5*rate));}

void fft(std::vector<std::complex<double>> &a){
    const size_t n=a.size();
    for(size_t i=1,j=0;i<n;i++){size_t bit=n>>1;for(;j&bit;bit>>=1)j^=bit;j^=bit;if(i<j)std::swap(a[i],a[j]);}
    for(size_t len=2;len<=n;len<<=1){const auto w=std::polar(1.0,-2*Pi/double(len));
        for(size_t i=0;i<n;i+=len){std::complex<double> u=1;for(size_t j=0;j<len/2;j++){const auto x=a[i+j],y=a[i+j+len/2]*u;a[i+j]=x+y;a[i+j+len/2]=x-y;u*=w;}}}
}
// Magnitude-weighted spectral centroid (Hz) of 8192 frames from `from`, Hann windowed.
double centroid(const std::vector<float> &v,int from){
    constexpr size_t n=8192;std::vector<std::complex<double>> a(n);
    for(size_t i=0;i<n;i++)a[i]=double(v[size_t(from)+i])*(0.5-0.5*std::cos(2*Pi*double(i)/double(n)));
    fft(a);double weighted=0,total=0;
    for(size_t i=1;i<n/2;i++){const double m=std::abs(a[i]),f=double(i)*rate/double(n);weighted+=m*f;total+=m;}
    return weighted/total;
}
// Frequency from interpolated upward zero crossings.
double frequency(const std::vector<float> &v,int from,int count){
    double first=-1,last=-1;int crossings=0;
    for(int i=from+1;i<from+count;i++)if(v[size_t(i-1)]<0&&v[size_t(i)]>=0){const double t=i-1+v[size_t(i-1)]/(v[size_t(i-1)]-v[size_t(i)]);if(first<0)first=t;last=t;crossings++;}
    return crossings>1?(crossings-1)*rate/(last-first):0;
}
LGTrackFeel full(float release=0.6f){LGTrackFeel f{};f.releaseSeconds=release;f.sameNoteFadeMs=40;f.velocityCurve=1.8f;f.velocityTone=1;f.pitchCents=5;f.gainDB=1.5f;f.toneSpread=0.1f;f.loopReleaseSeconds=0.15f;return f;}
}

int main(){
    auto *bright=brightTone(),*pure=pureTone(),*pad=padSample();assert(bright&&pure&&pad);

    // 1 · Bypass. A loop with every voice kind crossing its seam: zero feel, a cleared feel and a
    // feel set then cleared before play are all bit-identical to never calling lg_track_feel.
    std::vector<LGNote> song;
    for(int q=0;q<8;q++){song.push_back({q*480,600,55+(q%3)*4,70+q*7,0,-1,0});song.push_back({q*480,120,36,90+q,1,q%2,1});song.push_back({q*480+240,120,42,60,1,2,1});}
    song.push_back({0,3840,40,100,2,-1,2});song.push_back({1920,1920,72,90,3,-1,3});song.push_back({3600,240,76,110,3,-1,3});
    Setup base;base.melodic=bright;base.pad=pad;base.loop=1;base.end=3840;base.synth=true;
    const auto plain=run(song,frameOf(4.5),base);
    Setup zero=base;zero.callFeel=true;zero.feel=std::vector<LGTrackFeel>(8);
    Setup cleared=base;cleared.callFeel=true;cleared.feel={full(),full(),full(),full()};cleared.clearAfter=true;
    Setup empty=base;empty.callFeel=true;
    assert(same(plain,run(song,frameOf(4.5),zero)));
    assert(same(plain,run(song,frameOf(4.5),cleared)));
    assert(same(plain,run(song,frameOf(4.5),empty)));
    Setup feltSong=cleared;feltSong.clearAfter=false;
    const auto felt=run(song,frameOf(4.5),feltSong);
    assert(!same(plain,felt));
    assert(same(felt,run(song,frameOf(4.5),feltSong)));                   // two renders are identical
    {Setup builtIn=base;builtIn.synth=false;Setup builtInFelt=feltSong;builtInFelt.synth=false;
     assert(!same(run(song,frameOf(4.5),builtIn),run(song,frameOf(4.5),builtInFelt)));}

    // 2 · A2. One sustained note at velocity 40 and at 120 (no spread): the curve and the tone
    // make the soft note ≥ 18 dB quieter and darker.
    LGTrackFeel velocity{};velocity.velocityCurve=1.8f;velocity.velocityTone=1;
    Setup curve;curve.melodic=bright;curve.callFeel=true;curve.feel={velocity};
    const auto note=[](int v){return std::vector<LGNote>{{0,1920,55,v,0,-1,0}};};
    const auto soft=run(note(40),frameOf(0.8),curve),hard=run(note(120),frameOf(0.8),curve);
    const int w0=frameOf(0.2),w1=frameOf(0.6);
    const double loudness=db(rms(soft.l,w0,w1)/rms(hard.l,w0,w1));
    const double darkness=centroid(soft.l,w0)/centroid(hard.l,w0);
    assert(loudness<=-18);
    assert(darkness<=0.75);
    Setup classic;classic.melodic=bright;
    const double classicLoudness=db(rms(run(note(40),frameOf(0.8),classic).l,w0,w1)/rms(run(note(120),frameOf(0.8),classic).l,w0,w1));
    assert(std::abs(classicLoudness-20*std::log10(40.0/120))<0.05);       // classic: linear, −9.5 dB
    // Velocity 100 is unchanged by the curve (bit-identical), and the tone is nearly open there.
    LGTrackFeel curveOnly{};curveOnly.velocityCurve=1.8f;
    Setup onlyCurve=curve;onlyCurve.feel={curveOnly};
    assert(same(run(note(100),frameOf(0.8),classic),run(note(100),frameOf(0.8),onlyCurve)));
    const double toned100=centroid(run(note(100),frameOf(0.8),curve).l,w0)/centroid(run(note(100),frameOf(0.8),classic).l,w0);
    assert(toned100>0.85&&toned100<=1.0);

    // 3 · A3. 24 hits of one pitch on different ticks: each is spread within ±5 cents and ±1.5 dB,
    // the spread actually moves, and a second render repeats every hit exactly.
    LGTrackFeel spread{};spread.pitchCents=5;spread.gainDB=1.5f;spread.identity=0xC0FFEE;
    Setup pitchSpread;pitchSpread.melodic=pure;pitchSpread.callFeel=true;pitchSpread.feel={spread};
    std::vector<LGNote> hits;for(int i=0;i<24;i++)hits.push_back({i*960,720,55,100,0,-1,0});
    const int span=frameOfTick(24*960);
    const auto spreadHits=run(hits,span,pitchSpread);
    Setup flat;flat.melodic=pure;
    const auto steady=run(hits,span,flat);
    assert(same(spreadHits,run(hits,span,pitchSpread)));
    double minCents=1e9,maxCents=-1e9,minDB=1e9,maxDB=-1e9;
    const double reference=frequency(steady.l,frameOfTick(0)+2400,14400),referenceLevel=rms(steady.l,frameOfTick(0)+2400,frameOfTick(0)+16800);
    for(int i=0;i<24;i++){
        const int at=frameOfTick(i*960)+2400;
        const double cents=1200*std::log2(frequency(spreadHits.l,at,14400)/reference),level=db(rms(spreadHits.l,at,at+14400)/referenceLevel);
        minCents=std::min(minCents,cents);maxCents=std::max(maxCents,cents);minDB=std::min(minDB,level);maxDB=std::max(maxDB,level);
        // Every flat hit is the same.
        assert(maxDiff(steady.l,frameOfTick(0),steady.l,frameOfTick(i*960),12000)<1e-6);
    }
    assert(minCents>=-5.2&&maxCents<=5.2&&maxCents-minCents>3);
    assert(minDB>=-1.55&&maxDB<=1.55&&maxDB-minDB>1);
    // Different ticks sound different; the same tick in another render is the same.
    assert(maxDiff(spreadHits.l,frameOfTick(0),spreadHits.l,frameOfTick(960),12000)>1e-3);
    // Another identity spreads differently; identity 0 falls back to the track index.
    {Setup other=pitchSpread;other.feel[0].identity=0xBEEF;assert(!same(spreadHits,run(hits,span,other)));
     Setup indexed=pitchSpread;indexed.feel[0].identity=0;Setup indexed1=pitchSpread;indexed1.feel[0].identity=1;
     assert(same(run(hits,span,indexed),run(hits,span,indexed1)));}
    // Tone spread moves the low-pass of each hit (with velocityTone on).
    {LGTrackFeel toned{};toned.velocityTone=1;toned.toneSpread=0.1f;Setup toneSpread;toneSpread.melodic=bright;toneSpread.callFeel=true;toneSpread.feel={toned};
     std::vector<LGNote> soft2={{0,720,55,64,0,-1,0},{960,720,55,64,0,-1,0}};
     const auto t=run(soft2,frameOfTick(1920),toneSpread);
     const double c0=centroid(t.l,frameOfTick(0)+2400),c1=centroid(t.l,frameOfTick(960)+2400);
     assert(std::abs(c0/c1-1)>0.005&&std::abs(c0/c1-1)<0.25);}

    // 4 · seedOrigin: a range export starting at bar 2 (notes rebased to 0, seedOrigin 3840) hears
    // the same spread as the song; without the origin it does not.
    std::vector<LGNote> songHits={{3840,720,55,90,0,-1,0},{4800,720,59,70,0,-1,0}},fragment={{0,720,55,90,0,-1,0},{960,720,59,70,0,-1,0}};
    LGTrackFeel songFeel=full(0.25f);songFeel.identity=0xABCDEF;LGTrackFeel rangeFeel=songFeel;rangeFeel.seedOrigin=3840;
    Setup songSetup;songSetup.melodic=bright;songSetup.callFeel=true;songSetup.feel={songFeel};
    Setup rangeSetup=songSetup;rangeSetup.feel={rangeFeel};
    const auto whole=run(songHits,frameOfTick(5760),songSetup),part=run(fragment,frameOfTick(1920),rangeSetup),unaligned=run(fragment,frameOfTick(1920),songSetup);
    const int len=frameOfTick(1920)-1;
    const double aligned=maxDiff(whole.l,frameOfTick(3840),part.l,0,len),misaligned=maxDiff(whole.l,frameOfTick(3840),unaligned.l,0,len);
    assert(aligned<1e-6);
    assert(misaligned>1e-3);

    // 5 · Live notes (no tick) take the track's counter: two previews of one pitch differ.
    {auto *k=lg_create(rate);std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=pure;
     std::array<LGProjectTrack,1> one{{{{0,0,1},2,0,0,7}}};LGNote quiet{0,1,55,1,0,-1,0};
     assert(lg_submit_project_samples(k,&quiet,1,120,0,3840,0,1,1,one.data(),1,0,0,0,instruments.data(),pads.data()));
     LGTrackFeel live{};live.pitchCents=5;live.gainDB=1.5f;assert(lg_track_feel(k,&live,1));
     std::vector<float> l(48000),r(48000),l2(48000),r2(48000);
     lg_render(k,l.data(),r.data(),64);lg_note_preview(k,55,0,0);lg_render(k,l.data(),r.data(),24000);
     lg_note_preview(k,55,0,0);lg_render(k,l2.data(),r2.data(),24000);
     assert(maxDiff(l,0,l2,0,12000)>1e-3);lg_destroy(k);}

    // 6 · Validation: out-of-range values are refused.
    {auto *k=lg_create(rate);LGTrackFeel bad=full();bad.velocityTone=1.5f;assert(!lg_track_feel(k,&bad,1));
     bad=full();bad.releaseSeconds=5;assert(!lg_track_feel(k,&bad,1));bad=full();bad.toneSpread=0.6f;assert(!lg_track_feel(k,&bad,1));
     bad=full();bad.pitchCents=51;assert(!lg_track_feel(k,&bad,1));LGTrackFeel ok=full();assert(lg_track_feel(k,&ok,1));
     assert(lg_voices(k,-1)==0&&lg_voices(k,8)==0&&lg_voices(nullptr,0)==0);lg_destroy(k);}

    lg_sample_release(bright);lg_sample_release(pure);lg_sample_release(pad);
    std::printf("Track feel: zero feel bit-identical; RMS(40)/RMS(120) %.1f dB (classic %.1f dB), centroid ratio %.2f; velocity 100 unchanged; spread %.1f…%.1f cents and %.2f…%.2f dB per hit, repeatable; seedOrigin aligns a range export (%.1e vs %.1e)\n",
        loudness,classicLoudness,darkness,minCents,maxCents,minDB,maxDB,aligned,misaligned);
}
