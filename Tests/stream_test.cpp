// 59 · Disk streaming (GrillaStream.h): temporary .lgs3 caches written with the pack writer play
// byte-identically through the live reader thread and synchronously (offline), and identically to
// the same zones kept resident; rapid retriggers never hear a previous note's ring (stale fills are
// discarded); a 49th stream steals a streamed voice; a cache unlinked while playing keeps playing;
// a bank dropped while it streams is released off the audio thread; counters add up; without an
// engine a streamed voice plays its head and fades; attach/seal/config rules hold; rendering never
// allocates.
#include "GrillaKernel.h"
#include "GrillaPack.h"
#include "GrillaStream.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <cassert>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <new>
#include <string>
#include <sys/stat.h>
#include <thread>
#include <unistd.h>
#include <vector>

static thread_local bool insideRender=false;
static std::atomic<unsigned> renderAllocations{0};
[[gnu::noinline]] void*operator new(std::size_t size){if(insideRender)renderAllocations++;if(auto*p=std::malloc(size?size:1))return p;throw std::bad_alloc();}
[[gnu::noinline]] void*operator new[](std::size_t size){return ::operator new(size);}
[[gnu::noinline]] void operator delete(void*p)noexcept{std::free(p);}[[gnu::noinline]] void operator delete[](void*p)noexcept{std::free(p);}
[[gnu::noinline]] void operator delete(void*p,std::size_t)noexcept{std::free(p);}[[gnu::noinline]] void operator delete[](void*p,std::size_t)noexcept{std::free(p);}

namespace {
constexpr double rate=48000,Pi=3.14159265358979323846;
constexpr int Zones=16,ZoneFrames=144000;   // 3 s each at 48 kHz: a 200 ms head + 2.8 s streamed
// A piano-like cache: 16 pitches (36…96 every 4), each a decaying tone with its own partials,
// plus a 0.5 s zone that stays resident. headMs 200 streams; a long head keeps everything resident.
std::string writeCache(const std::string &path,int headMs,int channels=1){
    LGPackWriter *w=lg_pack_write_begin(path.c_str(),48000,channels,Zones+1,headMs,0);assert(w);
    std::vector<int16_t> pcm;
    for(int z=0;z<=Zones;z++){
        const bool shortZone=z==Zones;
        LGSampleZone3 zone{};zone.pitch=shortZone?100:36+4*z;zone.velocityTop=127;zone.frames=shortZone?24000:ZoneFrames;
        const double f=440*std::pow(2.0,(zone.pitch-69)/12.0);
        pcm.assign(size_t(zone.frames)*size_t(channels),0);
        for(int i=0;i<zone.frames;i++){
            const double t=i/48000.0,x=(std::sin(2*Pi*f*t)+0.3*std::sin(2*Pi*f*(2+z%3)*t))*std::exp(-0.7*t);
            for(int c=0;c<channels;c++)pcm[size_t(i*channels+c)]=int16_t(std::lround(9000*x*(c?0.8:1.0)*std::min(1.0,(zone.frames-i)/480.0)));
        }
        assert(lg_pack_write_zone(w,&zone,pcm.data(),zone.frames,channels)==1);
    }
    char hex[65];assert(lg_pack_write_end(w,hex)==1);
    return path;
}
struct Run {std::vector<float> l;LGStreamStats stats{};int maxVoices=0;};
// mode 1: live reader thread (paced at `speed`× real time), 0: synchronous, -1: no stream engine.
// `during(k, frame)` runs before each block.
template<class During>
Run play(LGSampleBank *bank,const std::vector<LGNote> &notes,int frames,int mode,double speed,During during){
    auto *k=lg_create(rate);assert(k);
    if(mode>=0){assert(lg_stream_config(k,48,32768,8192)==1);assert(lg_stream_start(k,mode)==1);}
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=bank;
    std::array<LGProjectTrack,1> tracks={{{{-12,0,1},2,0,0,77}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840*16,0,1,1,tracks.data(),1,-6,0,0,instruments.data(),pads.data()));
    lg_seek(k,0);std::array<float,1> a{},c{};lg_render(k,a.data(),c.data(),1);lg_play(k,1);
    Run run;run.l.resize(size_t(frames));std::vector<float> r(static_cast<size_t>(frames));
    const auto start=std::chrono::steady_clock::now();
    for(int pos=0;pos<frames;pos+=256){
        during(k,pos);
        insideRender=true;lg_render(k,run.l.data()+pos,r.data()+pos,std::min(256,frames-pos));insideRender=false;
        run.maxVoices=std::max(run.maxVoices,lg_voices(k,-1));
        if(mode==1)std::this_thread::sleep_until(start+std::chrono::duration<double>((pos+256)/rate/speed));
    }
    assert(lg_stream_stats(k,&run.stats)==1);
    lg_destroy(k);return run;
}
Run play(LGSampleBank *bank,const std::vector<LGNote> &notes,int frames,int mode,double speed=2){return play(bank,notes,frames,mode,speed,[](LGKernel*,int){});}
bool same(const std::vector<float> &a,const std::vector<float> &b){return a.size()==b.size()&&std::memcmp(a.data(),b.data(),a.size()*sizeof(float))==0;}
double rms(const std::vector<float> &v,int from,int count){double s=0;for(int i=0;i<count;i++)s+=double(v[size_t(from+i)])*v[size_t(from+i)];return std::sqrt(s/count);}
}

