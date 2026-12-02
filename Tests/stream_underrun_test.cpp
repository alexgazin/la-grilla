// 59 · Stream underruns (lg_stream_debug fault injection): with every reader pass delayed 20 ms
// (the A4 QA gate) 48 streams play with 0 underruns, byte-identical to the offline render; with a
// delay longer than the 200 ms head, or with failing reads, each streamed voice fades over 5 ms
// from its last sample when its head runs out and never resumes, and the counters say so; the
// synchronous (offline) mode ignores the delay and never underruns.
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
std::string writeCache(const std::string &path){
    LGPackWriter *w=lg_pack_write_begin(path.c_str(),48000,1,16,200,0);assert(w);
    std::vector<int16_t> pcm(192000);
    for(int z=0;z<16;z++){
        LGSampleZone3 zone{};zone.pitch=36+4*z;zone.velocityTop=127;zone.frames=192000;   // 4 s
        const double f=440*std::pow(2.0,(zone.pitch-69)/12.0);
        for(int i=0;i<zone.frames;i++)pcm[size_t(i)]=int16_t(std::lround(9000*std::sin(2*Pi*f*i/48000.0)*std::exp(-0.4*i/48000.0)*std::min(1.0,(zone.frames-i)/480.0)));
        assert(lg_pack_write_zone(w,&zone,pcm.data(),zone.frames,1)==1);
    }
    char hex[65];assert(lg_pack_write_end(w,hex)==1);
    return path;
}
struct Run {std::vector<float> l;LGStreamStats stats{};};
Run play(LGSampleBank *bank,const std::vector<LGNote> &notes,int frames,int threaded,int delayMicroseconds,int failReads){
    auto *k=lg_create(rate);assert(k);
    assert(lg_stream_config(k,48,32768,8192)==1&&lg_stream_start(k,threaded)==1&&lg_stream_debug(k,delayMicroseconds,failReads)==1);
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=bank;
    std::array<LGProjectTrack,1> tracks={{{{-12,0,1},2,0,0,77}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840*16,0,1,1,tracks.data(),1,-6,0,0,instruments.data(),pads.data()));
    lg_seek(k,0);std::array<float,1> a{},c{};lg_render(k,a.data(),c.data(),1);lg_play(k,1);
    Run run;run.l.resize(size_t(frames));std::vector<float> r(static_cast<size_t>(frames));
    const auto start=std::chrono::steady_clock::now();
    for(int pos=0;pos<frames;pos+=256){
        insideRender=true;lg_render(k,run.l.data()+pos,r.data()+pos,std::min(256,frames-pos));insideRender=false;
        // Real time, like the audio callback.
        if(threaded)std::this_thread::sleep_until(start+std::chrono::duration<double>((pos+256)/rate));
    }
    assert(lg_stream_stats(k,&run.stats)==1);
    lg_destroy(k);return run;
}
bool same(const std::vector<float> &a,const std::vector<float> &b){return a.size()==b.size()&&std::memcmp(a.data(),b.data(),a.size()*sizeof(float))==0;}
double peak(const std::vector<float> &v,int from,int to){double p=0;for(int i=from;i<to;i++)p=std::max(p,double(std::abs(v[size_t(i)])));return p;}
}

int main(){
    char folderTemplate[]="/tmp/grilla-underrun-XXXXXX";
    const char *made=mkdtemp(folderTemplate);assert(made);
    const std::string path=writeCache(std::string(made)+"/cache.lgs3");
    LGSampleBank *bank=lg_pack_load(path.c_str(),0);assert(bank);

    // The QA gate: 48 streams, every reader pass 20 ms late: 0 underruns, live = offline.
    std::vector<LGNote> dense;
    for(int i=0;i<48;i++)dense.push_back({i*30,6000,36+i,70+i/2,0,-1,0});
    const int frames=int(rate*3.5);
    const auto offline=play(bank,dense,frames,0,0,0);
    const auto gate=play(bank,dense,frames,1,20000,0);
    assert(offline.stats.underruns==0&&gate.stats.underruns==0);
    assert(gate.stats.requests==48&&gate.stats.peak==48);
    assert(same(offline.l,gate.l));
    assert(renderAllocations==0);
    // The offline mode ignores the injected delay entirely.
    assert(same(offline.l,play(bank,dense,frames,0,20000,0).l));

    // Longer than the head (300 ms > 200 ms): one note on its own zone (A♭4, no transposition)
    // plays its head, then fades over 5 ms from its last sample and stays silent even after the
    // reader catches up.
    const int head=9600,fade=int(std::ceil(rate*0.005));
    double fadeError=0;
    for(const auto &[delay,fail]:std::array<std::pair<int,int>,2>{{{300000,0},{0,1}}}){
        const auto run=play(bank,{{0,3840,68,100,0,-1,0}},int(rate*1.0),1,delay,fail);
        assert(run.stats.underruns==1&&run.stats.requests==1);
        const int cut=head-1;                                    // the frame that needed zone frame 9600
        const float last=run.l[size_t(cut-1)];
        assert(std::abs(last)>1e-3);
        for(int i=0;i<fade;i++){const double expected=double(last)*(fade-i)/fade;fadeError=std::max(fadeError,std::abs(run.l[size_t(cut+i)]-expected));}
        assert(fadeError<1e-6);
        assert(peak(run.l,cut+fade,int(rate*1.0))==0);
        // Before the cut it is the offline note, sample for sample.
        const auto reference=play(bank,{{0,3840,68,100,0,-1,0}},int(rate*1.0),0,0,0);
        assert(std::memcmp(run.l.data(),reference.l.data(),size_t(cut)*sizeof(float))==0);
    }
    // A damaged cache under many voices: each underruns once; the mix stays finite, under full scale.
    {
        const auto run=play(bank,dense,int(rate*1.0),1,0,1);
        assert(run.stats.underruns==48);
        for(float x:run.l)assert(std::isfinite(x)&&std::abs(x)<=0.98f);
    }
    assert(renderAllocations==0);
    lg_sample_release(bank);unlink(path.c_str());rmdir(made);
    std::printf("stream_underrun: 48 streams at a simulated 20 ms read delay: 0 underruns, live = offline (worst margin %.0f ms); a 300 ms delay or failing reads fade each voice over 5 ms (error %.1e) and never resume; offline ignores the delay; 0 render allocations\n",double(gate.stats.worstMarginMs),fadeError);
}
