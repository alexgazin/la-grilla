// 59 · Per-note curves (lg_note_curves): count 0 (never staged, or staged and cleared) is
// bit-identical; a curve bends its own note — keyed by (track, tick, pitch) — linearly between its
// points and held after the last, with gainDB and an optional vibrato of its own; curves wait for
// the music revision they were staged for (a later one waits, an older one is dropped); curves
// staged after their music reach the voices already sounding; a note started mid-way reads its
// curve from that point; invalid tables are refused; rendering never allocates.
#include "GrillaKernel.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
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
LGSampleBank *sineBank(){
    LGSampleZone3 z{};z.pitch=69;z.velocityTop=127;z.frames=192000;z.residentFrames=192000;   // 6 s at 32 kHz
    int16_t *pcm=nullptr;auto *b=lg_sample_alloc_v3(32000,&z,1,192000,0,&pcm);assert(b&&pcm);
    for(int i=0;i<192000;i++)pcm[i]=int16_t(std::lround(9000*std::sin(2*Pi*440*i/32000.0)*std::min(1.0,(192000-i)/320.0)));
    assert(lg_sample_seal(b)==1);return b;
}
struct Table {std::vector<LGNoteCurve> curves;std::vector<LGCurvePoint> points;};
int stage(LGKernel *k,const Table &t,int revision){return lg_note_curves(k,t.curves.data(),int(t.curves.size()),t.points.data(),int(t.points.size()),revision);}
using Hook=std::function<void(LGKernel*,int frame)>;
// Renders `notes` on track 0; `before` runs after the submit, `during` before every 256-frame block.
std::vector<float> play(LGSampleBank *bank,const std::vector<LGNote> &notes,int frames,const std::function<void(LGKernel*)> &before={},const Hook &during={},int revision=1,int seek=0){
    auto *k=lg_create(rate);assert(k);
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=bank;
    std::array<LGProjectTrack,2> tracks={{{{0,0,1},2,0,0,77},{{0,0,1},2,0,1,78}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840*16,0,revision,1,tracks.data(),2,0,0,0,instruments.data(),pads.data()));
    if(before)before(k);
    lg_seek(k,seek);std::array<float,1> a{},c{};lg_render(k,a.data(),c.data(),1);lg_play(k,1);
    std::vector<float> l(static_cast<size_t>(frames)),r(static_cast<size_t>(frames));
    for(int pos=0;pos<frames;pos+=256){
        if(during)during(k,pos);
        insideRender=true;lg_render(k,l.data()+pos,r.data()+pos,std::min(256,frames-pos));insideRender=false;
    }
    lg_destroy(k);return l;
}
// Mean pitch in cents from 440 Hz over [from, from + count) frames (rising zero crossings).
double pitch(const std::vector<float> &v,int from,int count){
    double first=-1,last=-1;int n=0;
    for(int i=std::max(1,from);i<from+count;i++)if(v[size_t(i-1)]<0&&v[size_t(i)]>=0){
        const double t=(i-1)+v[size_t(i-1)]/(v[size_t(i-1)]-v[size_t(i)]);
        if(first<0)first=t;else n++;
        last=t;
    }
    assert(n>0);
    return 1200*std::log2(rate*n/(last-first)/440);
}
double rms(const std::vector<float> &v,int from,int count){double s=0;for(int i=0;i<count;i++)s+=double(v[size_t(from+i)])*v[size_t(from+i)];return std::sqrt(s/count);}
bool same(const std::vector<float> &a,const std::vector<float> &b){return a.size()==b.size()&&std::memcmp(a.data(),b.data(),a.size()*sizeof(float))==0;}
int at(double seconds){return int(seconds*rate);}
}

