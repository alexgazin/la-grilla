// Render stress: P1–P3 (built-in voices, 3–8 tracks, pads and FX), the 58 feel fixture P4, the 59
// LGS3 fixture P5 (release samples, Hermite, a recorded kit with chokes, vibrato, legato, note curves),
// the 59 streaming fixture P6 (48 streams from a .lgs3 cache, every reader pass 20 ms late) and the 60
// audio-lane fixture P7 (8 stereo strips with every stage and both sends, comp seams, ADT doubles,
// harmony clips and 2 vocoders, 32 take streams and 48 instrument streams, reader 20 ms late). 61 · P8: 64 voices,
// 48 streams, 4 hosted slots (a fake AUv3 on each), mastering 2.0 and the render front at once.
#include "GrillaKernel.h"
#include "GrillaFront.h"
#include "GrillaHosted.h"
#include "GrillaMaster2.h"
#include "hosted_common.hpp"
#include "GrillaPack.h"
#include "GrillaStream.h"
#include "GrillaTake.h"
#include <string>
#include <thread>
#include <tuple>
#include <unistd.h>
#include <algorithm>
#include <atomic>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdlib>
#include <iostream>
#include <cstdio>
#include <array>
#include <new>
#include <vector>
static thread_local bool insideRender=false;
static std::atomic<unsigned> renderAllocations{0};
[[gnu::noinline]] void*operator new(std::size_t size){if(insideRender)renderAllocations++;if(auto*p=std::malloc(size?size:1))return p;throw std::bad_alloc();}
[[gnu::noinline]] void*operator new[](std::size_t size){return ::operator new(size);}
[[gnu::noinline]] void operator delete(void*p)noexcept{std::free(p);}[[gnu::noinline]] void operator delete[](void*p)noexcept{std::free(p);}
[[gnu::noinline]] void operator delete(void*p,std::size_t)noexcept{std::free(p);}[[gnu::noinline]] void operator delete[](void*p,std::size_t)noexcept{std::free(p);}
int main(){
 constexpr double rate=48000;constexpr int block=256,seconds=12;
 for(int fixture=1;fixture<=3;fixture++){
  auto*k=lg_create(rate);std::vector<LGNote> notes;const int step=fixture==1?960:fixture==2?240:120,tracks=fixture==1?3:8;
  for(int t=0;t<tracks;t++){lg_preset_version(k,t,2);lg_mix(k,t,-20,float(t%3-1)*0.6f,1);for(int tick=0;tick<64*3840;tick+=step){const bool drum=t==1;notes.push_back({tick,std::min(fixture==1?960:1920,64*3840-tick),48+(tick/step+t)%36,90,t,drum?(tick/step)%16:-1,drum?1:t==2?2:3});}}
  assert(notes.size()<=32768);assert(lg_submit(k,notes.data(),int(notes.size()),123,0,64*3840,1,1));lg_master(k,-6);lg_play(k,1);
  std::vector<float> l(block),r(block);std::vector<double> times;times.reserve(int(rate)*seconds/block+1);float peak=0;
  for(int frame=0;frame<int(rate)*seconds;frame+=block){
   if(fixture==3&&frame%(block*8)==0){for(int i=0;i<16;i++)lg_pad(k,i,100);lg_effects(k,frame%(block*16)?0.8f:-0.8f,0.5f);}
   const auto begin=std::chrono::steady_clock::now();insideRender=true;lg_render(k,l.data(),r.data(),block);insideRender=false;
   times.push_back(std::chrono::duration<double,std::micro>(std::chrono::steady_clock::now()-begin).count());
   for(int i=0;i<block;i++){assert(std::isfinite(l[i])&&std::isfinite(r[i]));peak=std::max({peak,std::abs(l[i]),std::abs(r[i])});}assert(peak<=0.98f);
  }
  assert(lg_overflows(k)==0);assert(renderAllocations==0);lg_panic(k);lg_render(k,l.data(),r.data(),block);for(float f:l)assert(f==0);lg_destroy(k);
  std::sort(times.begin(),times.end());double total=0;for(double t:times)total+=t;
  std::cout<<"{\"fixture\":\"P"<<fixture<<"\",\"hostOnly\":true,\"sampleRate\":"<<rate<<",\"blockFrames\":"<<block<<",\"notes\":"<<notes.size()<<",\"renderedSeconds\":"<<seconds<<",\"meanMicroseconds\":"<<total/times.size()<<",\"p95Microseconds\":"<<times[times.size()*95/100]<<",\"maxMicroseconds\":"<<times.back()<<",\"budgetMicroseconds\":"<<block/rate*1e6<<",\"renderAllocations\":"<<renderAllocations.load()<<",\"peak\":"<<peak<<"}\n";
 }
 // 58 · P4: a strummed guitar in 16ths at 160 BPM (6 strings down, 4 up, ~31 ms per stroke, each
 // string ringing into the next stroke), a piano arpeggio on the pedal (every note held to the
 // chord change), bass, melody, a held pad and a 16th beat, all with feel (release 0.25/0.6 s,
 // same-note fade, velocity curve and tone, per-hit spread, loop-seam release) over a 4-bar loop.
 // Voices stay within 64 (the pedal track within 40) and rendering never allocates.
 {
  constexpr int bpm=160,bar=3840,bars=4,stroke=240;
  // A decaying harmonic tone every 6 semitones, 1.5 s per zone at 32 kHz (like the factory banks).
  std::vector<int16_t> pcm;std::vector<LGSampleZone> zones;
  for(int pitch=36;pitch<=96;pitch+=6){
   const int offset=int(pcm.size()),frames=48000;const double f=440*std::pow(2.0,(pitch-69)/12.0);
   for(int i=0;i<frames;i++){const double t=i/32000.0;double x=0;for(int h=1;h<=6;h++)if(f*h<15000)x+=std::sin(2*3.14159265358979*f*h*t)/h;pcm.push_back(int16_t(7000*x*std::exp(-2.5*t)*std::min(1.0,(frames-i)/640.0)));}
   zones.push_back({pitch,offset,frames,0});
  }
  auto*bank=lg_sample_create(32000,zones.data(),int(zones.size()),pcm.data(),int(pcm.size()));assert(bank);
  const int shapes[4][6]={{48,52,55,60,64,67},{43,47,50,55,59,67},{45,52,57,60,64,69},{41,48,53,57,60,65}};
  std::vector<LGNote> notes;
  for(int b=0;b<bars;b++){
   const int start=b*bar;const auto &shape=shapes[b];
   for(int s16=0;s16<16;s16++){
    const int t=start+s16*stroke;const bool down=s16%2==0;
    for(int i=0;i<(down?6:4);i++){const int string=down?i:5-i;notes.push_back({t+i*16,stroke+40,shape[string],down?100-i*3:72-i*2,0,-1,0});}
    notes.push_back({t,120,42,s16%4==0?96:64,1,2,1});
    if(s16%4==0)notes.push_back({t,240,36,s16%8==0?112:100,1,s16%8==0?0:1,1});
    // The pedal: the arpeggio's notes all hold to the chord change.
    const int arp[8]={0,2,3,4,5,4,3,2};notes.push_back({t,start+bar-t,shape[arp[s16%8]]+12,70+(s16%4)*6,3,-1,0});
    if(s16%2==0){notes.push_back({t,stroke*2-20,shape[0]-12,96,2,-1,2});notes.push_back({t,stroke*2,shape[(s16/2)%6]+24,84,4,-1,3});}
   }
   for(int i=2;i<5;i++)notes.push_back({start,bar,shape[i],76,5,-1,0});
  }
  std::sort(notes.begin(),notes.end(),[](const LGNote&a,const LGNote&b){return a.tick<b.tick;});
  auto*k=lg_create(rate);
  std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};for(int t:{0,2,3,4})instruments[size_t(t)]=bank;
  std::array<LGProjectTrack,6> tracks{{{{-12,-0.3f,1},2,0,0,401},{{-12,0,1},2,1,9,402},{{-12,0,1},2,2,1,403},{{-12,0.3f,1},2,0,2,404},{{-14,0.1f,1},2,3,3,405},{{-18,0,1},3,0,4,406}}};
  assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),bpm,0,bars*bar,1,1,1,tracks.data(),6,-6,0,0,instruments.data(),pads.data()));
  const auto feelOf=[](float release,float tone){LGTrackFeel f{};f.releaseSeconds=release;f.sameNoteFadeMs=40;f.velocityCurve=1.8f;f.velocityTone=tone;f.pitchCents=5;f.gainDB=1.5f;f.toneSpread=0.1f;f.loopReleaseSeconds=0.15f;return f;};
  std::array<LGTrackFeel,6> feel{{feelOf(0.25f,1),feelOf(0,0.5f),feelOf(0.25f,0.8f),feelOf(0.6f,1),feelOf(0.25f,1),feelOf(0,1)}};
  for(size_t t=0;t<feel.size();t++)feel[t].identity=401+t;
  assert(lg_track_feel(k,feel.data(),int(feel.size())));
  lg_play(k,1);
  std::vector<float> l(block),r(block);std::vector<double> times;times.reserve(int(rate)*seconds/block+1);float peak=0;int voices=0,pedal=0,guitar=0;
  renderAllocations=0;
  for(int frame=0;frame<int(rate)*seconds;frame+=block){
   const auto begin=std::chrono::steady_clock::now();insideRender=true;lg_render(k,l.data(),r.data(),block);insideRender=false;
   times.push_back(std::chrono::duration<double,std::micro>(std::chrono::steady_clock::now()-begin).count());
   voices=std::max(voices,lg_voices(k,-1));pedal=std::max(pedal,lg_voices(k,3));guitar=std::max(guitar,lg_voices(k,0));
   for(int i=0;i<block;i++){assert(std::isfinite(l[i])&&std::isfinite(r[i]));peak=std::max({peak,std::abs(l[i]),std::abs(r[i])});}assert(peak<=0.98f);
  }
  assert(lg_overflows(k)==0);assert(renderAllocations==0);
  assert(voices<=64&&pedal<=40&&pedal>8&&guitar>6);
  lg_panic(k);lg_render(k,l.data(),r.data(),block);for(float f:l)assert(f==0);lg_destroy(k);lg_sample_release(bank);
  std::sort(times.begin(),times.end());double total=0;for(double t:times)total+=t;
  std::cout<<"{\"fixture\":\"P4\",\"hostOnly\":true,\"sampleRate\":"<<rate<<",\"blockFrames\":"<<block<<",\"notes\":"<<notes.size()<<",\"renderedSeconds\":"<<seconds<<",\"meanMicroseconds\":"<<total/times.size()<<",\"p95Microseconds\":"<<times[times.size()*95/100]<<",\"maxMicroseconds\":"<<times.back()<<",\"budgetMicroseconds\":"<<block/rate*1e6<<",\"renderAllocations\":"<<renderAllocations.load()<<",\"peak\":"<<peak<<",\"maxVoices\":"<<voices<<",\"pedalVoices\":"<<pedal<<",\"strumVoices\":"<<guitar<<"}\n";
 }
 // 59 · P5: LGS3 banks with every new path at once over a 16-bar loop at 140 BPM: a Hermite piano
 // with release zones (feel release 0.6 s), a recorded kit (2 layers × 2 variants per pad) whose
 // closed hat chokes the open hat with a 25 ms fade and a choke group, a mono bass with portamento,
 // a lead with vibrato and a bend curve on every note, mono strings with legato crossfades and a
 // synth. Voices stay within 64 and rendering never allocates.
 {
  constexpr int bpm=140,bar=3840,bars=16;
  std::vector<LGSampleZone3> zones;int32_t total=0;
  const auto add=[&](int pitch,int top,int variant,int kind,int frames){LGSampleZone3 z{};z.pitch=pitch;z.velocityTop=top;z.variant=variant;z.kind=kind;z.offset=total;z.frames=frames;z.residentFrames=frames;zones.push_back(z);total+=frames;};
  for(int p=36;p<=96;p+=3){add(p,64,0,0,48000);add(p,127,0,0,48000);}
  for(int p=36;p<=96;p+=3)add(p,127,0,1,9600);
  int16_t *pcm=nullptr;auto*piano=lg_sample_alloc_v3(32000,zones.data(),int32_t(zones.size()),total,LG_V3_HERMITE,&pcm);assert(piano&&pcm);
  for(const auto &z:zones){const double f=440*std::pow(2.0,(z.pitch-69)/12.0)*(z.kind?3:1);for(int i=0;i<z.frames;i++){const double t=i/32000.0;pcm[size_t(z.offset+i)]=int16_t(7000*(std::sin(2*3.14159265358979*f*t)+(z.velocityTop>64?0.3*std::sin(4*3.14159265358979*f*t):0))*std::exp(-(z.kind?12:2.5)*t)*std::min(1.0,(z.frames-i)/320.0));}}
  assert(lg_sample_seal(piano)==1);
  std::vector<LGSampleZone3> kitZones;total=0;
  for(int pad=0;pad<16;pad++)for(int top:{80,127})for(int v=0;v<2;v++){LGSampleZone3 z{};z.pitch=pad;z.velocityTop=top;z.variant=v;z.offset=total;z.frames=19200;z.residentFrames=19200;kitZones.push_back(z);total+=19200;}
  auto*kit=lg_sample_alloc_v3(48000,kitZones.data(),int32_t(kitZones.size()),total,LG_V3_KIT,&pcm);assert(kit&&pcm);
  {uint32_t noise=0x2545F491u;for(int i=0;i<total;i++){noise^=noise<<13;noise^=noise>>17;noise^=noise<<5;pcm[size_t(i)]=int16_t(int32_t(noise%16000)-8000);}}
  assert(lg_sample_seal(kit)==1);
  const int chords[4][4]={{48,52,55,60},{43,47,50,55},{45,48,52,57},{41,45,48,53}};
  std::vector<LGNote> notes;std::vector<LGNoteCurve> curves;std::vector<LGCurvePoint> points;
  for(int b=0;b<bars;b++){
   const int start=b*bar;const auto &c=chords[b%4];
   for(int e=0;e<8;e++){const int t=start+e*480;
    notes.push_back({t,600,c[e%4]+12,70+e*5,0,-1,0});                                  // piano arpeggio, overlapping
    notes.push_back({t,120,36,100,1,e%2?2:3,1});if(e%4==0)notes.push_back({t,240,36,110,1,0,1});if(e%4==2)notes.push_back({t,240,38,100,1,1,1});
    notes.push_back({t,520,c[0]-12+(e%2)*7,96,2,-1,2});                                 // overlapping: portamento
    notes.push_back({t,500,c[(e+1)%4]+24,88,3,-1,3});                                   // lead with curves
   }
   for(int i=0;i<4;i++)notes.push_back({start+i*960,1000,c[i]+12,76,4,-1,0});           // legato strings
   notes.push_back({start,bar,c[0],70,5,-1,0});notes.push_back({start,bar,c[2],70,5,-1,0});
  }
  std::sort(notes.begin(),notes.end(),[](const LGNote&a,const LGNote&b){return a.tick<b.tick;});
  for(const auto &n:notes)if(n.track==3){const int first=int(points.size());points.push_back({0,0,0});points.push_back({0.05f,-100,0});points.push_back({0.15f,0,0});points.push_back({0.3f,30,-3});curves.push_back({3,n.tick,n.pitch,first,4,6,20,0.1f});}
  std::sort(curves.begin(),curves.end(),[](const LGNoteCurve&a,const LGNoteCurve&b){return std::make_tuple(a.track,a.tick,a.pitch)<std::make_tuple(b.track,b.tick,b.pitch);});
  curves.erase(std::unique(curves.begin(),curves.end(),[](const LGNoteCurve&a,const LGNoteCurve&b){return a.track==b.track&&a.tick==b.tick&&a.pitch==b.pitch;}),curves.end());
  auto*k=lg_create(rate);
  std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};for(int t:{0,2,3,4})instruments[size_t(t)]=piano;pads.fill(kit);
  std::array<LGProjectTrack,6> tracks{{{{-12,-0.3f,1},2,0,0,501},{{-12,0,1},2,1,9,502},{{-12,0,1},2,2,1,503},{{-12,0.3f,1},2,3,2,504},{{-14,0.1f,1},2,0,3,505},{{-18,0,1},3,0,4,506}}};
  assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),bpm,0,bars*bar,1,1,1,tracks.data(),6,-6,0,0,instruments.data(),pads.data()));
  LGSynthPatch patch{1,0.5f,0.4f,0.02f,0.3f,0.5f,0.4f};assert(lg_synth(k,5,&patch));
  std::array<LGTrackFeel,6> feel{};feel[0].releaseSeconds=0.6f;feel[0].sameNoteFadeMs=40;feel[0].velocityCurve=1.2f;feel[0].velocityTone=1;feel[1].sameNoteFadeMs=40;feel[1].pitchCents=5;feel[1].gainDB=1.5f;
  for(size_t t=0;t<feel.size();t++)feel[t].identity=501+t;
  assert(lg_track_feel(k,feel.data(),int(feel.size())));
  std::array<LGTrackExpression,6> expression{};expression[0].releaseGainDB=-6;expression[1].chokeFadeMs=25;
  expression[2].mono=1;expression[2].legatoSeconds=0.05f;expression[2].portamentoSeconds=0.06f;
  expression[3].vibratoCents=25;expression[3].vibratoRateHz=5.5f;expression[3].vibratoDelaySeconds=0.2f;expression[3].tremoloDB=0.5f;
  expression[4].mono=1;expression[4].legatoSeconds=0.08f;expression[4].attackSkipSeconds=0.06f;
  assert(lg_track_expression(k,expression.data(),6));
  LGTrackDynamics dynamics[2]{};dynamics[1].choke[2]=1;dynamics[1].choke[3]=1;dynamics[1].choke[10]=2;dynamics[1].choke[11]=2;assert(lg_dynamics(k,dynamics,2,0,-1));
  assert(lg_note_curves(k,curves.data(),int(curves.size()),points.data(),int(points.size()),1));
  lg_play(k,1);
  std::vector<float> l(block),r(block);std::vector<double> times;times.reserve(int(rate)*seconds/block+1);float peak=0;int voices=0;
  renderAllocations=0;
  for(int frame=0;frame<int(rate)*seconds;frame+=block){
   const auto begin=std::chrono::steady_clock::now();insideRender=true;lg_render(k,l.data(),r.data(),block);insideRender=false;
   times.push_back(std::chrono::duration<double,std::micro>(std::chrono::steady_clock::now()-begin).count());
   voices=std::max(voices,lg_voices(k,-1));
   for(int i=0;i<block;i++){assert(std::isfinite(l[i])&&std::isfinite(r[i]));peak=std::max({peak,std::abs(l[i]),std::abs(r[i])});}assert(peak<=0.98f);
  }
  assert(lg_overflows(k)==0&&renderAllocations==0&&voices<=64&&voices>8&&peak>0.01f);
  lg_panic(k);lg_render(k,l.data(),r.data(),block);for(float f:l)assert(f==0);lg_destroy(k);lg_sample_release(piano);lg_sample_release(kit);
  std::sort(times.begin(),times.end());double total2=0;for(double t:times)total2+=t;
  std::cout<<"{\"fixture\":\"P5\",\"hostOnly\":true,\"sampleRate\":"<<rate<<",\"blockFrames\":"<<block<<",\"notes\":"<<notes.size()<<",\"curves\":"<<curves.size()<<",\"renderedSeconds\":"<<seconds<<",\"meanMicroseconds\":"<<total2/times.size()<<",\"p95Microseconds\":"<<times[times.size()*95/100]<<",\"maxMicroseconds\":"<<times.back()<<",\"budgetMicroseconds\":"<<block/rate*1e6<<",\"renderAllocations\":"<<renderAllocations.load()<<",\"peak\":"<<peak<<",\"maxVoices\":"<<voices<<"}\n";
 }
 // 59 · P6: 48 streams from a .lgs3 cache with every reader pass 20 ms late, in real time like the
 // audio callback: 0 underruns (the A4 QA gate) and no allocation in render.
 {
  char folderTemplate[]="/tmp/grilla-stress-XXXXXX";const char *made=mkdtemp(folderTemplate);assert(made);
  const std::string path=std::string(made)+"/stress.lgs3";
  {
   LGPackWriter *w=lg_pack_write_begin(path.c_str(),48000,1,16,200,0);assert(w);std::vector<int16_t> zone(192000);
   for(int z=0;z<16;z++){LGSampleZone3 x{};x.pitch=36+4*z;x.velocityTop=127;x.frames=192000;const double f=440*std::pow(2.0,(x.pitch-69)/12.0);
    for(int i=0;i<x.frames;i++)zone[size_t(i)]=int16_t(7000*std::sin(2*3.14159265358979*f*i/48000.0)*std::exp(-0.4*i/48000.0)*std::min(1.0,(x.frames-i)/480.0));
    assert(lg_pack_write_zone(w,&x,zone.data(),x.frames,1)==1);}
   char hex[65];assert(lg_pack_write_end(w,hex)==1);
  }
  auto*bank=lg_pack_load(path.c_str(),0);assert(bank);
  std::vector<LGNote> notes;for(int i=0;i<48;i++)notes.push_back({i*20,7000,36+i,64+i,0,-1,0});
  auto*k=lg_create(rate);assert(lg_stream_config(k,48,32768,8192)&&lg_stream_start(k,1)&&lg_stream_debug(k,20000,0));
  std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=bank;
  std::array<LGProjectTrack,1> tracks={{{{-18,0,1},2,0,0,601}}};
  assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840*16,0,1,1,tracks.data(),1,-6,0,0,instruments.data(),pads.data()));
  lg_play(k,1);
  constexpr int streamSeconds=4;std::vector<float> l(block),r(block);std::vector<double> times;float peak=0;
  renderAllocations=0;const auto start=std::chrono::steady_clock::now();
  for(int frame=0;frame<int(rate)*streamSeconds;frame+=block){
   const auto begin=std::chrono::steady_clock::now();insideRender=true;lg_render(k,l.data(),r.data(),block);insideRender=false;
   times.push_back(std::chrono::duration<double,std::micro>(std::chrono::steady_clock::now()-begin).count());
   for(int i=0;i<block;i++){assert(std::isfinite(l[i]));peak=std::max(peak,std::abs(l[i]));}
   std::this_thread::sleep_until(start+std::chrono::duration<double>((frame+block)/rate));
  }
  LGStreamStats stats{};assert(lg_stream_stats(k,&stats)==1);
  assert(stats.underruns==0&&stats.requests==48&&stats.peak==48&&renderAllocations==0&&peak>0.01f);
  lg_destroy(k);lg_sample_release(bank);unlink(path.c_str());rmdir(made);
  std::sort(times.begin(),times.end());double total=0;for(double t:times)total+=t;
  std::cout<<"{\"fixture\":\"P6\",\"hostOnly\":true,\"sampleRate\":"<<rate<<",\"blockFrames\":"<<block<<",\"streams\":"<<stats.peak<<",\"readDelayMs\":20,\"renderedSeconds\":"<<streamSeconds<<",\"meanMicroseconds\":"<<total/times.size()<<",\"p95Microseconds\":"<<times[times.size()*95/100]<<",\"maxMicroseconds\":"<<times.back()<<",\"underruns\":"<<stats.underruns<<",\"worstMarginMs\":"<<stats.worstMarginMs<<",\"bytesRead\":"<<stats.bytesRead<<",\"renderAllocations\":"<<renderAllocations.load()<<"}\n";
 }
 // 60 · P7: the vocal-studio worst case in real time with every reader pass 20 ms late: 8 stereo lanes
 // with the whole strip (high-pass, 4-band EQ, de-esser, compressor, saturation, room and delay sends),
 // each playing a comp of takes with equal-power seams, ADT doubles on two lanes, 3 harmony clips and a
 // vocoder on two lanes and the live tune on two more (once group T's LiveTune.hpp is merged), from 32 take
 // streams, next to 48 instrument streams. 0 underruns, no allocation in render, and the blocks stay
 // within their 5.3 ms budget at 256 frames (p95; the worst is printed: a loaded runner can preempt).
 {
  char folderTemplate[]="/tmp/grilla-stress-takes-XXXXXX";const char *made=mkdtemp(folderTemplate);assert(made);
  std::vector<std::string> paths;
  for(int t=0;t<12;t++){
   const std::string path=std::string(made)+"/take"+std::to_string(t)+".caf";
   LGTakeWriter *w=lg_take_write_begin(path.c_str(),48000,t%3==0?1:2);assert(w);
   const int channels=t%3==0?1:2;std::vector<float> block(size_t(4800*channels));
   for(int tenth=0;tenth<100;tenth++){
    for(int i=0;i<4800;i++){const double x=(tenth*4800+i)/48000.0;const double v=0.3*std::sin(2*3.14159265358979*(180+40*t)*x)*(0.6+0.4*std::sin(2*3.14159265358979*3*x))+0.05*std::sin(2*3.14159265358979*6500*x);for(int c=0;c<channels;c++)block[size_t(i*channels+c)]=float(c?-v:v);}
    assert(lg_take_write(w,block.data(),4800)==1);
   }
   char hex[65];assert(lg_take_write_end(w,hex)==1);paths.push_back(path);
  }
  const std::string pack=std::string(made)+"/stress.lgs3";
  {
   LGPackWriter *w=lg_pack_write_begin(pack.c_str(),48000,1,16,200,0);assert(w);std::vector<int16_t> zone(192000);
   for(int z=0;z<16;z++){LGSampleZone3 x{};x.pitch=36+4*z;x.velocityTop=127;x.frames=192000;const double f=440*std::pow(2.0,(x.pitch-69)/12.0);
    for(int i=0;i<x.frames;i++)zone[size_t(i)]=int16_t(6000*std::sin(2*3.14159265358979*f*i/48000.0)*std::exp(-0.3*i/48000.0)*std::min(1.0,(x.frames-i)/480.0));
    assert(lg_pack_write_zone(w,&x,zone.data(),x.frames,1)==1);}
   char hex[65];assert(lg_pack_write_end(w,hex)==1);
  }
  auto*bank=lg_pack_load(pack.c_str(),0);assert(bank);
  std::vector<LGNote> notes;for(int i=0;i<48;i++)notes.push_back({i*20,7000,36+i,64+i/2,0,-1,0});
  auto*k=lg_create(rate);
  assert(lg_stream_config(k,48,32768,8192)&&lg_take_stream_config(k,48,16384,4096)&&lg_stream_start(k,1)&&lg_stream_debug(k,20000,0));
  std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=bank;
  std::array<LGProjectTrack,2> tracks={{{{-24,0,1},2,0,0,701},{{-61,0,1},2,0,1,702}}};
  for(int c=0;c<8;c++)notes.push_back({c*1920,1900,48+c%4,90,1,-1,0});   // the vocoders' source track (silent)
  std::sort(notes.begin(),notes.end(),[](const LGNote&a,const LGNote&b){return a.tick<b.tick;});
  assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840*16,0,1,1,tracks.data(),2,-6,0,0,instruments.data(),pads.data()));
  std::vector<LGTakeFile*> files;for(const auto &path:paths){files.push_back(lg_take_open(path.c_str(),nullptr));assert(files.back());}
  std::vector<LGAudioClip2> clips;std::vector<LGTakeFile*> clipTakes;
  // Each lane: a lead take, its ADT double from another stretch, and an overdub comped from two takes with a
  // 10 ms equal-power seam at 1 s: 4 streams a lane at the seam, plus 3 harmony clips on lane 0.
  // Every clip reads its own stretch (another take, or 1.5 s apart): 4 streams a lane, 3 on lane 0 more.
  for(int lane=0;lane<8;lane++){
   LGAudioClip2 lead{};lead.lane=lane;lead.startTick=0;lead.endTick=3840*3;lead.offsetSeconds=0;lead.pan=-0.4f;lead.fadeShape=1;
   clips.push_back(lead);clipTakes.push_back(files[size_t(lane)]);
   LGAudioClip2 twin=lead;twin.offsetSeconds=1.5;twin.adtCents=12;twin.adtDelayMs=22;twin.seed=99+uint64_t(lane);twin.pan=0.4f;
   clips.push_back(twin);clipTakes.push_back(files[size_t((lane+4)%12)]);
   for(int part=0;part<2;part++){
    LGAudioClip2 c{};c.lane=lane;c.startTick=part?1910:0;c.endTick=part?3840*3:1930;c.offsetSeconds=part?4.5:3.0;
    c.fadeInSeconds=part?0.01f:0;c.fadeOutSeconds=part?0:0.01f;c.fadeShape=1;c.pan=float(lane%3-1)*0.3f;
    clips.push_back(c);clipTakes.push_back(files[size_t(part?lane:(lane+8)%12)]);
   }
  }
  for(int h=0;h<3;h++){LGAudioClip2 c{};c.lane=0;c.startTick=480*h;c.endTick=3840*3;c.offsetSeconds=6.0+h*0.2;c.gainDB=-6;c.pan=float(h-1)*0.5f;clips.push_back(c);clipTakes.push_back(files[size_t(9+h)]);}
  std::array<LGAudioLane,8> lanes{};
  for(int l=0;l<8;l++){
   auto &x=lanes[size_t(l)];x.gainDB=-6;x.pan=float(l-4)*0.2f;x.audible=1;x.stereo=1;x.highPassHz=90;
   x.eq[0]={1,300,-2,1};x.eq[1]={1,3500,2.5f,1};x.eq[2]={3,10000,3,0.7f};x.eq[3]={5,16000,0,0.7f};
   x.deessHz=6500;x.deessThresholdDB=-30;x.deessMaxDB=8;x.compThresholdDB=-22;x.compRatio=4;x.compAttackMs=3;x.compReleaseMs=100;x.compKneeDB=6;x.compMakeupDB=4;
   x.saturation=0.15f;x.sendRoom=0.15f;x.sendDelay=0.08f;
  }
  assert(lg_audio_submit2(k,clips.data(),nullptr,clipTakes.data(),int(clips.size()),lanes.data(),8)==1);
  for(auto *f:files)lg_take_close(f);
  LGVocoder v{};v.enabled=1;v.mode=0;v.bands=24;v.carrier=0;v.sourceTrack=1;v.wave=2;v.sibilance=0.5f;v.mix=0.7f;v.attackMs=5;v.releaseMs=40;v.fixedPitch=48;
  assert(lg_audio_vocoder(k,6,&v));v.mode=1;assert(lg_audio_vocoder(k,7,&v));
  int tunedLanes=0;