int main(){
    char folderTemplate[]="/tmp/grilla-stream-XXXXXX";
    const char *made=mkdtemp(folderTemplate);assert(made);
    const std::string folder=std::string(made)+"/";
    const auto streamedPath=writeCache(folder+"streamed.lgs3",200),residentPath=writeCache(folder+"resident.lgs3",4000);
    LGPackInfo info{};assert(lg_pack_check(streamedPath.c_str(),&info)==1&&(info.flags&LG_V3_STREAMED));
    assert(lg_pack_check(residentPath.c_str(),&info)==1&&!(info.flags&LG_V3_STREAMED));
    LGSampleBank *streamed=lg_pack_load(streamedPath.c_str(),0),*resident=lg_pack_load(residentPath.c_str(),0);
    assert(streamed&&resident);
    assert(lg_sample_bytes(streamed)<lg_sample_bytes(resident)/4);

    // A song: 24 long notes, 24 more a quarter-second later (48 streams), the short zone, repeats.
    std::vector<LGNote> song;
    for(int i=0;i<24;i++)song.push_back({0,4800,36+(i*5)%61,60+i,0,-1,0});
    for(int i=0;i<24;i++)song.push_back({480,4320,38+(i*7)%59,70+i,0,-1,0});
    song.push_back({960,480,100,100,0,-1,0});
    std::sort(song.begin(),song.end(),[](const LGNote&a,const LGNote&b){return a.tick<b.tick;});
    const int frames=int(rate*3.2);
    const auto offline=play(streamed,song,frames,0),live=play(streamed,song,frames,1),kept=play(resident,song,frames,0);
    assert(rms(offline.l,int(rate*1.0),48000)>1e-3);
    assert(same(offline.l,kept.l));                                        // streamed = resident
    assert(live.stats.underruns==0&&same(offline.l,live.l));              // live = offline
    assert(offline.stats.underruns==0&&offline.stats.requests==48&&live.stats.requests==48);
    assert(live.stats.peak==48&&live.stats.active==0&&live.stats.bytesRead>0);
    assert(live.stats.worstMarginMs>0);
    assert(renderAllocations==0);

    // Rapid retriggers: 32nd notes cycling through the slots; every new request starts from its own
    // zone, never from the previous request's ring (stale fills are discarded).
    {
        std::vector<LGNote> fast;for(int i=0;i<96;i++)fast.push_back({i*60,120,36+(i*11)%61,100,0,-1,0});
        const int n=int(rate*3.2);
        const auto a=play(streamed,fast,n,0),b=play(streamed,fast,n,1,1.0),c=play(resident,fast,n,0);
        assert(same(a.l,c.l)&&b.stats.underruns==0&&same(a.l,b.l));
    }
    // More streams than slots: 56 held notes, the 49th on steal a streamed voice; live = offline.
    {
        std::vector<LGNote> many;for(int i=0;i<56;i++)many.push_back({i*20,3840,36+i,90,0,-1,0});
        const int n=int(rate*2.2);
        const auto a=play(streamed,many,n,0),b=play(streamed,many,n,1);
        assert(b.stats.underruns==0&&same(a.l,b.l)&&a.stats.peak==48&&a.stats.requests==56);
    }
    // Unlinked while playing: POSIX keeps the open file readable.
    {
        const auto path=writeCache(folder+"doomed.lgs3",200);
        LGSampleBank *doomed=lg_pack_load(path.c_str(),0);assert(doomed);
        const auto b=play(doomed,song,frames,1,2,[&](LGKernel*,int pos){if(pos==int(rate*0.5)/256*256)assert(unlink(path.c_str())==0);});
        assert(b.stats.underruns==0&&same(offline.l,b.l));
        lg_sample_release(doomed);
    }
    // Dropped while streaming: the only owner releases the bank mid-note, a new project without it
    // is adopted, the voices stop and the reader releases the last references (no crash, no leak
    // of the audio thread into a freed bank).
    {
        const auto path=writeCache(folder+"dropped.lgs3",200);
        LGSampleBank *dropped=lg_pack_load(path.c_str(),0);assert(dropped);
        auto *k=lg_create(rate);assert(k);assert(lg_stream_config(k,48,32768,8192)&&lg_stream_start(k,1));
        std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=dropped;
        std::array<LGProjectTrack,1> tracks={{{{-12,0,1},2,0,0,77}}};
        assert(lg_submit_project_samples(k,song.data(),int(song.size()),120,0,3840*16,0,1,1,tracks.data(),1,-6,0,0,instruments.data(),pads.data()));
        lg_sample_release(dropped);                                         // the snapshot and the voices hold it now
        lg_seek(k,0);lg_play(k,1);std::array<float,256> l{},r{};
        for(int i=0;i<100;i++){lg_render(k,l.data(),r.data(),256);std::this_thread::sleep_for(std::chrono::microseconds(500));}
        instruments[0]=nullptr;
        assert(lg_submit_project_samples(k,song.data(),int(song.size()),120,0,3840*16,0,2,1,tracks.data(),1,-6,0,0,instruments.data(),pads.data()));
        lg_seek(k,0);
        for(int i=0;i<100;i++){lg_render(k,l.data(),r.data(),256);std::this_thread::sleep_for(std::chrono::microseconds(500));}
        LGStreamStats stats{};assert(lg_stream_stats(k,&stats)==1&&stats.active==0);
        // A third project lets the control thread reclaim the old snapshot's slot.
        assert(lg_submit_project_samples(k,song.data(),int(song.size()),120,0,3840*16,0,3,1,tracks.data(),1,-6,0,0,instruments.data(),pads.data()));
        lg_render(k,l.data(),r.data(),256);
        lg_destroy(k);unlink(path.c_str());
    }
    // Without an engine a streamed voice plays its 200 ms head, then fades over 5 ms.
    {
        const auto a=play(streamed,{{0,1920,68,100,0,-1,0}},int(rate*1.0),-1);
        const auto b=play(resident,{{0,1920,68,100,0,-1,0}},int(rate*1.0),0);
        const int head=9600;   // 200 ms at 48 kHz (the zone is played at its own rate)
        assert(std::memcmp(a.l.data(),b.l.data(),size_t(head-16)*sizeof(float))==0);
        assert(rms(a.l,head+300,9600)==0&&rms(b.l,head+300,9600)>1e-3);
    }
    // Stereo caches stream too (the mean of L and R), live = offline.
    {
        const auto path=writeCache(folder+"stereo.lgs3",200,2);
        LGSampleBank *stereo=lg_pack_load(path.c_str(),0);assert(stereo);
        const auto a=play(stereo,song,frames,0),b=play(stereo,song,frames,1);
        assert(b.stats.underruns==0&&same(a.l,b.l)&&rms(a.l,int(rate*1.0),48000)>1e-3);
        lg_sample_release(stereo);unlink(path.c_str());
    }
    // Rules: open, attach, seal, config, start, debug.
    {
        assert(lg_stream_open((folder+"none.lgs3").c_str())==nullptr&&lg_stream_open(folder.c_str())==nullptr&&lg_stream_open(nullptr)==nullptr);
        LGStreamFile *file=lg_stream_open(streamedPath.c_str());assert(file);
        LGSampleZone3 z{};z.pitch=60;z.velocityTop=127;z.frames=48000*2;z.residentFrames=9600;z.fileOffset=4096;
        int16_t *pcm=nullptr;
        LGSampleBank *bank=lg_sample_alloc_v3(48000,&z,1,9600,LG_V3_STREAMED,&pcm);assert(bank);
        assert(lg_sample_seal(bank)==0);                                    // a streamed zone needs its stream
        assert(lg_sample_attach_stream(bank,nullptr)==0&&lg_sample_attach_stream(nullptr,file)==0);
        assert(lg_sample_attach_stream(bank,file)==1&&lg_sample_seal(bank)==1);
        assert(lg_sample_attach_stream(bank,file)==0);                      // sealed: immutable
        lg_sample_release(bank);
        z.fileOffset=int64_t(info.fileBytes);                               // past the end of the cache
        bank=lg_sample_alloc_v3(48000,&z,1,9600,LG_V3_STREAMED,&pcm);assert(bank);
        assert(lg_sample_attach_stream(bank,file)==1&&lg_sample_seal(bank)==0);
        lg_sample_release(bank);
        z.residentFrames=z.frames;bank=lg_sample_alloc_v3(48000,&z,1,z.frames,0,&pcm);assert(bank);
        assert(lg_sample_attach_stream(bank,file)==0);                      // not a streamed bank
        lg_sample_release(bank);
        lg_stream_close(file);lg_stream_close(nullptr);
        auto *k=lg_create(rate);assert(k);
        LGStreamStats stats{};stats.underruns=9;assert(lg_stream_stats(k,&stats)==1&&stats.underruns==0);
        assert(lg_stream_start(k,1)==0&&lg_stream_debug(k,0,0)==0);
        assert(lg_stream_config(k,0,32768,8192)==0&&lg_stream_config(k,65,32768,8192)==0&&lg_stream_config(k,48,30000,8192)==0);
        assert(lg_stream_config(k,48,32768,32768)==0&&lg_stream_config(k,48,32768,100)==0);
        assert(lg_stream_config(k,48,32768,8192)==1&&lg_stream_config(k,48,32768,8192)==1&&lg_stream_config(k,32,32768,8192)==0);
        assert(lg_stream_start(k,2)==0&&lg_stream_start(k,1)==1&&lg_stream_start(k,0)==1&&lg_stream_start(k,1)==1);
        assert(lg_stream_debug(k,-1,0)==0&&lg_stream_debug(k,0,2)==0&&lg_stream_debug(k,20000,0)==1&&lg_stream_debug(k,0,0)==1);
        assert(lg_stream_stats(nullptr,&stats)==0&&lg_stream_stats(k,nullptr)==0);
        lg_destroy(k);
    }
    assert(renderAllocations==0);
    lg_sample_release(streamed);lg_sample_release(resident);
    unlink(streamedPath.c_str());unlink(residentPath.c_str());rmdir(made);
    std::printf("stream: live reader = offline = resident, byte for byte (48 streams, peak %u, worst margin %.0f ms, %llu KB read); rapid retriggers and 56 > 48 streams match; unlink while playing keeps playing; a dropped bank is released off the audio thread; no engine = head then fade; stereo streams; rules hold; 0 render allocations\n",
        live.stats.peak,double(live.stats.worstMarginMs),static_cast<unsigned long long>(live.stats.bytesRead/1024));
}
