// 65 · Per-track instrument realism (lg_track_realism): count 0, all-zero tracks and a cleared table
// are bit-identical to never calling it (built-in, synth, LGS1, LGS2, mono and stereo LGS3 voices,
// with feel and expression); a stereo bank keeps its recorded side by `width` (84: a take with sound in
// one channel only is a mono recording and plays in the centre); `keySpread` puts
// low notes left and high notes right; `ensemble` widens a track with its lows in the centre; the
// stereo fields keep the track's energy over both channels, the side's taken from the centre (constant
// power: a voice's mono sum plays at its stereo gain), so realism leaves a track's loudness where it
// was (a negative keySpread mirrors the spread); `borrow` gives a single-variant bank round robin from
// its neighbours, deterministically, at the note's own level and never from a neighbour that rings
// much shorter or sounds much brighter; `damp` stops a ringing string at its note-off; invalid values are
// refused; rendering never allocates.
#include "GrillaKernel.h"
#include <algorithm>
#include <array>
#include <atomic>
#include <cassert>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <tuple>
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
struct Stereo {std::vector<float> l,r;};
bool same(const Stereo &a,const Stereo &b){return a.l.size()==b.l.size()&&std::memcmp(a.l.data(),b.l.data(),a.l.size()*sizeof(float))==0&&std::memcmp(a.r.data(),b.r.data(),a.r.size()*sizeof(float))==0;}

// A 2 s LGS3 bank at 32 kHz: one zone per pitch in `pitches`, each a sine at its pitch whose level
// is `levels[i]`; stereo banks carry `left` × the sine on the left and `right` × it on the right.
LGSampleBank *bank(const std::vector<int> &pitches,const std::vector<double> &levels,bool stereo=false,double right=0,double left=1,int32_t flags=0){
    const int frames=64000,count=int(pitches.size()),channels=stereo?2:1;
    std::vector<LGSampleZone3> zones(static_cast<size_t>(count));
    for(int i=0;i<count;i++){auto &z=zones[size_t(i)];z={};z.pitch=pitches[size_t(i)];z.velocityTop=127;z.offset=i*frames;z.frames=frames;z.residentFrames=frames;}
    int16_t *pcm=nullptr;auto *b=lg_sample_alloc_v3(32000,zones.data(),count,frames*count,flags|(stereo?LG_V3_STEREO:0),&pcm);assert(b&&pcm);
    for(int i=0;i<count;i++){
        const double hz=(flags&LG_V3_KIT)?220:440*std::exp2((pitches[size_t(i)]-69)/12.0);
        for(int f=0;f<frames;f++){
            const double x=levels[size_t(i)]*9000*std::sin(2*Pi*hz*f/32000.0)*std::min(1.0,(frames-f)/320.0);
            const size_t at=size_t(i*frames+f)*size_t(channels);
            pcm[at]=int16_t(std::lround(stereo?x*left:x));if(stereo)pcm[at+1]=int16_t(std::lround(x*right));
        }
    }
    assert(lg_sample_seal(b)==1);return b;
}

