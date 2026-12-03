// 58 · A1 sample release and A11 loop seam (lg_track_feel). A sampled note keeps sounding after
// note-off (≥ −10 dB 100 ms in, below −60 dB at the end of the release), a repeated pitch fades
// the earlier voice in about 40 ms and never holds more than 2 voices, voices in release are stolen
// before held ones, and the loop seam releases tails over 150 ms instead of cutting them. No
// sample-to-sample jump exceeds 0.02 anywhere.
#include "GrillaKernel.h"
#include <algorithm>
#include <array>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <vector>

namespace {
constexpr double rate=48000,Pi=3.14159265358979323846;
struct Stereo {std::vector<float> l,r;std::vector<int> voices;};

// A 200 Hz tone at 32 kHz (160 frames a cycle) that sustains through a seamless loop.
LGSampleBank *sustainedTone(){
    std::vector<int16_t> pcm(64000);
    for(size_t i=0;i<pcm.size();i++)pcm[i]=int16_t(12000*std::sin(2*Pi*double(i)/160));
    const LGSampleZone zone={55,0,int(pcm.size()),1344};   // loop body 62 400 frames = 390 cycles
    return lg_sample_create(32000,&zone,1,pcm.data(),int(pcm.size()));
}
// A one-second one-shot that decays slowly (a cymbal-like pad sample).
LGSampleBank *ringingPad(){
    std::vector<int16_t> pcm(32000);
    for(size_t i=0;i<pcm.size();i++)pcm[i]=int16_t(12000*std::sin(2*Pi*double(i)/160)*std::exp(-double(i)/32000));
    const LGSampleZone zone={0,0,int(pcm.size()),0};
    return lg_sample_create(32000,&zone,1,pcm.data(),int(pcm.size()));
}

struct Setup {
    std::vector<LGTrackFeel> feel;bool callFeel=false;
    std::array<float,2> pan{{0,0}},gainDB{{0,0}};
    int loop=0,end=3840*8,block=256,voiceTrack=0;
};

Stereo run(std::vector<LGNote> notes,int frames,LGSampleBank *melodic,LGSampleBank *pad,const Setup &setup){
    auto *k=lg_create(rate);assert(k);
    std::sort(notes.begin(),notes.end(),[](const LGNote &a,const LGNote &b){return a.tick<b.tick;});
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};
    instruments[0]=melodic;instruments[1]=melodic;pads[0]=pad;
    std::array<LGProjectTrack,2> tracks{{{{setup.gainDB[0],setup.pan[0],1},2,0,0,101},{{setup.gainDB[1],setup.pan[1],1},2,pad?1:0,pad?9:1,102}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,setup.end,setup.loop,1,1,tracks.data(),2,0,0,0,instruments.data(),pads.data()));
    if(setup.callFeel)assert(lg_track_feel(k,setup.feel.data(),int(setup.feel.size()))==1);
    lg_seek(k,0);std::array<float,1> a{},b{};lg_render(k,a.data(),b.data(),1);lg_play(k,1);
    Stereo out{std::vector<float>(size_t(frames)),std::vector<float>(size_t(frames)),{}};
    for(int pos=0;pos<frames;pos+=setup.block){
        const int n=std::min(setup.block,frames-pos);
        lg_render(k,out.l.data()+pos,out.r.data()+pos,n);
        out.voices.push_back(lg_voices(k,setup.voiceTrack));
    }
    for(int i=0;i<frames;i++)assert(std::isfinite(out.l[size_t(i)])&&std::abs(out.l[size_t(i)])<0.98f);
    lg_destroy(k);return out;
}
double peak(const std::vector<float> &v,int from,int to){double p=0;for(int i=std::max(0,from);i<std::min(int(v.size()),to);i++)p=std::max(p,double(std::abs(v[size_t(i)])));return p;}
double rms(const std::vector<float> &v,int from,int to){double s=0;for(int i=from;i<to;i++)s+=double(v[size_t(i)])*v[size_t(i)];return std::sqrt(s/std::max(1,to-from));}
double db(double x){return 20*std::log10(std::max(1e-12,x));}
double maxJump(const std::vector<float> &v){double j=0;for(size_t i=1;i<v.size();i++)j=std::max(j,double(std::abs(v[i]-v[i-1])));return j;}
int frameOf(double seconds){return int(std::lround(seconds*rate));}
LGTrackFeel feel(float release,float fade,float loopRelease){LGTrackFeel f{};f.releaseSeconds=release;f.sameNoteFadeMs=fade;f.loopReleaseSeconds=loopRelease;return f;}
}