#if __has_include("LiveTune.hpp")
  tunedLanes=2;
  // Two tuned lanes (group T's insert, when merged): a scale and chord-follow, natural speed.
  {LGLiveTune tune{};tune.enabled=1;tune.applyOnPlayback=1;tune.applyOnMonitor=1;tune.pitchClassMask=0xAB5;tune.retuneMs=60;tune.keepVibrato=0.5f;tune.minHz=100;tune.maxHz=800;tune.mix=1;tune.referenceHz=440;
   assert(lg_audio_tune(k,4,&tune)==1);tune.followChords=1;assert(lg_audio_tune(k,5,&tune)==1);
   const LGTuneChord chords[2]={{0,7680,0x091},{7680,7680,0x0A4}};assert(lg_tune_chords(k,chords,2,1)==1);}
#endif
  assert(lg_space(k,1));
  lg_play(k,1);
  constexpr int laneSeconds=4;std::vector<float> l(block),r(block);std::vector<double> times;float peak=0;
  renderAllocations=0;const auto start=std::chrono::steady_clock::now();
  for(int frame=0;frame<int(rate)*laneSeconds;frame+=block){
   const auto begin=std::chrono::steady_clock::now();insideRender=true;lg_render(k,l.data(),r.data(),block);insideRender=false;
   times.push_back(std::chrono::duration<double,std::micro>(std::chrono::steady_clock::now()-begin).count());
   for(int i=0;i<block;i++){assert(std::isfinite(l[i])&&std::isfinite(r[i]));peak=std::max({peak,std::abs(l[i]),std::abs(r[i])});}
   std::this_thread::sleep_until(start+std::chrono::duration<double>((frame+block)/rate));
  }
  LGStreamStats stats{};LGTakeStreamStats takeStats{};LGRenderLoad load{};
  assert(lg_stream_stats(k,&stats)==1&&lg_take_stream_stats(k,&takeStats)==1&&lg_render_load(k,&load,0)==1);
  std::fprintf(stderr,"P7 lanes: sampler underruns %d peak %d; takes underruns %d peak %d; render allocations %d; peak %.3f; sampler margin %.1f ms; take prime waits %d late %d\n",
               int(stats.underruns),int(stats.peak),int(takeStats.underruns),int(takeStats.peak),int(renderAllocations),double(peak),double(stats.worstMarginMs),int(takeStats.primeWaits),int(takeStats.primeLate));
  assert(stats.underruns==0&&stats.peak==48&&takeStats.underruns==0&&takeStats.peak>=32&&takeStats.peak<=48&&renderAllocations==0&&peak>0.01f);
  std::sort(times.begin(),times.end());double total=0;for(double t:times)total+=t;
  const double budget=block/rate*1e6;
  assert(times[times.size()*95/100]<budget&&total/times.size()<budget/2);
  lg_destroy(k);lg_sample_release(bank);
  for(const auto &path:paths){unlink(path.c_str());}
  unlink(pack.c_str());rmdir(made);
  std::cout<<"{\"fixture\":\"P7\",\"hostOnly\":true,\"sampleRate\":"<<rate<<",\"blockFrames\":"<<block<<",\"lanes\":8,\"clips\":"<<clips.size()<<",\"takeStreams\":"<<takeStats.peak<<",\"instrumentStreams\":"<<stats.peak<<",\"vocoders\":2,\"tunedLanes\":"<<tunedLanes<<",\"readDelayMs\":20,\"renderedSeconds\":"<<laneSeconds<<",\"meanMicroseconds\":"<<total/times.size()<<",\"p95Microseconds\":"<<times[times.size()*95/100]<<",\"maxMicroseconds\":"<<times.back()<<",\"budgetMicroseconds\":"<<budget<<",\"takeUnderruns\":"<<takeStats.underruns<<",\"instrumentUnderruns\":"<<stats.underruns<<",\"primeWaits\":"<<takeStats.primeWaits<<",\"renderAllocations\":"<<renderAllocations.load()<<",\"worstRatio\":"<<load.worstRatio<<",\"peak\":"<<peak<<"}\n";
 }
 // 61 · P8: everything a build-61 song can ask of the render thread at once, in real time with every reader pass
 // 20 ms late: 48 instrument streams on track 0, built-in chords and a beat on tracks 1–3 (64 voices with the
 // streams), 4 hosted slots on tracks 4–7 (latencies 0/128/512/1,000: D = 1,128) playing 16ths and chords through a
 // fake AUv3, mastering 2.0 asked for (engaged once group M's stage lands), the render front in practice mode
 // (engaged once group P's lands). 0 allocations, no overflow, no underrun, nothing dropped, p95 within budget.
 {
  char folderTemplate[]="/tmp/grilla-stress-hosted-XXXXXX";const char *made=mkdtemp(folderTemplate);assert(made);
  const std::string path=std::string(made)+"/stress.lgs3";
  {
   LGPackWriter *w=lg_pack_write_begin(path.c_str(),48000,1,16,200,0);assert(w);std::vector<int16_t> zone(192000);
   for(int z=0;z<16;z++){LGSampleZone3 x{};x.pitch=36+4*z;x.velocityTop=127;x.frames=192000;const double f=440*std::pow(2.0,(x.pitch-69)/12.0);
    for(int i=0;i<x.frames;i++)zone[size_t(i)]=int16_t(5000*std::sin(2*3.14159265358979*f*i/48000.0)*std::exp(-0.3*i/48000.0)*std::min(1.0,(x.frames-i)/480.0));
    assert(lg_pack_write_zone(w,&x,zone.data(),x.frames,1)==1);}
   char hex[65];assert(lg_pack_write_end(w,hex)==1);
  }
  auto*bank=lg_pack_load(path.c_str(),0);assert(bank);
  std::vector<LGNote> notes;for(int i=0;i<48;i++)notes.push_back({i*20,7000,36+i,64+i/2,0,-1,0});
  for(int tick=0;tick<16*3840;tick+=240){
   for(int c=0;c<3;c++)notes.push_back({tick,480,55+c*4+(tick/3840)%5,70,1,-1,0});
   notes.push_back({tick,120,36,100,2,(tick/240)%8,1});notes.push_back({tick,220,40+(tick/480)%12,90,3,-1,2});
   for(int t=4;t<8;t++){notes.push_back({tick,200,48+t*3+(tick/240)%12,90,t,-1,0});if(tick%960==0)for(int c=1;c<4;c++)notes.push_back({tick,900,48+t*3+c*4,70,t,-1,0});}
  }
  std::sort(notes.begin(),notes.end(),[](const LGNote&a,const LGNote&b){return a.tick<b.tick;});
  auto*k=lg_create(rate);assert(lg_stream_config(k,48,32768,8192)&&lg_stream_start(k,1)&&lg_stream_debug(k,20000,0));
  std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=bank;
  std::array<LGProjectTrack,8> tracks{};
  for(int t=0;t<8;t++)tracks[size_t(t)]={{t==0?-18.f:-14.f,float(t%3-1)*0.4f,1},2,t==2?1:t==3?2:0,t,uint64_t(801+t)};
  assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,16*3840,1,1,1,tracks.data(),8,-6,0,0,instruments.data(),pads.data()));
  LGTrackDynamics dynamics[8]{};dynamics[4].sidechainDB=6;dynamics[5].reverbSend=0.3f;dynamics[6].drive=0.2f;assert(lg_dynamics(k,dynamics,8,1,-1));
  assert(lg_space(k,2)&&lg_glue(k,1));
  const int latency[4]={0,128,512,1000};std::vector<std::unique_ptr<hostedtest::Fake>> fakes;
  for(int s=0;s<4;s++){fakes.push_back(std::make_unique<hostedtest::Fake>(rate,latency[s],hostedtest::Fake::Sine));assert(lg_hosted_attach(k,s,uint64_t(805+s),latency[s],2400,hostedtest::render,fakes.back().get()));}
  LGMaster2 master{};master.lowHz=200;master.highHz=3000;for(int b=0;b<3;b++){master.thresholdDB[b]=-3;master.ratio[b]=2;master.attackMs[b]=10;master.releaseMs[b]=120;}
  master.width=1.1f;master.bassMono=1;master.gainDB=2;master.ceilingDBTP=-1;master.enabled=1;
  const int mastered=lg_master2(k,&master);   // 1 once group M's stage is merged; refused by the step-0 stub
  auto*front=lg_render_front_create(rate,4096);assert(front);
  const int practising=lg_render_front_practice(front,0.85f,0,0,0);   // 1 once group P's front is merged
  std::vector<float> l(block),r(block);
  for(int i=0;i<16;i++)lg_render_front_render(front,k,nullptr,0,0,l.data(),r.data(),block);   // stopped: the slots start
  assert(lg_hosted_compensation(k)==1128);
  lg_play(k,1);
  constexpr int hostedSeconds=4;std::vector<double> times;float peak=0;int voices=0;
  renderAllocations=0;const auto start=std::chrono::steady_clock::now();
  for(int frame=0;frame<int(rate)*hostedSeconds;frame+=block){
   const auto begin=std::chrono::steady_clock::now();insideRender=true;lg_render_front_render(front,k,nullptr,0,0,l.data(),r.data(),block);insideRender=false;
   times.push_back(std::chrono::duration<double,std::micro>(std::chrono::steady_clock::now()-begin).count());
   voices=std::max(voices,lg_voices(k,-1));
   for(int i=0;i<block;i++){assert(std::isfinite(l[i])&&std::isfinite(r[i]));peak=std::max({peak,std::abs(l[i]),std::abs(r[i])});}
   std::this_thread::sleep_until(start+std::chrono::duration<double>((frame+block)/rate));
  }
  LGStreamStats stats{};assert(lg_stream_stats(k,&stats)==1);
  uint64_t calls=0,events=0,dropped=0,failures=0;uint32_t worstCall=0;
  for(int s=0;s<4;s++){LGHostedStats h{};assert(lg_hosted_stats(k,s,&h));calls+=h.calls;events+=h.events;dropped+=h.dropped;failures+=h.failures;worstCall=std::max(worstCall,h.worstMicroseconds);}
  assert(renderAllocations==0&&lg_overflows(k)==0&&stats.underruns==0&&stats.peak==48&&dropped==0&&failures==0&&peak>0.01f&&voices>=60);
  // Every slot renders all along (112 events each). With group P's practice front at 0.85 the kernel (and so each
  // slot) renders 0.85 of the output frames.
  const double kernelSeconds=hostedSeconds*(practising==1?0.85:1.0);
  assert(calls>=4*uint64_t(rate*kernelSeconds/128)-16&&events>400);
  std::sort(times.begin(),times.end());double total=0;for(double t:times)total+=t;
  const double budget=block/rate*1e6;
  assert(times[times.size()*95/100]<budget);
  lg_render_front_destroy(front);lg_destroy(k);lg_sample_release(bank);unlink(path.c_str());rmdir(made);
  std::cout<<"{\"fixture\":\"P8\",\"hostOnly\":true,\"sampleRate\":"<<rate<<",\"blockFrames\":"<<block<<",\"voices\":"<<voices<<",\"instrumentStreams\":"<<stats.peak<<",\"hostedSlots\":4,\"compensationFrames\":1128,\"hostedCalls\":"<<calls<<",\"hostedEvents\":"<<events<<",\"worstHostedCallMicroseconds\":"<<worstCall<<",\"master2\":"<<mastered<<",\"practice\":"<<practising<<",\"readDelayMs\":20,\"renderedSeconds\":"<<hostedSeconds<<",\"meanMicroseconds\":"<<total/times.size()<<",\"p95Microseconds\":"<<times[times.size()*95/100]<<",\"maxMicroseconds\":"<<times.back()<<",\"budgetMicroseconds\":"<<budget<<",\"underruns\":"<<stats.underruns<<",\"renderAllocations\":"<<renderAllocations.load()<<",\"peak\":"<<peak<<"}\n";
 }
}