// The bypass fixture: built-in voices and pads, an LGS1 track, an LGS2 track, a mono and a stereo
// LGS3 track and a synth track, with feel on two tracks and expression on one.
Stereo bypass(void(*setup)(LGKernel*)){
    std::vector<int16_t> pcm(32000);for(int i=0;i<32000;i++)pcm[size_t(i)]=int16_t(8000*std::sin(2*Pi*330*i/32000.0)*std::min(1.0,(32000-i)/320.0));
    const LGSampleZone one{60,0,32000,0};auto *lgs1=lg_sample_create(32000,&one,1,pcm.data(),32000);
    const LGSampleZone2 two{62,127,0,0,32000,0};auto *lgs2=lg_sample_create_v2(32000,&two,1,pcm.data(),32000,0);
    auto *mono=bank({57,60,63},{1,0.8,0.6}),*wide=bank({64},{1},true,0.3);
    auto *k=lg_create(rate);assert(k&&lgs1&&lgs2);
    std::vector<LGNote> notes;
    for(int q=0;q<4;q++){notes.push_back({q*960,120,36,110,1,0,1});notes.push_back({q*960+480,120,38,90,1,2,1});}
    for(int t:{0,2,3,4,5,6})for(int n=0;n<4;n++)notes.push_back({n*960,700+n*100,55+t*2+n,60+n*15,t,-1,t==0?0:2});
    std::sort(notes.begin(),notes.end(),[](const LGNote&a,const LGNote&b){return a.tick<b.tick;});
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};instruments[2]=lgs1;instruments[3]=lgs2;instruments[4]=mono;instruments[5]=wide;
    std::array<LGProjectTrack,7> tracks{{{{-6,0,1},2,0,0,101},{{-6,0,1},2,1,9,102},{{-6,0,1},2,2,1,103},{{-6,0,1},2,0,2,104},{{-6,0,1},2,3,3,105},{{-6,0.3f,1},2,0,4,106},{{-6,0,1},2,0,5,107}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840,1,1,1,tracks.data(),7,-3,0,0,instruments.data(),pads.data()));
    LGSynthPatch patch{0,0.6f,0.3f,0.01f,0.2f,0.6f,0.3f};assert(lg_synth(k,6,&patch));
    std::array<LGTrackFeel,7> feel{};feel[3].releaseSeconds=0.6f;feel[3].velocityCurve=1.2f;feel[4].sameNoteFadeMs=40;feel[4].velocityTone=1;feel[5].velocityTone=0.5f;feel[5].pitchCents=5;
    assert(lg_track_feel(k,feel.data(),7));
    std::array<LGTrackExpression,7> expression{};expression[5].vibratoCents=20;assert(lg_track_expression(k,expression.data(),7));
    if(setup)setup(k);
    lg_seek(k,0);std::array<float,1> a{},b{};lg_render(k,a.data(),b.data(),1);lg_play(k,1);
    const int frames=int(rate*2.5);
    Stereo out{std::vector<float>(size_t(frames)),std::vector<float>(size_t(frames))};
    for(int pos=0;pos<frames;pos+=256){const int n=std::min(256,frames-pos);insideRender=true;lg_render(k,out.l.data()+pos,out.r.data()+pos,n);insideRender=false;}
    lg_destroy(k);lg_sample_release(lgs1);lg_sample_release(lgs2);lg_sample_release(mono);lg_sample_release(wide);
    return out;
}

