// 58 · LGS2 banks (lg_sample_create_v2): velocity layers switch exactly at their tops, each layer
// finds its own nearest zone, every key plays within ±5 cents, the variant follows the per-hit seed
// (repeatable, both variants used), bit 0 rings out, the 384-zone / 8 000 000-frame limits hold,
// invalid tables are refused, and rendering with a v2 bank never allocates. 59: the same table as an
// LGS3 bank renders sample for sample like LGS2, and LGS3 switches up to 16 layers at their tops.
#include "GrillaKernel.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <cassert>
#include <cmath>
#include <complex>
#include <cstdio>
#include <cstdlib>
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
constexpr int ZoneFrames=24000;   // 0.75 s at 32 kHz
// Layer markers: the soft layer adds the 2nd harmonic, the middle one the 3rd, the hard one the
// 5th; variant 1 also adds the 7th.
constexpr int Marker[3]={2,3,5};
double hz(int pitch){return 440*std::pow(2.0,(pitch-69)/12.0);}

struct Bank {std::vector<LGSampleZone2> zones;std::vector<int16_t> pcm;};
void addZone(Bank &b,int pitch,int top,int variant,int layer){
    const int offset=int(b.pcm.size());b.pcm.resize(b.pcm.size()+ZoneFrames);
    const double f=hz(pitch);
    for(int i=0;i<ZoneFrames;i++){
        const double t=i/32000.0;double x=std::sin(2*Pi*f*t)+0.5*std::sin(2*Pi*f*Marker[layer]*t)+(variant?0.3*std::sin(2*Pi*f*7*t):0);
        b.pcm[size_t(offset+i)]=int16_t(9000*x*std::min(1.0,(ZoneFrames-i)/320.0));
    }
    b.zones.push_back({pitch,top,variant,offset,ZoneFrames,0});
}
// Layer 0 (≤ 60) has only A4; layers 1 (≤ 104) and 2 (≤ 127) have A3, A4, A5; A4 of layer 2 has
// two variants.
Bank layered(){
    Bank b;
    addZone(b,57,104,0,1);addZone(b,57,127,0,2);
    addZone(b,69,60,0,0);addZone(b,69,104,0,1);addZone(b,69,127,0,2);addZone(b,69,127,1,2);
    addZone(b,81,104,0,1);addZone(b,81,127,0,2);
    return b;
}
LGSampleBank *create(const Bank &b,int flags=0){return lg_sample_create_v2(32000,b.zones.data(),int(b.zones.size()),b.pcm.data(),int(b.pcm.size()),flags);}

std::vector<float> play(LGSampleBank *bank,const std::vector<LGNote> &notes,int frames,const LGTrackFeel *feel=nullptr){
    auto *k=lg_create(rate);assert(k);
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[0]=bank;
    std::array<LGProjectTrack,1> tracks={{{{0,0,1},2,0,0,77}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840*16,0,1,1,tracks.data(),1,0,0,0,instruments.data(),pads.data()));
    if(feel)assert(lg_track_feel(k,feel,1));
    lg_seek(k,0);std::array<float,1> a{},c{};lg_render(k,a.data(),c.data(),1);lg_play(k,1);
    std::vector<float> l(static_cast<size_t>(frames)),r(static_cast<size_t>(frames));
    for(int pos=0;pos<frames;pos+=512){insideRender=true;lg_render(k,l.data()+pos,r.data()+pos,std::min(512,frames-pos));insideRender=false;}
    lg_destroy(k);return l;
}
double goertzel(const std::vector<float> &v,int from,int count,double f){
    static std::vector<double> window;
    if(int(window.size())!=count){window.resize(size_t(count));for(int i=0;i<count;i++)window[size_t(i)]=0.5-0.5*std::cos(2*Pi*i/count);}
    std::complex<double> sum=0,phasor=1;const auto step=std::polar(1.0,-2*Pi*f/rate);
    for(int i=0;i<count;i++){sum+=double(v[size_t(from+i)])*window[size_t(i)]*phasor;phasor*=step;}
    return std::abs(sum);
}
// The frequency of the strongest peak within ±30 cents of `expected` (Hann-windowed DTFT search).
double peak(const std::vector<float> &v,int from,int count,double expected){
    double best=0,at=0;
    for(double c=-30;c<=30;c+=1){const double f=expected*std::pow(2.0,c/1200),m=goertzel(v,from,count,f);if(m>best){best=m;at=c;}}
    const double centre=at;
    for(double c=centre-1;c<=centre+1;c+=0.05){const double f=expected*std::pow(2.0,c/1200),m=goertzel(v,from,count,f);if(m>best){best=m;at=c;}}
    return expected*std::pow(2.0,at/1200);
}
int frameOfTick(int tick){return int(std::lround(tick/960.0*0.5*rate));}
// Which layer played a note at `tick`: the strongest marker harmonic.
int layerAt(const std::vector<float> &v,int tick,int pitch){
    const int at=frameOfTick(tick)+2400;double best=0;int layer=-1;
    for(int l=0;l<3;l++){const double m=goertzel(v,at,9600,hz(pitch)*Marker[l]);if(m>best){best=m;layer=l;}}
    return layer;
}
bool variantAt(const std::vector<float> &v,int tick,int pitch){
    const int at=frameOfTick(tick)+2400;
    return goertzel(v,at,9600,hz(pitch)*7)>0.25*goertzel(v,at,9600,hz(pitch));
}
}