int main(){
    auto *bank=sineBank();
    // A4 at tick 0 (2.5 s), A4 at tick 960 on track 1, A#4 at tick 0 on track 1.
    const std::vector<LGNote> notes={{0,4800,69,100,0,-1,0},{0,4800,70,100,1,-1,0},{960,3840,69,100,1,-1,0}};
    const int frames=at(2.6);
    // The curve of (0, 0, 69): 0 → +200 cents over 0.5 s, held to 1 s, → −100 at 1.5 s, held; −6 dB
    // from 2 s.
    Table bend;
    bend.points={{0,0,0},{0.5f,200,0},{1.0f,200,0},{1.5f,-100,0},{1.9f,-100,0},{2.0f,-100,-6}};
    bend.curves={{0,0,69,0,6,0,0,0}};
    const auto plain=play(bank,notes,frames);

    // Count 0 is bit-identical, before anything was staged and after a staged table is cleared.
    assert(same(plain,play(bank,notes,frames,[](LGKernel*k){assert(lg_note_curves(k,nullptr,0,nullptr,0,1)==1);})));
    assert(same(plain,play(bank,notes,frames,[&](LGKernel*k){assert(stage(k,bend,1)==1);assert(lg_note_curves(k,nullptr,0,nullptr,0,1)==1);})));
    assert(renderAllocations==0);

    // The bend: linear between points, held after the last, gainDB on the level. Only its own note
    // moves: track 1 (other tick / other pitch) is unchanged.
    double worst=0;
    {
        const auto v=play(bank,{notes[0]},frames,[&](LGKernel*k){assert(stage(k,bend,1)==1);});
        const auto check=[&](double seconds,double expected){const double c=pitch(v,at(seconds)-240,480);worst=std::max(worst,std::abs(c-expected));assert(std::abs(c-expected)<4);};
        check(0.05,20);check(0.25,100);check(0.75,200);check(1.25,50);check(1.7,-100);check(2.3,-100);
        assert(std::abs(20*std::log10(rms(v,at(2.2),4800)/rms(v,at(1.7),4800))+6)<0.3);
        const auto others=play(bank,{notes[1],notes[2]},frames,[&](LGKernel*k){assert(stage(k,bend,1)==1);});
        assert(same(others,play(bank,{notes[1],notes[2]},frames)));
    }
    // A curve's vibrato (30 cents at 6 Hz) sounds even with the track's expression at zero.
    {
        Table vibrato;vibrato.curves={{0,0,69,0,0,6,30,0}};
        const auto v=play(bank,{notes[0]},frames,[&](LGKernel*k){assert(stage(k,vibrato,1)==1);});
        double low=1e9,high=-1e9;for(double s=1.0;s<2.0;s+=0.01){const double c=pitch(v,at(s),240);low=std::min(low,c);high=std::max(high,c);}
        assert(high>20&&low< -20&&high<40&&low> -40);
    }
    // Revisions: curves for a later revision wait; curves for an older one are dropped.
    {
        assert(same(plain,play(bank,notes,frames,[&](LGKernel*k){assert(stage(k,bend,2)==1);})));
        assert(same(plain,play(bank,notes,frames,[&](LGKernel*k){assert(stage(k,bend,1)==1);},{},2)));
        // Staged for revision 2, they sound once revision 2's music is adopted (here at a seek).
        const auto later=play(bank,{notes[0]},frames,[&](LGKernel*k){assert(stage(k,bend,2)==1);},[&](LGKernel*k,int pos){
            if(pos==at(0.5)/256*256){const LGNote n=notes[0];std::array<LGProjectTrack,2> tracks={{{{0,0,1},2,0,0,77},{{0,0,1},2,0,1,78}}};
                std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=bank;
                assert(lg_submit_project_samples(k,&n,1,120,0,3840*16,0,2,1,tracks.data(),2,0,0,0,instruments.data(),pads.data()));lg_seek(k,0);}
        });
        assert(std::abs(pitch(later,at(0.4)-240,480))<1);                     // revision 1: no curve
        assert(std::abs(pitch(later,at(0.5)+at(0.75)-240,480)-200)<4);        // revision 2 from its start
    }
    // Staged after the music is already playing, the curve reaches the sounding voice.
    {
        const auto v=play(bank,{notes[0]},frames,{},[&](LGKernel*k,int pos){if(pos==at(0.6)/256*256)assert(stage(k,bend,1)==1);});
        assert(std::abs(pitch(v,at(0.3)-240,480))<1);
        assert(std::abs(pitch(v,at(0.8)-240,480)-200)<4);
    }
    // A note started mid-way (a seek to 0.5 s into it) reads its curve from 0.5 s: +200 cents.
    {
        const auto v=play(bank,{notes[0]},frames,[&](LGKernel*k){assert(stage(k,bend,1)==1);},{},1,960);
        assert(std::abs(pitch(v,at(0.1)-240,480)-200)<4);
        assert(std::abs(pitch(v,at(0.75)-240,480)-50)<4);                     // 1.25 s into the note
    }
    // Validation and limits.
    {
        auto *k=lg_create(rate);assert(k);
        const auto refused=[&](Table t){return stage(k,t,1)==0;};
        Table ok=bend;assert(!refused(ok));
        assert(lg_note_curves(k,nullptr,1,ok.points.data(),6,1)==0&&lg_note_curves(k,ok.curves.data(),1,nullptr,6,1)==0&&lg_note_curves(k,ok.curves.data(),1,ok.points.data(),6,-1)==0);
        assert(lg_note_curves(nullptr,nullptr,0,nullptr,0,1)==0);
        Table t=ok;t.curves[0].count=7;assert(refused(t));                                   // past the points
        t=ok;t.curves[0].first=-1;assert(refused(t));
        t=ok;t.curves[0].track=8;assert(refused(t));t=ok;t.curves[0].pitch=128;assert(refused(t));t=ok;t.curves[0].tick=-1;assert(refused(t));
        t=ok;t.points[2].seconds=0.4f;assert(refused(t));                                    // seconds go back
        t=ok;t.points[1].cents=2401;assert(refused(t));t=ok;t.points[1].gainDB=13;assert(refused(t));
        t=ok;t.points[1].seconds=std::numeric_limits<float>::quiet_NaN();assert(refused(t));
        t=ok;t.curves[0].vibratoCents=201;assert(refused(t));t=ok;t.curves[0].vibratoRateHz=13;assert(refused(t));
        t=ok;t.curves.push_back(t.curves[0]);assert(refused(t));                             // a repeated key
        t.curves[1].pitch=68;assert(refused(t));t.curves[1].pitch=70;assert(!refused(t));   // keys rise
        Table full;for(int i=0;i<4096;i++)full.curves.push_back({i%8,(i/8)*10,60,(i*16)%65536,16,0,0,0});
        std::sort(full.curves.begin(),full.curves.end(),[](const LGNoteCurve &a,const LGNoteCurve &b){return std::make_tuple(a.track,a.tick,a.pitch)<std::make_tuple(b.track,b.tick,b.pitch);});
        for(int i=0;i<65536;i++)full.points.push_back({float(i%16)*0.01f,0,0});
        assert(!refused(full));
        full.curves.push_back({7,491520,127,0,1,0,0,0});assert(refused(full));
        full.curves.pop_back();full.points.push_back({0,0,0});assert(refused(full));
        lg_destroy(k);
    }
    assert(renderAllocations==0);
    lg_sample_release(bank);
    std::printf("note_curves: count 0 bit-identical; bends follow their points within %.2f cents, held after the last, gainDB applied, only on their own (track, tick, pitch); curve vibrato; later revisions wait, older are dropped; late curves reach sounding voices; mid-way notes offset their curve; 4096 curves / 65536 points; 0 render allocations\n",worst);
}