Stereo play(LGSampleBank *b,const std::vector<LGNote> &notes,int frames,const LGTrackRealism *realism,const LGTrackFeel *feel=nullptr,float gainDB=0,float pan=0,bool kit=false){
    auto *k=lg_create(rate);assert(k);
    std::array<LGSampleBank*,8> instruments{};std::array<LGSampleBank*,16> pads{};if(kit)pads.fill(b);else instruments[0]=b;
    std::array<LGProjectTrack,1> tracks={{{{gainDB,pan,1},2,kit?1:0,0,77}}};
    assert(lg_submit_project_samples(k,notes.data(),int(notes.size()),120,0,3840*16,0,1,1,tracks.data(),1,0,0,0,instruments.data(),pads.data()));
    if(feel)assert(lg_track_feel(k,feel,1));
    if(realism)assert(lg_track_realism(k,realism,1));
    lg_seek(k,0);std::array<float,1> a{},c{};lg_render(k,a.data(),c.data(),1);lg_play(k,1);
    Stereo out{std::vector<float>(size_t(frames)),std::vector<float>(size_t(frames))};
    for(int pos=0;pos<frames;pos+=64){insideRender=true;lg_render(k,out.l.data()+pos,out.r.data()+pos,std::min(64,frames-pos));insideRender=false;}
    lg_destroy(k);return out;
}
double energy(const std::vector<float> &v,int from,int to){double s=0;for(int i=from;i<to;i++)s+=double(v[size_t(i)])*v[size_t(i)];return s;}
double sideEnergy(const Stereo &s,int from,int to){double e=0;for(int i=from;i<to;i++){const double d=0.5*(double(s.l[size_t(i)])-s.r[size_t(i)]);e+=d*d;}return e;}
double midEnergy(const Stereo &s,int from,int to){double e=0;for(int i=from;i<to;i++){const double m=0.5*(double(s.l[size_t(i)])+s.r[size_t(i)]);e+=m*m;}return e;}
// The largest difference between the mono sum L+R of `b` and that of `a` at `scale`.
double monoDifference(const Stereo &a,const Stereo &b,double scale=1){double d=0;for(size_t i=0;i<a.l.size();i++)d=std::max(d,std::abs(scale*(double(a.l[i])+a.r[i])-(double(b.l[i])+b.r[i])));return d;}
// The energy of both channels.
double power(const Stereo &s,int from,int to){return energy(s.l,from,to)+energy(s.r,from,to);}
double peak(const Stereo &s){double p=0;for(size_t i=0;i<s.l.size();i++)p=std::max({p,double(std::abs(s.l[i])),double(std::abs(s.r[i]))});return p;}
// Loudness over both channels as a meter reads it: the BS.1770 K-weighting at 48 kHz (the head's
// shelf and the RLB high-pass), the channels' mean squares summed, in LUFS (ungated: one passage).
double loudness(const Stereo &s,int from,int to){
    double sum=0;
    for(const auto *channel:{&s.l,&s.r}){
        double x1=0,x2=0,y1=0,y2=0,z1=0,z2=0;
        for(int i=0;i<to;i++){
            const double x=(*channel)[size_t(i)];
            const double y=1.53512485958697*x-2.69169618940638*x1+1.19839281085285*x2+1.69065929318241*y1-0.73248077421585*y2;
            const double z=y-2*y1+y2+1.99004745483398*z1-0.99007225036621*z2;
            x2=x1;x1=x;y2=y1;y1=y;z2=z1;z1=z;
            if(i>=from)sum+=z*z;
        }
    }
    return -0.691+10*std::log10(sum/double(to-from));
}
// A recorded-instrument stand-in: an LGS3 bank at 32 kHz, one 2 s zone per pitch of six harmonics
// (1/k), struck (decaying, lows longer) or bowed (sustained). A stereo bank has the tone on the left
// and, on the right, 0.6 × it plus the same harmonics in other phases: a side partly correlated with
// its mid, louder in one channel, as a close-miked recording is.
LGSampleBank *instrument(const std::vector<int> &pitches,bool struck,bool stereo){
    const int frames=64000,count=int(pitches.size()),channels=stereo?2:1;
    std::vector<LGSampleZone3> zones(static_cast<size_t>(count));
    for(int i=0;i<count;i++){auto &z=zones[size_t(i)];z={};z.pitch=pitches[size_t(i)];z.velocityTop=127;z.offset=i*frames;z.frames=frames;z.residentFrames=frames;}
    int16_t *pcm=nullptr;auto *b=lg_sample_alloc_v3(32000,zones.data(),count,frames*count,stereo?LG_V3_STEREO:0,&pcm);assert(b&&pcm);
    for(int i=0;i<count;i++){
        const double hz=440*std::exp2((pitches[size_t(i)]-69)/12.0),decay=struck?1+pitches[size_t(i)]/40.0:0;
        for(int f=0;f<frames;f++){
            const double t=f/32000.0,envelope=std::exp(-decay*t)*std::min(1.0,t/0.002)*std::min(1.0,(frames-f)/320.0);
            double left=0,other=0;
            for(int k=1;k<=6;k++){left+=std::sin(2*Pi*hz*k*t)/k;other+=std::sin(2*Pi*hz*k*t+1.3*k)/k;}
            const size_t at=size_t(i*frames+f)*size_t(channels);
            pcm[at]=int16_t(std::lround(5000*left*envelope));if(stereo)pcm[at+1]=int16_t(std::lround(5000*(0.6*left+0.5*other)*envelope));
        }
    }
    assert(lg_sample_seal(b)==1);return b;
}
// The loudness change of a render against its reference, printed, within `tolerance` LU.
bool neutral(const char *label,const Stereo &s,const Stereo &reference,int frames,double tolerance){
    const double change=loudness(s,0,frames)-loudness(reference,0,frames);
    std::printf("instrument_realism: %-34s %+.2f LU (side/mid %.2f)\n",label,change,std::sqrt(sideEnergy(s,0,frames)/std::max(1e-30,midEnergy(s,0,frames))));
    std::fflush(stdout);
    return std::abs(change)<tolerance;
}
}

