// 59 · Release samples (LGS3 kind 1 zones): a note-off plays the release zone of the note's pitch
// and velocity layer, after the voice loop, at releaseGainDB (lg_track_expression) and scaled by
// how long the key was held (full from 0.3 s). Nothing sounds before the note-off; a bank without
// release zones plays exactly as before; with a feel release the sample starts when the release
// starts; a live note (preview) triggers it at its note-off; rendering never allocates.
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
constexpr int NoteFrames=64000,ReleaseFrames=16000;   // 2 s notes, 0.5 s releases at 32 kHz

struct Zone {int pitch,top,kind;double hz;int frames;};
// Note zones: a 440 Hz-family sine; release zones: a decaying sine at their marker frequency.
LGSampleBank *bank(const std::vector<Zone> &spec){
    std::vector<LGSampleZone3> zones;int32_t total=0;
    for(const auto &s:spec){LGSampleZone3 z{};z.pitch=s.pitch;z.velocityTop=s.top;z.kind=s.kind;z.offset=total;z.frames=s.frames;z.residentFrames=s.frames;zones.push_back(z);total+=s.frames;}
    int16_t *pcm=nullptr;
    auto *b=lg_sample_alloc_v3(32000,zones.data(),int32_t(zones.size()),total,0,&pcm);assert(b&&pcm);
    for(size_t z=0;z<spec.size();z++){
        const auto &s=spec[z];
        for(int i=0;i<s.frames;i++){
            const double t=i/32000.0,envelope=s.kind==LG_ZONE_RELEASE?std::exp(-t*8):1.0;
            pcm[size_t(zones[z].offset+i)]=int16_t(std::lround(10000*envelope*std::sin(2*Pi*s.hz*t)*std::min(1.0,(s.frames-i)/320.0)));
        }
    }
    assert(lg_sample_seal(b)==1);
    return b;
}
struct Setup {const LGTrackExpression *expression=nullptr;const LGTrackFeel *feel=nullptr;};
std::vector<float> play(LGSampleBank *b,const std::vector<LGNote> &notes,int frames,Setup setup={}){
    auto *k=lg_create(rate);assert(k);
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=b;
    std::array<LGProjectTrack,1> tracks={{{{0,0,1},2,0,0,77}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840*16,0,1,1,tracks.data(),1,0,0,0,instruments.data(),pads.data()));
    if(setup.expression)assert(lg_track_expression(k,setup.expression,1));
    if(setup.feel)assert(lg_track_feel(k,setup.feel,1));
    lg_seek(k,0);std::array<float,1> a{},c{};lg_render(k,a.data(),c.data(),1);lg_play(k,1);
    std::vector<float> l(static_cast<size_t>(frames)),r(static_cast<size_t>(frames));
    for(int pos=0;pos<frames;pos+=256){insideRender=true;lg_render(k,l.data()+pos,r.data()+pos,std::min(256,frames-pos));insideRender=false;}
    lg_destroy(k);return l;
}
double goertzel(const std::vector<float> &v,int from,int count,double f){
    std::complex<double> sum=0,phasor=1;const auto step=std::polar(1.0,-2*Pi*f/rate);
    for(int i=0;i<count;i++){const double w=0.5-0.5*std::cos(2*Pi*i/count);sum+=double(v[size_t(from+i)])*w*phasor;phasor*=step;}
    return std::abs(sum);
}
int frameOfTick(int tick){return int(std::lround(tick/960.0*0.5*rate));}
bool same(const std::vector<float> &a,const std::vector<float> &b,size_t count){return std::memcmp(a.data(),b.data(),count*sizeof(float))==0;}
double db(double x,double y){return 20*std::log10(x/y);}
}