int main(){
    auto *tone=sustainedTone(),*pad=ringingPad();assert(tone&&pad);
    // One note of half a second (960 ticks at 120 BPM): note-off at 0.5 s.
    const std::vector<LGNote> one={{0,960,55,100,0,-1,0}};
    const int noteOff=frameOf(0.5),frames=frameOf(1.6);
    // Reference: the 4-cycle RMS just before note-off.
    const auto level=[&](const Stereo &s,double from,double to){return rms(s.l,noteOff+frameOf(from),noteOff+frameOf(to));};

    Setup classic;
    auto plain=run(one,frames,tone,nullptr,classic);
    const double before=level(plain,-0.05,-0.03);
    assert(before>0.05);
    assert(level(plain,0.09,0.11)<1e-6);                                 // classic: gone after 8 ms

    // Piano: 0.6 s.
    Setup piano;piano.callFeel=true;piano.feel={feel(0.6f,40,0.15f)};
    auto released=run(one,frames,tone,nullptr,piano);
    assert(level(released,-0.05,-0.03)==before);                          // identical up to note-off
    for(int i=0;i<noteOff-frameOf(0.008);i++)assert(released.l[size_t(i)]==plain.l[size_t(i)]);   // classic fades in its last 8 ms
    const double at100=db(level(released,0.09,0.11)/before);
    const double pianoEnd=db(peak(released.l,noteOff+frameOf(0.59),noteOff+frameOf(0.62))/peak(plain.l,noteOff-frameOf(0.05),noteOff));
    assert(at100>=-10);
    assert(pianoEnd< -60);
    assert(peak(released.l,noteOff+frameOf(0.601),frames)==0);           // the voice has stopped
    assert(maxJump(released.l)<0.02&&maxJump(released.r)<0.02);
    // The release falls steadily (no bumps): each 10 ms window is quieter than the last.
    double last=1e9;for(int w=0;w<55;w++){const double now=level(released,0.01*w,0.01*w+0.01);assert(now<last*1.001);last=now;}

    // Guitar: 0.25 s.
    Setup guitar=piano;guitar.feel={feel(0.25f,40,0.15f)};
    auto plucked=run(one,frames,tone,nullptr,guitar);
    const double guitar100=db(level(plucked,0.09,0.11)/before);
    const double guitarEnd=db(peak(plucked.l,noteOff+frameOf(0.24),noteOff+frameOf(0.27))/peak(plain.l,noteOff-frameOf(0.05),noteOff));
    assert(guitarEnd< -60&&guitar100< at100);
    assert(peak(plucked.l,noteOff+frameOf(0.251),frames)==0);
    assert(maxJump(plucked.l)<0.02);

    // A repeated pitch: 16ths of 480-tick notes overlap four deep. With the fade a (track, pitch)
    // never holds more than 2 voices; without it the overlap shows.
    std::vector<LGNote> repeats;for(int t=0;t<3840;t+=120)repeats.push_back({t,480,55,100,0,-1,0});
    Setup counted=piano;counted.block=32;
    auto capped=run(repeats,frameOf(2.5),tone,nullptr,counted);
    Setup counted0;counted0.block=32;
    auto overlapping=run(repeats,frameOf(2.5),tone,nullptr,counted0);
    const int cappedMax=*std::max_element(capped.voices.begin(),capped.voices.end());
    const int overlapMax=*std::max_element(overlapping.voices.begin(),overlapping.voices.end());
    assert(cappedMax==2&&overlapMax>=4);
    assert(maxJump(capped.l)<0.02);

    // About 40 ms: the earlier voice is gone 45 ms after the repeat, still there 20 ms after.
    const std::vector<LGNote> twice={{0,1920,55,100,0,-1,0},{960,960,55,100,0,-1,0}};
    auto faded=run(twice,frameOf(1.2),tone,nullptr,counted);
    const auto voicesAt=[&](double seconds){return faded.voices[size_t(frameOf(seconds)/32)];};
    assert(voicesAt(0.4)==1&&voicesAt(0.52)==2&&voicesAt(0.545)==1);
    assert(maxJump(faded.l)<0.02);

    // Stealing: track 0 (hard left, classic) holds 56 notes; track 1 (hard right) fires short
    // notes with a 0.6 s release, more than the 64 voices can hold. Only voices in release are
    // stolen, so the left channel stays exactly what track 0 plays alone.
    std::vector<LGNote> held,busy;
    for(int p=30;p<86;p++)held.push_back({0,3840*2,p,100,0,-1,0});
    busy=held;for(int t=0,i=0;t<3840*2-48;t+=72,i++)busy.push_back({t,48,40+(i*7)%24,100,1,-1,0});
    Setup steal;steal.callFeel=true;steal.feel={LGTrackFeel{},feel(0.6f,0,0.15f)};steal.pan={{-1,1}};steal.gainDB={{-30,-30}};steal.block=32;steal.voiceTrack=-1;
    Setup alone=steal;
    auto both=run(busy,frameOf(3.5),tone,nullptr,steal),solo=run(held,frameOf(3.5),tone,nullptr,alone);
    assert(*std::max_element(both.voices.begin(),both.voices.end())==64);  // the pool saturates
    double leak=0;for(size_t i=0;i<both.l.size();i++)leak=std::max(leak,double(std::abs(both.l[i]-solo.l[i])));
    assert(leak<1e-6);
    assert(rms(both.r,frameOf(1),frameOf(3))>1e-3);

    // A11: the loop seam. A held note ends at the seam (its release starts there) and a pad rings
    // past it. Classic cuts both in 3 ms; with feel they fade over 150 ms, with no click.
    const std::vector<LGNote> seam={{1920,1920,55,100,0,-1,0},{3600,120,36,110,1,0,1}};
    Setup loopClassic;loopClassic.loop=1;loopClassic.end=3840;
    Setup loopFeel=loopClassic;loopFeel.callFeel=true;loopFeel.feel={feel(0.6f,40,0.15f),feel(0,40,0.15f)};
    auto cut=run(seam,frameOf(2.6),tone,pad,loopClassic),eased=run(seam,frameOf(2.6),tone,pad,loopFeel);
    const int seamFrame=frameOf(2.0);
    assert(rms(cut.l,seamFrame+frameOf(0.01),seamFrame+frameOf(0.1))<1e-7);
    const double after=rms(eased.l,seamFrame+frameOf(0.01),seamFrame+frameOf(0.1));
    assert(after>1e-3);
    assert(peak(eased.l,seamFrame+frameOf(0.152),seamFrame+frameOf(0.5))==0);
    assert(maxJump(eased.l)<0.02&&maxJump(eased.r)<0.02);
    // A pad alone (no melodic release): the seam still releases it over 150 ms.
    const std::vector<LGNote> padOnly={{3600,120,36,110,1,0,1}};
    Setup padSeam=loopClassic;padSeam.callFeel=true;padSeam.feel={LGTrackFeel{},feel(0,0,0.15f)};
    auto padEased=run(padOnly,frameOf(2.6),tone,pad,padSeam);
    assert(rms(padEased.l,seamFrame+frameOf(0.01),seamFrame+frameOf(0.05))>1e-3);
    assert(maxJump(padEased.l)<0.02);

    lg_sample_release(tone);lg_sample_release(pad);
    std::printf("Sampler release: piano %.1f dB at +100 ms and %.1f dB at the end of 0.6 s; guitar %.1f dB and %.1f dB at the end of 0.25 s; repeats hold %d voices (%d without feel), the earlier note fades within 45 ms; only releasing voices are stolen (left leak %.1e); the loop seam keeps %.1f dB for 150 ms; every jump < 0.02\n",
        at100,pianoEnd,guitar100,guitarEnd,cappedMax,overlapMax,leak,db(after/before));
}