int main(){
    const auto bank=layered();
    auto *v2=create(bank);assert(v2);

    // Layer thresholds at A4: ≤ 60 soft, 61…104 middle, ≥ 105 hard.
    const std::array<std::pair<int,int>,9> cases{{{1,0},{40,0},{60,0},{61,1},{80,1},{104,1},{105,2},{120,2},{127,2}}};
    std::vector<LGNote> steps;for(size_t i=0;i<cases.size();i++)steps.push_back({int(i)*960,720,69,cases[i].first,0,-1,0});
    const auto layered=play(v2,steps,frameOfTick(int(cases.size())*960));
    for(size_t i=0;i<cases.size();i++)assert(layerAt(layered,int(i)*960,69)==cases[i].second);
    assert(renderAllocations==0);

    // Each layer has its own nearest zone: velocity 40 on D3 still plays the soft layer (its A4
    // zone, transposed), the middle layer plays D3 from its A3 zone; both in tune.
    std::vector<LGNote> low={{0,720,50,40,0,-1,0},{960,720,50,90,0,-1,0}};
    const auto lowPlayed=play(v2,low,frameOfTick(1920));
    assert(layerAt(lowPlayed,0,50)==0&&layerAt(lowPlayed,960,50)==1);
    // 59 · The soft layer has no zone within 3 semitones of A3 or B♭3: it borrows the middle
    // layer's A3 instead of stretching its A4 an octave down (D3 above keeps the soft layer: no
    // layer has a zone within 3 semitones of it); F♯4 is 3 from the soft layer's own A4 and keeps it.
    const std::vector<LGNote> borrowed={{0,720,57,40,0,-1,0},{960,720,58,40,0,-1,0},{1920,720,66,40,0,-1,0}};
    const auto borrowedPlayed=play(v2,borrowed,frameOfTick(2880));
    assert(layerAt(borrowedPlayed,0,57)==1&&layerAt(borrowedPlayed,960,58)==1&&layerAt(borrowedPlayed,1920,66)==0);
    double worst=0;
    for(int tick:{0,960}){const double f=peak(lowPlayed,frameOfTick(tick)+2400,14400,hz(50));worst=std::max(worst,std::abs(1200*std::log2(f/hz(50))));}

    // ±5 cents on every key from E3 to D6 in each layer.
    for(int velocity:{40,90,120}){
        std::vector<LGNote> keys;for(int p=52;p<=86;p++)keys.push_back({(p-52)*960,720,p,velocity,0,-1,0});
        const auto played=play(v2,keys,frameOfTick(35*960));
        for(int p=52;p<=86;p++){
            const double f=peak(played,frameOfTick((p-52)*960)+2400,14400,hz(p)),cents=1200*std::log2(f/hz(p));
            worst=std::max(worst,std::abs(cents));assert(std::abs(cents)<5);
        }
        // The search really measures: asked 12 cents high, it finds the note 12 cents low.
        const double off=hz(64)*std::pow(2.0,12/1200.0);assert(std::abs(1200*std::log2(peak(played,frameOfTick(12*960)+2400,14400,off)/off)+12)<0.2);
    }
    assert(renderAllocations==0);

    // Variants: 16 hard hits of A4 on different ticks. The variant repeats exactly in a second
    // render, both variants sound, and a different track identity (seed) changes the order.
    std::vector<LGNote> hard;for(int i=0;i<16;i++)hard.push_back({i*960,720,69,120,0,-1,0});
    LGTrackFeel identity{};identity.identity=0x1234;
    const auto first=play(v2,hard,frameOfTick(16*960),&identity),second=play(v2,hard,frameOfTick(16*960),&identity);
    LGTrackFeel other{};other.identity=0x9876;
    const auto third=play(v2,hard,frameOfTick(16*960),&other);
    int ones=0;bool differs=false;std::array<bool,16> order{};
    for(int i=0;i<16;i++){order[size_t(i)]=variantAt(first,i*960,69);assert(order[size_t(i)]==variantAt(second,i*960,69));ones+=order[size_t(i)];differs|=order[size_t(i)]!=variantAt(third,i*960,69);
        assert(layerAt(first,i*960,69)==2);}
    assert(ones>0&&ones<16&&differs);
    // Without any feel the seed still picks variants deterministically.
    const auto plainA=play(v2,hard,frameOfTick(16*960)),plainB=play(v2,hard,frameOfTick(16*960));
    assert(plainA==plainB);
    assert(renderAllocations==0);

    // Bit 0 rings out: a 0.1 s note keeps sounding at 0.5 s; without it the note stops.
    auto *rings=create(bank,1);assert(rings);
    const std::vector<LGNote> shortNote={{0,192,69,90,0,-1,0}};
    const auto rang=play(rings,shortNote,frameOfTick(1920)),stopped=play(v2,shortNote,frameOfTick(1920));
    const int late=int(rate*0.5);
    assert(goertzel(rang,late,4800,hz(69))>10&&goertzel(stopped,late,4800,hz(69))<1e-6);
    lg_sample_release(rings);

    // Limits: 384 zones (128 keys × 3 layers) and 8 000 000 frames pass; one more of either fails.
    {std::vector<int16_t> pcm(8000000,0);for(size_t i=0;i<pcm.size();i++)pcm[i]=int16_t(1000*std::sin(double(i)*0.05));
     std::vector<LGSampleZone2> zones;
     for(int p=0;p<128;p++)for(int top:{40,90,127})zones.push_back({p,top,0,int(zones.size())*1000,1000,0});
     auto *full=lg_sample_create_v2(32000,zones.data(),384,pcm.data(),8000000,0);assert(full);lg_sample_release(full);
     auto more=zones;more.push_back({127,127,1,0,1000,0});                                      // a 385th zone
     assert(lg_sample_create_v2(32000,more.data(),385,pcm.data(),8000000,0)==nullptr);
     std::vector<int16_t> bigger(8000001,0);
     assert(lg_sample_create_v2(32000,zones.data(),3,bigger.data(),8000001,0)==nullptr);
     auto *oneZone=lg_sample_create_v2(32000,zones.data()+2,1,pcm.data(),8000000,0);assert(oneZone);lg_sample_release(oneZone);}

    // Refusals.
    const auto refused=[&](std::vector<LGSampleZone2> zones,int flags=0){return lg_sample_create_v2(32000,zones.data(),int(zones.size()),bank.pcm.data(),int(bank.pcm.size()),flags)==nullptr;};
    const LGSampleZone2 a{60,64,0,0,ZoneFrames,0},b{60,127,0,ZoneFrames,ZoneFrames,0},c{72,127,0,2*ZoneFrames,ZoneFrames,0};
    assert(!refused({a,b,c}));
    assert(refused({c,a,b}));                                             // pitch goes down
    assert(refused({b,a,c}));                                             // velocityTop goes down
    assert(refused({a,{60,64,1,ZoneFrames,ZoneFrames,0},{60,64,1,0,ZoneFrames,0},b}));   // repeated variant
    assert(refused({a,{60,64,2,ZoneFrames,ZoneFrames,0},b}));             // a gap in the variants
    assert(refused({{60,127,1,0,ZoneFrames,0}}));                         // variants start at 0
    assert(refused({a,{72,100,0,ZoneFrames,ZoneFrames,0}}));              // the top layer must reach 127
    assert(refused({{60,0,0,0,ZoneFrames,0},b}));assert(refused({{60,128,0,0,ZoneFrames,0}}));
    assert(refused({{128,127,0,0,ZoneFrames,0}}));assert(refused({{-1,127,0,0,ZoneFrames,0}}));
    assert(refused({a,b,c},2));assert(refused({a,b,c},-1));               // unknown flag bits
    assert(refused({{60,127,0,0,ZoneFrames,4000}},1));                    // a loop cannot ring out
    assert(!refused({{60,127,0,0,ZoneFrames,4000}}));
    assert(refused({{60,127,0,int(bank.pcm.size())-100,ZoneFrames,0}}));  // past the PCM
    {std::vector<LGSampleZone2> nine;for(int l=0;l<9;l++)nine.push_back({60,119+l,0,0,ZoneFrames,0});assert(refused(nine));
     nine.erase(nine.begin());assert(!refused(nine));                    // 8 layers (120…127) are fine
     std::vector<LGSampleZone2> variants;for(int v=0;v<17;v++)variants.push_back({60,127,v,0,ZoneFrames,0});assert(refused(variants));
     variants.pop_back();assert(!refused(variants));}                    // 16 variants are fine
    assert(lg_sample_create_v2(7999,bank.zones.data(),1,bank.pcm.data(),int(bank.pcm.size()),0)==nullptr);
    assert(lg_sample_create_v2(32000,bank.zones.data(),1,bank.pcm.data(),31,0)==nullptr);

    // 59 · LGS3: the same table, filled in place and sealed, renders sample for sample like LGS2
    // (thresholds, nearest zones, the borrow, the variants); up to 16 layers switch at their tops.
    int layers16=0;
    {
        std::vector<LGSampleZone3> zones;
        for(const auto &z:bank.zones){LGSampleZone3 x{};x.pitch=z.pitch;x.velocityTop=z.velocityTop;x.variant=z.variant;x.offset=z.offset;x.frames=z.frames;x.residentFrames=z.frames;zones.push_back(x);}
        int16_t *pcm=nullptr;
        auto *v3=lg_sample_alloc_v3(32000,zones.data(),int(zones.size()),int(bank.pcm.size()),0,&pcm);assert(v3&&pcm);
        std::copy(bank.pcm.begin(),bank.pcm.end(),pcm);assert(lg_sample_seal(v3)==1);
        assert(play(v3,steps,frameOfTick(int(cases.size())*960))==play(v2,steps,frameOfTick(int(cases.size())*960)));
        assert(play(v3,borrowed,frameOfTick(2880))==play(v2,borrowed,frameOfTick(2880)));
        assert(play(v3,hard,frameOfTick(16*960),&identity)==first);
        lg_sample_release(v3);
        // 16 layers at A4 (tops 8, 16 … 120, 127), layer l at amplitude l + 1.
        std::vector<LGSampleZone3> sixteen;
        for(int l=0;l<16;l++){LGSampleZone3 x{};x.pitch=69;x.velocityTop=l<15?8*(l+1):127;x.offset=l*ZoneFrames;x.frames=ZoneFrames;x.residentFrames=ZoneFrames;sixteen.push_back(x);}
        auto *deep=lg_sample_alloc_v3(32000,sixteen.data(),16,16*ZoneFrames,0,&pcm);assert(deep&&pcm);
        for(int l=0;l<16;l++)for(int i=0;i<ZoneFrames;i++)pcm[size_t(l*ZoneFrames+i)]=int16_t(1500*(l+1)*std::sin(2*Pi*hz(69)*i/32000.0)*std::min(1.0,(ZoneFrames-i)/320.0));
        assert(lg_sample_seal(deep)==1);
        std::vector<LGNote> ladder;std::vector<std::pair<int,int>> expected;
        for(int l=0;l<16;l++){const int top=l<15?8*(l+1):127;for(int v:{top,std::min(127,top+1)}){if(v==top+1&&l==15)continue;expected.push_back({v,v==top?l:l+1});ladder.push_back({int(ladder.size())*960,720,69,v,0,-1,0});}}
        const auto played=play(deep,ladder,frameOfTick(int(ladder.size())*960));
        for(size_t i=0;i<ladder.size();i++){
            const double m=goertzel(played,frameOfTick(int(i)*960)+2400,9600,hz(69))*127/expected[i].first;
            const double reference=goertzel(played,frameOfTick(0)+2400,9600,hz(69))*127/expected[0].first;
            assert(std::abs(m/reference-double(expected[i].second+1))<0.05*(expected[i].second+1));
            layers16++;
        }
        lg_sample_release(deep);
    }
    assert(renderAllocations==0);

    lg_sample_release(v2);
    std::printf("Velocity layers: tops 60/104/127 switch exactly; each layer finds its own nearest zone; E3…D6 within %.2f cents in every layer; variants follow the seed (%d of 16 hard hits on variant 1, repeatable); bit 0 rings out; 384 zones and 8 000 000 frames pass, one more fails; bad tables refused; LGS3 renders like LGS2 and switches 16 layers (%d steps); 0 render allocations\n",worst,ones,layers16);
}