int main(){
    // Bypass.
    const auto base=bypass(nullptr);
    assert(same(base,bypass([](LGKernel*k){assert(lg_track_realism(k,nullptr,0)==1);})));
    assert(same(base,bypass([](LGKernel*k){std::array<LGTrackRealism,8> zero{};assert(lg_track_realism(k,zero.data(),8)==1);})));
    assert(same(base,bypass([](LGKernel*k){std::array<LGTrackRealism,7> r{};for(auto &x:r)x={1,1,1,4,2};assert(lg_track_realism(k,r.data(),7)==1);assert(lg_track_realism(k,nullptr,0)==1);})));
    assert(!same(base,bypass([](LGKernel*k){std::array<LGTrackRealism,7> r{};r[5].width=1;assert(lg_track_realism(k,r.data(),7)==1);})));
    assert(!same(base,bypass([](LGKernel*k){std::array<LGTrackRealism,7> r{};r[4].keySpread=0.5f;assert(lg_track_realism(k,r.data(),7)==1);})));
    assert(!same(base,bypass([](LGKernel*k){std::array<LGTrackRealism,7> r{};r[3].ensemble=0.5f;assert(lg_track_realism(k,r.data(),7)==1);})));
    assert(renderAllocations==0);

    // Validation.
    {
        auto *k=lg_create(rate);assert(k);
        LGTrackRealism r{1,1,1,4,2};assert(lg_track_realism(k,&r,1)==1);
        std::array<LGTrackRealism,9> nine{};assert(lg_track_realism(k,nine.data(),9)==0);
        assert(lg_track_realism(nullptr,&r,1)==0&&lg_track_realism(k,nullptr,1)==0&&lg_track_realism(k,&r,-1)==0);
        const auto bad=[&](auto change){auto x=r;change(x);return lg_track_realism(k,&x,1)==0;};
        assert(bad([](LGTrackRealism &x){x.width=1.01f;}));assert(bad([](LGTrackRealism &x){x.keySpread=-1.1f;}));assert(bad([](LGTrackRealism &x){x.keySpread=1.1f;}));
        assert(bad([](LGTrackRealism &x){x.ensemble=2;}));assert(bad([](LGTrackRealism &x){x.borrow=4.5f;}));assert(bad([](LGTrackRealism &x){x.damp=2.1f;}));assert(bad([](LGTrackRealism &x){x.damp=-0.1f;}));
        assert(bad([](LGTrackRealism &x){x.width=std::numeric_limits<float>::quiet_NaN();}));
        assert(bad([](LGTrackRealism &x){x.borrow=std::numeric_limits<float>::infinity();}));
        lg_destroy(k);
    }

    const int frames=int(rate*1.5);
    // Width: a stereo bank (right = 0.3 × left) plays as the mean of its channels with width 0 and
    // keeps its recorded side with width 1 at the energy the mean had: the mono sum plays at
    // 1/√(1 + side²/mid²) of the recording's.
    {
        auto *b=bank({69},{1},true,0.3);
        const std::vector<LGNote> note{{0,960,69,110,0,-1,0}};
        const LGTrackRealism off{},on{1,0,0,0,0},half{0.5f,0,0,0,0};
        const auto flat=play(b,note,frames,&off),wide=play(b,note,frames,&on),some=play(b,note,frames,&half);
        assert(same(flat,play(b,note,frames,nullptr)));
        assert(sideEnergy(flat,0,frames)==0);
        // Recorded side/mid = (1 − 0.3)/(1 + 0.3).
        const double ratio=std::sqrt(sideEnergy(wide,4800,24000)/midEnergy(wide,4800,24000));
        assert(std::abs(ratio-0.7/1.3)<0.01);
        assert(std::abs(std::sqrt(sideEnergy(some,4800,24000)/midEnergy(some,4800,24000))-0.5*0.7/1.3)<0.01);
        assert(energy(wide.l,4800,24000)>energy(wide.r,4800,24000)*5);
        assert(std::abs(power(wide,4800,24000)/power(flat,4800,24000)-1)<0.005);
        assert(std::abs(power(some,4800,24000)/power(flat,4800,24000)-1)<0.005);
        assert(monoDifference(flat,wide,1/std::sqrt(1+0.7*0.7/(1.3*1.3)))<1e-3);
        // With the feel's velocity tone the side goes through the same tone.
        LGTrackFeel feel{};feel.velocityTone=1;
        const std::vector<LGNote> soft{{0,960,69,40,0,-1,0}};
        const auto toned=play(b,soft,frames,&on,&feel);
        assert(std::abs(std::sqrt(sideEnergy(toned,4800,24000)/midEnergy(toned,4800,24000))-0.7/1.3)<0.02);
        // The fader moves the side with the track: −60 dB is 60 dB down in both.
        const auto quiet=play(b,note,frames,&on,nullptr,-20);
        assert(std::abs(10*std::log10(sideEnergy(wide,4800,24000)/sideEnergy(quiet,4800,24000))-20)<0.1);
        lg_sample_release(b);
    }
    // 84 · A take that sounds in one channel only is a mono recording its pack holds panned to one side: it
    // has no side to keep, so with width 1 it plays in the centre, sample for sample as with width 0, on a
    // melodic track and on a kit pad, whichever channel holds it. Beside it in the same bank a take with a
    // recorded side keeps it, and so does one whose other channel is 34 dB down.
    {
        const LGTrackRealism off{},on{1,0,0,0,0};
        const std::vector<LGNote> note{{0,960,69,110,0,-1,0}},pad{{0,960,36,110,0,3,1}};
        for(const auto &[left,right]:{std::pair{1.0,0.0},std::pair{0.0,1.0}}){
            auto *melodic=bank({69},{1},true,right,left),*kit=bank({3},{1},true,right,left,LG_V3_KIT);
            const auto wide=play(melodic,note,frames,&on),hit=play(kit,pad,frames,&on,nullptr,0,0,true);
            assert(power(wide,4800,24000)>1e-3&&power(hit,4800,24000)>1e-3);
            assert(sideEnergy(wide,0,frames)==0&&sideEnergy(hit,0,frames)==0);
            assert(same(wide,play(melodic,note,frames,&off)));
            assert(same(hit,play(kit,pad,frames,&off,nullptr,0,0,true)));
            // The fader's pan still moves it, and a key spread still places a melodic note.
            const auto right20=play(kit,pad,frames,&on,nullptr,0,0.5f,true);
            assert(energy(right20.r,4800,24000)>energy(right20.l,4800,24000)*2);
            lg_sample_release(melodic);lg_sample_release(kit);
        }
        auto *b=bank({69},{1},true,0.02);
        const auto close=play(b,note,frames,&on);
        assert(std::abs(std::sqrt(sideEnergy(close,4800,24000)/midEnergy(close,4800,24000))-0.98/1.02)<0.01);
        lg_sample_release(b);
    }
    // Key spread: low notes left, high notes right, the centre in the middle, at the note's own
    // energy (a constant-power pan: the mono sum at 1/√(1 + position²)).
    {
        auto *b=bank({40,64,100},{1,1,1});
        const LGTrackRealism spread{0,0.6f,0,0,0},off{};
        for(int pitch:{40,64,100}){
            const std::vector<LGNote> note{{0,960,pitch,100,0,-1,0}};
            const auto s=play(b,note,frames,&spread),flat=play(b,note,frames,&off);
            const double l=energy(s.l,2400,24000),r=energy(s.r,2400,24000);
            if(pitch==40)assert(l>r*4);
            if(pitch==64)assert(std::abs(l-r)<1e-6*std::max(l,r)+1e-12);
            if(pitch==100)assert(r>l*4);
            const double position=0.6*std::clamp((64-pitch)/36.0,-1.0,1.0);
            assert(std::abs(power(s,0,frames)/power(flat,0,frames)-1)<1e-4);
            assert(monoDifference(flat,s,1/std::sqrt(1+position*position))<1e-5);
            // Negative: mirrored (a string section from the hall: high notes left).
            const LGTrackRealism hall{0,-0.6f,0,0,0};
            const auto m=play(b,note,frames,&hall);
            if(pitch==40)assert(energy(m.r,2400,24000)>energy(m.l,2400,24000)*4);
            if(pitch==100)assert(energy(m.l,2400,24000)>energy(m.r,2400,24000)*4);
        }
        lg_sample_release(b);
    }
    // Ensemble: a track gets a side from its own sound, its lows kept in the centre; the side's energy
    // comes out of the centre's highs, so the track's stays and its lows keep their level.
    {
        auto *b=bank({33,93},{1,1});
        const LGTrackRealism wide{0,0,1,0,0},off{};
        const std::vector<LGNote> low{{0,1920,33,100,0,-1,0}},high{{0,1920,93,100,0,-1,0}};
        const auto lowWide=play(b,low,frames,&wide),highWide=play(b,high,frames,&wide);
        const double lowRatio=sideEnergy(lowWide,4800,48000)/midEnergy(lowWide,4800,48000);
        const double highRatio=sideEnergy(highWide,4800,48000)/midEnergy(highWide,4800,48000);
        assert(highRatio>0.3&&highRatio<1.5);
        assert(lowRatio<highRatio*0.15);
        const auto highFlat=play(b,high,frames,&off),lowFlat=play(b,low,frames,&off);
        assert(std::abs(power(highWide,4800,48000)/power(highFlat,4800,48000)-1)<0.02);
        assert(std::abs(power(lowWide,4800,48000)/power(lowFlat,4800,48000)-1)<0.02);
        assert(midEnergy(lowWide,4800,48000)>0.9*midEnergy(lowFlat,4800,48000));
        assert(peak(highWide)<1);
        lg_sample_release(b);
    }
    // Borrow: one zone per pitch, each at its own level and with its own second harmonic (the
    // neighbours' in another phase, about 200 cents brighter); repeated A4s keep their zone with
    // borrow 0, and about half of them play a neighbour (F#4 / C5, transposed to A4, at A4's level)
    // with borrow 3, the same in every render; a neighbour farther than `borrow` is never used.
    {
        const std::vector<int> pitches{66,69,72,80};const std::vector<double> levels{0.5,1,0.6,0.1},harmonics{0.6,0.4,0.6,0.6},phases{Pi/2,0,Pi/2,Pi/2};
        const int frames=64000,count=4;
        std::vector<LGSampleZone3> zones(4);
        for(int i=0;i<count;i++){auto &z=zones[size_t(i)];z={};z.pitch=pitches[size_t(i)];z.velocityTop=127;z.offset=i*frames;z.frames=frames;z.residentFrames=frames;}
        int16_t *pcm=nullptr;auto *b=lg_sample_alloc_v3(32000,zones.data(),count,frames*count,0,&pcm);assert(b&&pcm);
        for(int i=0;i<count;i++){
            const double hz=440*std::exp2((pitches[size_t(i)]-69)/12.0);
            for(int f=0;f<frames;f++)pcm[size_t(i*frames+f)]=int16_t(std::lround(levels[size_t(i)]*7000*(std::sin(2*Pi*hz*f/32000.0)+harmonics[size_t(i)]*std::sin(4*Pi*hz*f/32000.0+phases[size_t(i)]))*std::min(1.0,(frames-f)/320.0)));
        }
        assert(lg_sample_seal(b)==1);
        std::vector<LGNote> notes;for(int i=0;i<32;i++)notes.push_back({i*480,240,69,100,0,-1,0});
        const int length=int(rate*8.5);
        const LGTrackRealism off{},lend{0,0,0,3,0},near{0,0,0,2,0};
        const auto plain=play(b,notes,length,&off),borrowed=play(b,notes,length,&lend),again=play(b,notes,length,&lend),close=play(b,notes,length,&near);
        assert(same(borrowed,again));
        assert(same(plain,close));
        int own=0,lent=0;
        for(int i=0;i<32;i++){
            const int at=int(i*0.25*rate)+480,to=at+4800;
            double cross=0;for(int f=at;f<to;f++)cross+=double(borrowed.l[size_t(f)])*plain.l[size_t(f)];
            const double a=energy(borrowed.l,at,to),p=energy(plain.l,at,to),correlation=cross/std::sqrt(a*p),level=std::sqrt(a/p);
            if(correlation>0.999&&std::abs(level-1)<0.02)own++;
            else if(correlation<0.95&&std::abs(level-1)<0.12)lent++;   // another take, at the note's own level
        }
        assert(own+lent==32&&own>=8&&lent>=8);
        lg_sample_release(b);
    }
    // Borrow never takes a neighbour that would cut a ringing note short: an unlooped B4 of 0.5 s
    // is never lent to an A4 of 2 s.
    {
        std::vector<LGSampleZone3> zones(2);
        zones[0]={};zones[0].pitch=69;zones[0].velocityTop=127;zones[0].frames=64000;zones[0].residentFrames=64000;
        zones[1]={};zones[1].pitch=71;zones[1].velocityTop=127;zones[1].offset=64000;zones[1].frames=16000;zones[1].residentFrames=16000;
        int16_t *pcm=nullptr;auto *b=lg_sample_alloc_v3(32000,zones.data(),2,80000,0,&pcm);assert(b&&pcm);
        for(int f=0;f<80000;f++)pcm[f]=int16_t(std::lround(9000*std::sin(2*Pi*(f<64000?440.0:493.88)*f/32000.0)*std::min(1.0,((f<64000?64000:80000)-f)/320.0)));
        assert(lg_sample_seal(b)==1);
        std::vector<LGNote> notes;for(int i=0;i<16;i++)notes.push_back({i*960,900,69,100,0,-1,0});
        const LGTrackRealism off{},lend{0,0,0,2,0};
        assert(same(play(b,notes,int(rate*8.5),&off),play(b,notes,int(rate*8.5),&lend)));
        lg_sample_release(b);
    }
    // Borrow never takes a neighbour that sounds much brighter: a B4 with a strong third harmonic
    // (an octave brighter in RMS frequency) is never lent to a pure A4.
    {
        std::vector<LGSampleZone3> zones(2);
        zones[0]={};zones[0].pitch=69;zones[0].velocityTop=127;zones[0].frames=64000;zones[0].residentFrames=64000;
        zones[1]={};zones[1].pitch=71;zones[1].velocityTop=127;zones[1].offset=64000;zones[1].frames=64000;zones[1].residentFrames=64000;
        int16_t *pcm=nullptr;auto *b=lg_sample_alloc_v3(32000,zones.data(),2,128000,0,&pcm);assert(b&&pcm);
        for(int f=0;f<64000;f++){
            const double fade=std::min(1.0,(64000-f)/320.0),t=f/32000.0;
            pcm[f]=int16_t(std::lround(9000*std::sin(2*Pi*440*t)*fade));
            pcm[64000+f]=int16_t(std::lround(6000*(std::sin(2*Pi*493.88*t)+0.8*std::sin(6*Pi*493.88*t))*fade));
        }
        assert(lg_sample_seal(b)==1);
        std::vector<LGNote> notes;for(int i=0;i<16;i++)notes.push_back({i*960,900,69,100,0,-1,0});
        const LGTrackRealism off{},lend{0,0,0,2,0};
        assert(same(play(b,notes,int(rate*8.5),&off),play(b,notes,int(rate*8.5),&lend)));
        lg_sample_release(b);
    }
    // Damp: a ringing bank rings its 2 s sample out after a 0.25 s note; with damp 0.1 s it is silent
    // 0.35 s in, and a note longer than its sample is left alone.
    {
        std::vector<LGSampleZone3> zones(1);zones[0]={};zones[0].pitch=69;zones[0].velocityTop=127;zones[0].frames=64000;zones[0].residentFrames=64000;
        int16_t *pcm=nullptr;auto *b=lg_sample_alloc_v3(32000,zones.data(),1,64000,LG_V3_RINGS_OUT,&pcm);assert(b&&pcm);
        for(int f=0;f<64000;f++)pcm[f]=int16_t(std::lround(9000*std::sin(2*Pi*440*f/32000.0)*std::exp(-f/64000.0)*std::min(1.0,(64000-f)/320.0)));
        assert(lg_sample_seal(b)==1);
        const std::vector<LGNote> note{{0,480,69,100,0,-1,0}},whole{{0,3840,69,100,0,-1,0}};
        const LGTrackRealism off{},damped{0,0,0,0,0.1f};
        const auto ring=play(b,note,frames,&off),stop=play(b,note,frames,&damped);
        const int after=int(rate*0.4);
        assert(energy(ring.l,after,after+4800)>1e-3);
        assert(energy(stop.l,after,after+4800)<energy(ring.l,after,after+4800)*1e-5);
        assert(energy(stop.l,int(rate*0.1),int(rate*0.2))==energy(ring.l,int(rate*0.1),int(rate*0.2)));
        assert(same(play(b,whole,frames,&off),play(b,whole,frames,&damped)));
        lg_sample_release(b);
    }
    // Loudness: the stereo fields move a voice's energy across the field and never add to it (a
    // constant-power law), so a track with realism is as loud as without it on a meter that reads
    // both channels (K-weighted): a mono piano with its key spread, ensemble and round robin, a
    // section's width, the widest settings, and a stereo bank's recorded side; on a panned track
    // too, where a low line spreads all to one side. Each keeps its stereo image.
    {
        const std::vector<int> keys{36,42,48,54,60,66,72,78,84,90,96};
        auto *piano=instrument(keys,true,false),*section=instrument(keys,false,false),*wide=instrument(keys,true,true);
        // Four bars of chords from the bass register to the top, a voicing a beat, velocities 80…104.
        const int voicings[4][5]={{36,48,55,64,72},{41,53,60,69,77},{43,55,62,71,79},{38,50,57,65,84}};
        std::vector<LGNote> chords;
        for(int bar=0;bar<4;bar++)for(int beat=0;beat<4;beat++)for(int pitch:voicings[bar])chords.push_back({bar*3840+beat*960,900,pitch,80+((pitch+beat)%4)*8,0,-1,0});
        // A left-hand line in eighths, every note in the low register (key spread: all to the left).
        std::vector<LGNote> line;
        for(int i=0;i<32;i++)line.push_back({i*480,450,36+(i*5)%12,96,0,-1,0});
        const int length=int(rate*8.5);
        const LGTrackRealism off{},pianoRealism{0,0.35f,0.1f,2,0},spread{0,0.35f,0,0,0},widest{0,1,0,0,0},ensemble{0,0,0.45f,0,0},
            fullEnsemble{0,0,1,0,0},sectionRealism{0,-0.25f,0.45f,0,0},recorded{1,0,0,0,0},recordedPiano{1,0.35f,0.1f,2,0},everything{1,1,1,0,0};
        const auto flat=play(piano,chords,length,&off),bowed=play(section,chords,length,&off),mean=play(wide,chords,length,&off),stereo=play(wide,chords,length,&recorded);
        const auto left=play(piano,chords,length,&off,nullptr,0,-0.5f),right=play(section,chords,length,&off,nullptr,0,0.6f),low=play(piano,line,length,&off,nullptr,0,0.5f);
        assert(sideEnergy(flat,0,length)==0&&sideEnergy(mean,0,length)==0);
        // Realism moves the image: the side's energy is not the reference's (wider in the centre; a
        // panned low line spreads back towards the middle).
        const auto moved=[&](const Stereo &s,const Stereo &reference){return std::abs(sideEnergy(s,0,length)-sideEnergy(reference,0,length))>0.002*midEnergy(s,0,length);};
        for(const auto &[label,bank,notes,realism,pan,reference,tolerance]:{
                std::make_tuple("piano (spread, ensemble, borrow)",piano,&chords,&pianoRealism,0.f,&flat,0.5),
                std::make_tuple("key spread 0.35",piano,&chords,&spread,0.f,&flat,0.05),std::make_tuple("key spread 1",piano,&chords,&widest,0.f,&flat,0.15),
                std::make_tuple("ensemble 0.45",piano,&chords,&ensemble,0.f,&flat,0.05),std::make_tuple("ensemble 1",piano,&chords,&fullEnsemble,0.f,&flat,0.1),
                std::make_tuple("section (hall spread, ensemble)",section,&chords,&sectionRealism,0.f,&bowed,0.05),
                std::make_tuple("stereo bank: recorded side",wide,&chords,&recorded,0.f,&mean,0.1),
                std::make_tuple("stereo piano with realism",wide,&chords,&recordedPiano,0.f,&stereo,0.5),
                std::make_tuple("stereo bank: everything at 1",wide,&chords,&everything,0.f,&mean,0.3),
                std::make_tuple("piano panned left",piano,&chords,&pianoRealism,-0.5f,&left,0.5),
                std::make_tuple("section panned right",section,&chords,&sectionRealism,0.6f,&right,0.05),
                std::make_tuple("low line panned right, spread 1",piano,&line,&widest,0.5f,&low,0.05)}){
            const auto s=play(bank,*notes,length,realism,nullptr,0,pan);
            assert(neutral(label,s,*reference,length,tolerance));
            assert(moved(s,*reference));
        }
        lg_sample_release(piano);lg_sample_release(section);lg_sample_release(wide);
    }
    assert(renderAllocations==0);
    std::puts("instrument_realism: ok");
    return 0;
}