int main(){
    const std::vector<Zone> withRelease={{69,127,LG_ZONE_NOTE,440,NoteFrames},{69,64,LG_ZONE_RELEASE,2000,ReleaseFrames},{69,127,LG_ZONE_RELEASE,3000,ReleaseFrames}};
    const std::vector<Zone> plain={{69,127,LG_ZONE_NOTE,440,NoteFrames}};
    auto *released=bank(withRelease),*noRelease=bank(plain);

    // A 0.5 s note (480 ticks at 120 BPM): before the note-off only the note; after it the hard
    // release layer (3 kHz) of a hard note, the soft one (2 kHz) of a soft note.
    const int off=frameOfTick(960);   // the note-off of a 960-tick note
    const std::vector<LGNote> hard={{0,960,69,120,0,-1,0}},soft={{0,960,69,40,0,-1,0}};
    const int frames=frameOfTick(960*3);
    const auto h=play(released,hard,frames),s=play(released,soft,frames),n=play(noRelease,hard,frames);
    assert(same(h,n,size_t(off)));                                   // nothing before the note-off
    const int after=off+480,window=4800;
    assert(goertzel(h,after,window,3000)>20*goertzel(h,after,window,2000));
    assert(goertzel(s,after,window,2000)>20*goertzel(s,after,window,3000));
    assert(goertzel(n,after,window,3000)<1e-3&&goertzel(n,after,window,2000)<1e-3);
    assert(goertzel(h,off-window-480,window,3000)<1e-3);
    // Transposed with the note: a C5 note plays its release three semitones up.
    const auto c5=play(released,{{0,960,72,120,0,-1,0}},frames);
    const double up=3000*std::pow(2.0,3/12.0);
    assert(goertzel(c5,after,window,up)>20*goertzel(c5,after,window,3000));

    // releaseGainDB −6: the release is 6 dB quieter.
    LGTrackExpression quieter{};quieter.releaseGainDB=-6;
    const auto q=play(released,hard,frames,{&quieter,nullptr});
    const double gainError=std::abs(db(goertzel(q,after,window,3000),goertzel(h,after,window,3000))+6);
    assert(gainError<0.2);
    // A key held 0.15 s releases at half the level of one held 0.3 s or longer.
    const auto shortHeld=play(released,{{0,288,69,120,0,-1,0}},frames),longHeld=play(released,{{0,576,69,120,0,-1,0}},frames);
    const int shortOff=frameOfTick(288),longOff=frameOfTick(576);
    const double heldError=std::abs(db(goertzel(shortHeld,shortOff+480,window,3000),goertzel(longHeld,longOff+480,window,3000))-20*std::log10(0.5));
    assert(heldError<0.3);
    // An all-zero expression leaves the release at 0 dB, the same as none.
    LGTrackExpression zero{};
    assert(same(h,play(released,hard,frames,{&zero,nullptr}),h.size()));

    // With a feel release (0.6 s), the release sample starts with the release, at the note-off.
    LGTrackFeel feel{};feel.releaseSeconds=0.6f;
    const auto f=play(released,hard,frames,{nullptr,&feel});
    assert(goertzel(f,off+480,window,3000)>10*goertzel(f,off-window-480,window,3000));

    // A live preview (0.65 s) releases at its note-off.
    {
        auto *k=lg_create(rate);assert(k);
        std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=released;
        std::array<LGProjectTrack,1> tracks={{{{0,0,1},2,0,0,77}}};
        assert(lg_submit_project_samples(k,nullptr,0,120,0,3840,1,1,1,tracks.data(),1,0,0,0,instruments.data(),pads.data()));
        std::array<float,256> l{},r{};lg_render(k,l.data(),r.data(),256);
        assert(lg_note_preview_track(k,69,77)==1);
        std::vector<float> out;
        for(int i=0;i<int(rate*1.2)/256;i++){insideRender=true;lg_render(k,l.data(),r.data(),256);insideRender=false;out.insert(out.end(),l.begin(),l.end());}
        const int previewOff=int(rate*0.65);
        assert(goertzel(out,previewOff+480,window,2000)+goertzel(out,previewOff+480,window,3000)>
               20*(goertzel(out,previewOff-window-480,window,2000)+goertzel(out,previewOff-window-480,window,3000)));
        lg_destroy(k);
    }
    assert(renderAllocations==0);
    lg_sample_release(released);lg_sample_release(noRelease);
    std::printf("release_samples: note-off plays the release layer of the note's velocity, transposed with it; nothing before the note-off; releaseGainDB within %.2f dB; held 0.15 s = -6 dB within %.2f; feel release and live previews trigger it; 0 render allocations\n",gainError,heldError);
}
