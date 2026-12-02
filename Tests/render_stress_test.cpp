// Render stress: P1–P3 (built-in voices, 3–8 tracks, pads and FX), the 58 feel fixture P4, the 59
// LGS3 fixture P5 (release samples, Hermite, a recorded kit with chokes, vibrato, legato, note curves)
// and the 59 streaming fixture P6 (48 streams from a .lgs3 cache, every reader pass 20 ms late).
#include "GrillaKernel.h"
#include "GrillaPack.h"
#include "GrillaStream.h"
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
}
