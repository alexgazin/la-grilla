// Render stress: P1–P3 (built-in voices, 3–8 tracks, pads and FX) and the 58 feel fixture P4.
#include "GrillaKernel.h"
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
}
