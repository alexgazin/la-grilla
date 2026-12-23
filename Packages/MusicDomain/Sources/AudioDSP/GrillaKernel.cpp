// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
#include "Convolution.hpp"
#include "VoiceChain.hpp"
#include <memory>
#include <new>
#include "GrillaKernel.h"
#include "PerformanceFX.hpp"
#include "PerformanceRuntime.hpp"
#include "MIDIHub.hpp"
#include "Equalizer.hpp"
#include "Reverb.hpp"
#include "StreamEngine.hpp"
#include "AudioStrip.hpp"
#include "SendDelay.hpp"
#include "Vocoder.hpp"
#include "LatencyProbe.hpp"
#include "GrillaTake.h"
// 61 · Hosted instrument slots and the tempo trim (group A) and mastering 2.0 (group M): their stages live in
// HostedInstruments.cpp and Master2.cpp; every hook below is gated by what their block start answered, so a
// kernel without an attached slot or an enabled master stage renders exactly as in build 60.
#include "GrillaHosted.h"
#include "GrillaMaster2.h"
#include "HostedInstruments.hpp"
#include "Master2.hpp"
// 60 · The live tune insert is group T's LiveTune.hpp. Until it is merged the lanes build without it:
// lg_audio_tune then refuses an enabled tune and every lane stays untuned (bit-identical).
#if __has_include("LiveTune.hpp")
#include "LiveTune.hpp"
#define GRILLA_LIVE_TUNE 1
#else
#define GRILLA_LIVE_TUNE 0
#endif
#include <chrono>
#include <complex>
#include <atomic>
#include <cmath>
#include <algorithm>
#include <array>
#include <vector>
#include <limits>
#include <tuple>
constexpr int MaxNotes=32768, MaxTracks=8, Master=8, Buses=9, MaxVoices=64, LegacyKitFrames=48000;
// 61 · The longest song: 256 bars of 3840 ticks (MusicDomain's maximumSongBars and songTickLimit). Was 128 bars
// (491,520); only bounds checks and the seek clamp read it, so songs within 128 bars play exactly as before.
constexpr int SongTickLimit=983040;
// 84 · The longest performance: the longest song at the slowest tempo (256 bars at 40 BPM, 1536 s). It was 384 s, the 64-bar song of
// build 38; the app asks for room for the longest song, so since 256 bars every Record under 160 BPM was refused without a word.
constexpr double PerformanceSeconds=double(SongTickLimit)/960*60/40;
constexpr double Pi=3.14159265358979323846;
// 58 · LGS2 limits (the LGS1 limits stay in lg_sample_create_with_release).
constexpr int V2MaxZones=384, V2MaxFrames=8000000, V2MaxLayers=8, V2MaxVariants=16;
// 59 · LGS3 limits: a full pack (every note × layers × RR + release zones) fits; the resident PCM
// (core banks, or the heads of a streamed pack) stays within 16 M frames.
constexpr int V3MaxZones=4096, V3MaxResident=16000000, V3MaxLayers=16, V3MaxVariants=16, V3MaxSeconds=60;
struct LGSampleBank {
    LGSampleBank()=default;
    LGSampleBank(const LGSampleBank&)=delete;
    LGSampleBank &operator=(const LGSampleBank&)=delete;
    ~LGSampleBank(){if(stream)lg_stream_close(stream);}
    std::atomic<int> references{1};
    int rate;
    bool ringsOut;
    std::vector<int16_t> pcm;
    std::array<LGSampleZone,128> nearest{};
    // I34: a pad bank with 2…4 layers (zone pitch = layer); 0 velocity split, 1 round robin.
    int layers=0,layerMode=0;
    // 58 · LGS2: velocity layers (ascending tops, the last 127), each with its own nearest
    // table of the variant-0 zone index, and the variant count of every zone's group.
    int v2Layers=0;
    std::array<int32_t,V2MaxLayers> v2Top{};
    std::array<std::array<int16_t,128>,V2MaxLayers> v2Nearest{};
    std::vector<LGSampleZone> v2Zones;
    std::vector<uint8_t> v2Variants;
    const LGSampleZone &v2Zone(int pitch,int velocity,uint64_t seed) const {
        int layer=0;const int v=std::clamp(velocity,1,127);
        while(layer<v2Layers-1&&v2Top[size_t(layer)]<v)layer++;
        const int first=v2Nearest[size_t(layer)][size_t(std::clamp(pitch,0,127))];
        const int variants=v2Variants[size_t(first)];
        return v2Zones[size_t(first+(variants>1?int(seed%uint64_t(variants)):0))];
    }
    // 59 · LGS3. A bank from lg_sample_alloc_v3 is unsealed until lg_sample_seal; every older
    // creator returns a sealed bank. Zones are kept sorted by (kind, pitch, velocityTop, variant),
    // so the variants of a group are adjacent; each kind has its own layers and nearest tables
    // (zone index, −1 = none: a kit pad the bank does not have).
    bool sealed=true,v3=false,hermite=false,kit=false,streamed=false;int channels=1;int32_t residentFrames=0;
    struct Zone3 {int32_t pitch,top,variant,kind,offset,frames,resident,loopStart,loopEnd;double tune;float gain;int64_t fileOffset;int32_t variants;float level=0,bright=0,sideShare=0,sideCross=0;};
    std::vector<Zone3> zones3;
    struct Table3 {int layers=0;std::array<int32_t,V3MaxLayers> top{};std::array<std::array<int16_t,128>,V3MaxLayers> nearest{};};
    std::array<Table3,2> tables3{};
    LGStreamFile *stream=nullptr;
    const Zone3 *pick3(int kind,int key,int velocity,uint64_t seed) const {
        const auto &t=tables3[size_t(kind)];
        if(t.layers==0||key<0||key>127)return nullptr;
        int layer=0;const int v=std::clamp(velocity,1,127);
        while(layer<t.layers-1&&t.top[size_t(layer)]<v)layer++;
        const int first=t.nearest[size_t(layer)][size_t(key)];
        if(first<0)return nullptr;
        const int variants=zones3[size_t(first)].variants;
        return &zones3[size_t(first+(variants>1?int(seed%uint64_t(variants)):0))];
    }
};
// 58 · SplitMix64 finaliser: the per-hit seed of (identity, tick + seedOrigin, pitch).
static inline uint64_t mix64(uint64_t z){z+=0x9E3779B97F4A7C15ull;z=(z^(z>>30))*0xBF58476D1CE4E5B9ull;z=(z^(z>>27))*0x94D049BB133111EBull;return z^(z>>31);}
// A uniform value in [-1, 1) drawn from the seed for one purpose (salt).
static inline double spread(uint64_t seed,uint64_t salt){return double(mix64(seed^(salt*0xD1B54A32D192ED03ull))>>11)*0x1p-52-1;}
// 58 · A smooth release, g = (1 + u)·e^−u with u running from 0 to RampEnd = 10 over the length:
// zero slope at the start (no click), −6 dB a sixth of the way in, below −60 dB over the last
// 8 % and −66 dB at the end, where the voice stops.
constexpr double RampEnd=10;
struct FeelRamp {
    double e=1,m=0,a=1,c=0,scale=1,last=1,end=0;bool on=false;
    // Restarting a running ramp continues from its current gain, so the level never jumps up.
    void start(double seconds,double rate,double age){scale=on?last:1;c=RampEnd/(std::max(1e-4,seconds)*rate);a=std::exp(-c);e=1;m=0;on=true;end=age+seconds;}
    double next(){last=scale*(1+m)*e;e*=a;m+=c;return last;}
};
// 58 · One track's feel (lg_track_feel), as the audio thread adopted it for this block.
struct FeelTrack {
    float release=0,sameFade=0,curve=0,tone=0,cents=0,gainDB=0,toneSpread=0,loopRelease=0;int32_t seedOrigin=0;uint64_t identity=0;
    bool hit() const {return release>0||curve>0||tone>0||cents>0||gainDB>0||toneSpread>0;}
};
namespace {
template<size_t N>
void replaceBanks(std::array<LGSampleBank*,N>& owned,LGSampleBank *const *banks){
    for(size_t i=0;i<N;i++){
        auto *next=banks?banks[i]:nullptr;
        if(owned[i]==next)continue;
        if(next)next->references.fetch_add(1,std::memory_order_relaxed);
        lg_sample_release(owned[i]);
        owned[i]=next;
    }
}
}
struct Snapshot {
    EQDesk eq{};
    std::atomic<int> state{0}, revision{-1};
    std::array<LGNote,MaxNotes> notes{};
    int count=0,start=0,end=15360,trackCount=0;
    double bpm=120;
    bool loop=true,hasProjectMix=false;
    uint64_t layoutToken=0,mixSequence=0;
    std::array<float,Buses> gain{},pan{};
    std::array<int32_t,MaxTracks> preset{},instruments{},midiChannels{};
    std::array<uint64_t,MaxTracks> trackKeys{};
    float filter=0,delay=0;
    std::array<LGSampleBank*,MaxTracks> sampleInstruments{};
    std::array<LGSampleBank*,16> samplePads{};
    ~Snapshot(){replaceBanks(sampleInstruments,nullptr);replaceBanks(samplePads,nullptr);}
    const LGSampleBank *sampleAt(int track,int pad) const {
        if(pad>=0&&pad<16)return samplePads[pad];
        return track>=0&&track<MaxTracks?sampleInstruments[track]:nullptr;
    }
};
struct MixSnapshot {EQDesk eq{};std::atomic<int> state{0};std::atomic<uint64_t> revision{0};int musicRevision=-1;std::array<float,Buses> gain{},pan{};float filter=0,delay=0;};
struct Voice { bool on=false; int pitch=0,track=0,pad=-1,instrument=0; double phase=0,age=0,duration=0; float velocity=0,level=0;int sourceKey=-1;bool keyDown=false;bool outputAllowed=true;int outputChannel=-1,outputPitch=0;uint32_t outputEpoch=0;uint64_t outputEndFrame=0;int presetVersion=1;double phaseStep=0,decayStep=1,decay=1;uint64_t ageFrames=0;float lastSample=0;double playbackRatio=1,attack=0.004,toneAlpha=1;double glideStep=1;int glideFrames=0;float toneState=0;std::array<double,4> partials{};
    const LGSampleBank *sample=nullptr;
    LGSampleZone zone{};
    double sampleCursor=0;
    // I55 synth voice state.
    bool synth=false;int wave=0;double svfA1=1,svfA2=0,svfA3=0,ic1=0,ic2=0;float lastEnv=0,releaseLevel=-1;double sA=0.005,sD=0.3,sS=0.7,sR=0.3,noteEnd=1e9;
    // 58 · Feel (lg_track_feel). A classic voice never sets any of these: `shaped` routes the
    // voice through the feel render path (release, fade, velocity tone).
    bool shaped=false,toneOn=false;double release=0,noteOff=1e9;FeelRamp rel{},fade{};float envGain=1;int noteVelocity=0;
    // 59 · A classic voice never sets any of these. `v3` routes reads through sampleFrameV3 (zone
    // tune/gain, Hermite, stereo downmix, streaming); `modOn` through modulate() (vibrato, tremolo,
    // the note's curve, the legato crossfade).
    bool v3=false,hermite=false,stereo=false,underrun=false,releaseSample=false,releaseArmed=false,modOn=false;
    const LGSampleBank::Zone3 *z3=nullptr;int32_t resident=0;float zoneGain=1;double releaseAt=1e9;int64_t tick=-1;uint64_t seed=0;
    int streamSlot=-1;uint32_t streamTag=0;uint64_t streamAvail=0;const int16_t *ring=nullptr;uint32_t ringMask=0;
    float vibCents=0,vibRate=0,vibDelay=0,tremDB=0;double vibPhase=0,modStart=0,modInto=0,modBend=1;float modGain=1,frameGain=1;uint32_t modCounter=0;
    const LGNoteCurve *curve=nullptr;const LGCurvePoint *curvePoints=nullptr;int curvePoint=0;
    int xfade=0,xfadeTotal=0;bool xfadeIn=false;
    // 65 · lg_track_realism: the share of a stereo zone's recorded side (sideWidth) and the key
    // position (sidePosition) of this voice; `side` is the zone's side frame as read, `sideOut` that
    // side after the voice's gains and tone. All 0 = no side (every voice before 65). `stereoGain`
    // scales the voice's mid and side together so that its side moves energy out of the centre
    // instead of adding it (1 without a side).
    float sideWidth=0,sidePosition=0,side=0,sideOut=0,sideTone=0,stereoGain=1;
    bool releasing() const {return (release>0&&age>=noteOff)||fade.on||releaseSample;}
    // When the note's key goes up (the release starts, or the 8 ms end fade of a classic voice).
    double noteEndTime() const {return synth?noteEnd:release>0?noteOff:duration;}
};
// I55: band-limited oscillator (polyBLEP), TPT state-variable low-pass (stable at any cutoff), ADSR.
static float synthFrame(Voice &v,double bend){
    const double dt=v.phaseStep*bend;v.phase+=dt;if(v.phase>=1)v.phase-=1;
    const auto blep=[dt](double t){if(t<dt){t/=dt;return t+t-t*t-1;}if(t>1-dt){t=(t-1)/dt;return t*t+t+t+1;}return 0.0;};
    double osc;
    if(v.wave==0)osc=2*v.phase-1-blep(v.phase);
    else if(v.wave==1){double t=v.phase+0.5;if(t>=1)t-=1;osc=(v.phase<0.5?1.0:-1.0)+blep(v.phase)-blep(t);}
    else osc=1-4*std::abs(v.phase-0.5);
    const double v3=osc-v.ic2,v1=v.svfA1*v.ic1+v.svfA2*v3,v2=v.ic2+v.svfA2*v.ic1+v.svfA3*v3;
    v.ic1=2*v1-v.ic1;v.ic2=2*v2-v.ic2;
    double env;
    if(v.age<v.noteEnd){env=v.age<v.sA?v.age/v.sA:v.sS+(1-v.sS)*std::exp(-5*(v.age-v.sA)/std::max(0.001,v.sD));v.lastEnv=float(env);}
    else{if(v.releaseLevel<0)v.releaseLevel=v.lastEnv;env=v.releaseLevel*std::max(0.0,1-(v.age-v.noteEnd)/v.sR);}
    return float(v2*env*0.22)*v.velocity;
}

static float sampleFrameV3(LGKernel &k,Voice &voice,double bend);
static float sampleFrame(Voice& voice,double bend,LGKernel *k){
    if(voice.v3)return sampleFrameV3(*k,voice,bend);
    // Beat machine 808 slides: the playing note bends to the next pitch.
    if(voice.glideFrames>0){voice.playbackRatio*=voice.glideStep;voice.glideFrames--;}
    const auto &zone=voice.zone;
    constexpr int crossfade=256;
    auto &cursor=voice.sampleCursor;
    if(cursor>=zone.frames){
        if(zone.loopStart<=0)return 0;
        const int begin=zone.loopStart+crossfade;
        cursor=begin+std::fmod(cursor-zone.frames,zone.frames-begin);
    }
    const auto read=[&](double position){
        const int index=int(position),next=std::min(zone.frames-1,index+1);
        const auto *pcm=voice.sample->pcm.data()+zone.offset;
        return (pcm[index]+(pcm[next]-pcm[index])*float(position-index))/32768.f;
    };
    float value=read(cursor);
    if(zone.loopStart>0&&cursor>=zone.frames-crossfade){
        const double offset=cursor-(zone.frames-crossfade);
        const float weight=float(offset/crossfade);
        value=value*(1-weight)+read(zone.loopStart+offset)*weight;
    }
    cursor+=voice.playbackRatio*bend;
    return value;
}
// Build 44: the built-in keybed has no listening gain of its own. A key played
// live, the recorded note and the offline WAV share one gain structure:
// velocity -> instrument -> track fader -> master.
struct Retirement {float sample=0;int track=0,remaining=0,total=1;};
struct Input { int value=0,velocity=100,track=0,instrument=0; bool preview=false;uint64_t identity=0;uint64_t touch=0; };
struct OutputTimingMeter {
    static_assert(std::atomic<uint64_t>::is_always_lock_free&&std::atomic<uint32_t>::is_always_lock_free,"Output timing publication requires lock-free atomics");
    std::atomic<uint64_t> request{0},sequence{0},epoch{0},callbacks{0},comparedCallbacks{0};
    std::atomic<uint64_t> maxExcess{0},maxInterval{0},baselineBuffer{0},nonIncreasing{0},rateChanges{0};
    std::atomic<uint32_t> baselineFrames{0},inheritedAnchor{0};
    // One render owner. The published fields above are atomic so bounded
    // control-thread snapshot reads never race a resetting measurement.
    LGOutputTiming measured{};uint64_t publication=0,lastHost=0;int lastFrames=0;double lastRate=0;bool anchored=false;
    static uint64_t nanoseconds(long double value){
        if(!(value>0))return 0;
        const long double rounded=std::floor(value+0.5L);
        return !std::isfinite(rounded)||rounded>=static_cast<long double>(UINT64_MAX)?UINT64_MAX:static_cast<uint64_t>(rounded);
    }
    static void increment(uint64_t &value){if(value!=UINT64_MAX)++value;}
    void observe(uint64_t host,double rate,int frames,double sampleRate){
        if(host==0||!std::isfinite(rate)||rate<=0||frames<=0)return;
        const uint64_t requested=request.load(std::memory_order_acquire);
        if(requested!=0){
            if(measured.epoch!=requested){
                measured={};measured.epoch=requested;measured.inheritedAnchor=anchored?1:0;
                measured.baselineFrames=uint32_t(anchored?lastFrames:frames);
                measured.baselineBufferNanoseconds=nanoseconds(static_cast<long double>(measured.baselineFrames)*1e9L/sampleRate);
            }
            increment(measured.callbacks);
            if(anchored){
                if(host<=lastHost)increment(measured.nonIncreasingTimestamps);
                if(rate!=lastRate)increment(measured.clockRateChanges);
                if(host>lastHost&&rate==lastRate){
                    const long double spacing=static_cast<long double>(host-lastHost)*1e9L/rate;
                    const long double expected=static_cast<long double>(lastFrames)*1e9L/sampleRate;
                    increment(measured.comparedCallbacks);
                    measured.maxIntervalNanoseconds=std::max(measured.maxIntervalNanoseconds,nanoseconds(spacing));
                    measured.maxExcessNanoseconds=std::max(measured.maxExcessNanoseconds,nanoseconds(spacing-expected));
                }
            }
            // Single-writer, bounded atomic stores only. Sequential consistency
            // gives the reader a coherent versioned snapshot without RT CAS,
            // locks, allocation or a retry loop on the output callback.
            sequence.store(++publication);
            epoch.store(measured.epoch);callbacks.store(measured.callbacks);comparedCallbacks.store(measured.comparedCallbacks);
            maxExcess.store(measured.maxExcessNanoseconds);maxInterval.store(measured.maxIntervalNanoseconds);baselineBuffer.store(measured.baselineBufferNanoseconds);
            nonIncreasing.store(measured.nonIncreasingTimestamps);rateChanges.store(measured.clockRateChanges);
            baselineFrames.store(measured.baselineFrames);inheritedAnchor.store(measured.inheritedAnchor);
            sequence.store(++publication);
        }
        // Never clear this anchor merely because the control thread requested
        // a new epoch. In particular, retain it through an engine stop/start.
        lastHost=host;lastFrames=frames;lastRate=rate;anchored=true;
    }
    bool read(LGOutputTiming *result)const {
        if(!result)return false;
        for(int attempt=0;attempt<4;attempt++){
            const auto before=sequence.load();if(before&1)continue;
            LGOutputTiming value{};value.epoch=epoch.load();value.callbacks=callbacks.load();value.comparedCallbacks=comparedCallbacks.load();
            value.maxExcessNanoseconds=maxExcess.load();value.maxIntervalNanoseconds=maxInterval.load();value.baselineBufferNanoseconds=baselineBuffer.load();
            value.nonIncreasingTimestamps=nonIncreasing.load();value.clockRateChanges=rateChanges.load();value.baselineFrames=baselineFrames.load();value.inheritedAnchor=inheritedAnchor.load();
            if(sequence.load()==before){*result=value;return true;}
        }
        return false;
    }
};
// 54 · Audio tracks. 60: 8 lanes and 1,024 clips, the lane strip, takes streamed from disk
// (GrillaKernel.h). A layout whose every lane is the 54 lane renders through the 54 loop, unchanged.
constexpr int MaxAudioLanes=LG_MAX_AUDIO_LANES, MaxAudioClips=LG_MAX_AUDIO_CLIPS;
struct LGAudioBuffer { std::vector<float> samples; int32_t rate=48000; std::atomic<int> references{1}; };
struct AudioClipSlot {
    LGAudioClip clip{}; LGAudioBuffer *buffer=nullptr; float gain=1;
    // 60 · Filled by the control thread with the layout.
    LGTakeFile *take=nullptr; float panLeft=1,panRight=1; int32_t fadeShape=0; int channels=1; double rate=48000; int64_t frames=0;
    // ADT: delay(t) = adtBase + adtAmount * sum(adtWeight[i] * sin(2 pi adtFrequency[i] t + adtPhase[i])), t in clip seconds.
    bool adt=false; double adtBase=0,adtAmount=0,adtMaxSeconds=0; std::array<double,3> adtWeight{},adtFrequency{},adtPhase{};
    // Audio-owned: the take stream slots this block (now / after the loop seam) and the underrun fade.
    int slotNow=-1,slotNext=-1; float streamGain=1,heldL=0,heldR=0; bool starved=false;
    double adtDelay(double seconds) const {
        double w=0;for(int i=0;i<3;i++)w+=adtWeight[size_t(i)]*std::sin(2*Pi*adtFrequency[size_t(i)]*seconds+adtPhase[size_t(i)]);
        return adtBase+adtAmount*w;
    }
};
struct AudioSnapshot {
    std::atomic<int> state{0}; uint64_t sequence=0; int count=0, laneCount=0;
    std::array<AudioClipSlot,MaxAudioClips> clips{}; std::array<float,MaxAudioLanes> gain{}, panLeft{}, panRight{};
    // 60 · `modern` when a lane needs the strip path; the designs; the clips that stream a take.
    bool modern=false; std::array<grilla::StripDesign,MaxAudioLanes> designs{};
    std::array<int16_t,MaxAudioClips> takeClips{}; int takeCount=0;
    void release(){for(int i=0;i<count;i++){auto &c=clips[size_t(i)];lg_audio_release(c.buffer);c.buffer=nullptr;lg_take_close(c.take);c.take=nullptr;}count=0;takeCount=0;}
    ~AudioSnapshot(){release();}
};
// 60 · A value the control thread publishes and the audio thread adopts at a block boundary: three
// slots (free 0, writing 1, ready 2, in use 3), the newest ready one wins (the audio-layout pattern).
template<class T> struct Staged {
    std::array<T,3> values{}; std::array<std::atomic<int>,3> state{}; std::array<uint64_t,3> serial{}; uint64_t next=0; int current=-1;
    // Control thread (one writer): a slot to fill, or nullptr when the audio thread holds the others.
    T *begin(int &index){
        for(int i=0;i<3;i++){int expected=0;if(state[size_t(i)].compare_exchange_strong(expected,1,std::memory_order_acq_rel)){index=i;return &values[size_t(i)];}}
        for(int i=0;i<3;i++){int expected=2;if(state[size_t(i)].compare_exchange_strong(expected,1,std::memory_order_acq_rel)){index=i;return &values[size_t(i)];}}
        return nullptr;
    }
    void publish(int index){serial[size_t(index)]=++next;state[size_t(index)].store(2,std::memory_order_release);}
    // Audio thread: the newest ready value replaces the one in use (which goes back to the control thread).
    const T *adopt(){
        int chosen=-1;uint64_t best=current>=0?serial[size_t(current)]:0;
        for(int i=0;i<3;i++)if(i!=current&&state[size_t(i)].load(std::memory_order_acquire)==2&&serial[size_t(i)]>best){best=serial[size_t(i)];chosen=i;}
        if(chosen>=0){int ready=2;if(state[size_t(chosen)].compare_exchange_strong(ready,3,std::memory_order_acq_rel)){if(current>=0)state[size_t(current)].store(0,std::memory_order_release);current=chosen;}}
        return current>=0?&values[size_t(current)]:nullptr;
    }
};
// 60 · The monitor ring (lg_monitor_config): the input callback writes, the render callback reads.
struct MonitorRing {
    std::unique_ptr<float[]> data;int channels=1;uint32_t frames=0,mask=0;
    std::atomic<uint64_t> written{0},pushHost{0},pushFrame{0};std::atomic<uint32_t> pushSequence{0};
};
// 60 · A latency probe request (lg_latency_probe) with its exact signal.
constexpr int ProbeMaxFrames=8192;
struct ProbeRequest {int kind=0,repeats=0,interval=0,length=0;float level=0;std::array<float,ProbeMaxFrames> signal{};};
// 60 · The chord track's tone masks for the live tune and the vocoder carrier (lg_tune_chords).
constexpr int MaxTuneChords=1024;
struct TuneChordSlot {std::atomic<int> state{0};int revision=-1,count=0;uint64_t serial=0;std::array<LGTuneChord,MaxTuneChords> chords{};};
struct LGKernel {
    std::array<AudioSnapshot,3> audioSlots; int audioCurrent=-1; std::atomic<uint64_t> audioSerial{0};
    std::array<std::atomic<float>,MaxAudioLanes> audioMeters{}; std::array<float,MaxAudioLanes> audioSmooth{};
    LGMIDIHub *renderHub=nullptr;uint64_t hostNow=0,outputState=0;
    OutputTimingMeter outputTiming;
    double sr; PerformanceFX fx;PerformanceRuntime performance;std::array<float,Buses> capturedGain{},capturedPan{};float capturedFilter=0,capturedDelay=0;std::atomic<float> filterTarget{0},delayTarget{0}; std::array<Snapshot,3> slots; int current=-1;
    std::array<MixSnapshot,3> mixSlots;std::atomic<uint64_t> mixSerial{0},mixPublished{0};uint64_t mixApplied=0,mixSelection=0;std::atomic<bool> panicRequest{false};
    std::array<Voice,MaxVoices> voices{};std::array<bool,256> sustain{};
    std::array<Retirement,MaxVoices*2> retirements{};
    int kitFrames;std::array<std::vector<float>,16> kit,kitV2;std::array<std::atomic<int>,Buses> presets;
    std::array<Input,256> input{}; std::atomic<unsigned> write{0},read{0}; std::atomic<int> overflow{0};
    std::atomic<int> countRequest{0},countRemaining{0}; int counting=0;
    std::atomic<int> command{0},seek{-1},playing{0},applied{-1},metro{0},tailOnEnd{0};
    // Ideas I5 · I10 · I56 · I57 · I59 (control thread writes, audio reads).
    std::atomic<float> metroGain{1};std::atomic<int> metroAccent{1},metroSound{0};
    std::array<std::array<std::atomic<int>,16>,MaxTracks> choke{};std::array<std::atomic<float>,MaxTracks> sidechainDepth{},drive{};std::array<std::atomic<int>,MaxTracks> crush{};
    std::atomic<int> limiterOn{0};std::atomic<float> limiterCeiling{0.891f};
    // 61 · A: the hosted slots and whether the current block takes the hosted branches (what blockStart, or a
    // loop seam's safePoint, answered: false while no slot is attached, so every classic path runs unchanged).
    grilla::hosted::Slots *hosted=nullptr;bool hostedOn=false;
    // The project's track keys for the slots (nullptr: the lg_hosted_tracks table of an export).
    const uint64_t *hostedKeys() const {return current>=0&&slots[size_t(current)].hasProjectMix?slots[size_t(current)].trackKeys.data():nullptr;}
    int hostedKeyCount() const {return current>=0&&slots[size_t(current)].hasProjectMix?slots[size_t(current)].trackCount:0;}
    // The note whose curve bends a hosted mono track (song tick, pitch, the frame it started, seconds already gone).
    struct HostedCurve {int64_t tick=-1;int pitch=0;uint64_t frame=0;double into=0;};
    std::array<HostedCurve,MaxTracks> hostedCurves{};
    // 61 · A: the room's tempo trim (1 = bit-identical: ticksPerFrame multiplies by exactly 1; a new ratio is
    // adopted at block start with a re-base) and the transport sample of the last block start (a sequence
    // lock: odd while the render thread writes it).
    double tempoTrim=1;std::atomic<double> tempoTrimTarget{1};
    std::atomic<uint32_t> transportSequence{0};std::atomic<uint64_t> transportHost{0};std::atomic<double> transportTick{0};std::atomic<int> transportPlaying{0};
    // 61 · M: the mastering 2.0 stage (nullptr until group M) and whether it is engaged for the current block.
    grilla::master2::Stage *master2=nullptr;bool master2On=false;
    float scEnv=0;int scHold=0;
    static constexpr uint32_t ScopeSize=4096;std::array<float,ScopeSize> scope{};std::atomic<uint32_t> scopeWrite{0};
    std::array<std::atomic<float>,MaxTracks> reverbSend{};SendReverb reverb;
    // I33: generated spaces, prepared once each on the control thread and kept until destroy.
    std::array<std::unique_ptr<grilla::SpaceReverb>,4> spaces{};std::atomic<grilla::SpaceReverb*> space{nullptr};grilla::SpaceReverb *spaceSeen=nullptr;
    void resetReverbs(){reverb.reset();if(spaceSeen)spaceSeen->reset();sendDelay.reset();}
    std::atomic<int> repeatPad{-1},repeatStep{240},repeatVelocity{100};std::atomic<uint32_t> repeatSerial{0};uint32_t repeatSeen=0;double repeatNextTick=-1,repeatFrames=0;
    std::atomic<uint64_t> bendIdentity{0};std::atomic<float> bendSemitones{0},bendModulation{0};double vibratoPhase=0;
    std::array<std::atomic<int32_t>,32> rampStart{},rampEnd{};std::array<std::atomic<float>,32> rampFrom{},rampTo{};std::atomic<int> rampCount{0};
    int rampCounter=0;bool rampApplied=false;float rampLast=0;
    void automationTick(){
        const int count=rampCount.load(std::memory_order_acquire);
        if(count<=0&&!rampApplied)return;
        if(++rampCounter<32)return;
        rampCounter=0;
        const double bpm=current>=0?slots[current].bpm:120;
        float value=0;bool inside=false;
        if(count>0&&active&&current>=0){
            const double tick=position.load(std::memory_order_relaxed);
            for(int i=0;i<count;i++){
                const int s=rampStart[size_t(i)].load(std::memory_order_relaxed),e=rampEnd[size_t(i)].load(std::memory_order_relaxed);
                if(tick>=s&&tick<e){const double t=(tick-s)/double(std::max(1,e-s));value=float(rampFrom[size_t(i)].load(std::memory_order_relaxed)+(rampTo[size_t(i)].load(std::memory_order_relaxed)-rampFrom[size_t(i)].load(std::memory_order_relaxed))*t);inside=true;break;}
            }
        }
        if(inside){if(!rampApplied||std::abs(value-rampLast)>1e-4f){fx.prepare(value,delayTarget.load(),bpm);rampLast=value;rampApplied=true;}}
        else if(rampApplied){fx.prepare(filterTarget.load(),delayTarget.load(),bpm);rampApplied=false;}
    }
    // I37: per-track automation of level (dB) and pan in ticks, linear between points, held
    // before the first and after the last. Lane index = track × 2 + parameter.
    static constexpr int AutomationPoints=64;
    struct AutomationLane{std::array<std::atomic<int32_t>,AutomationPoints> tick{};std::array<std::atomic<float>,AutomationPoints> value{};std::atomic<int> count{0};};
    std::array<AutomationLane,MaxTracks*2> lanes{};std::atomic<int> laneMask{0};
    bool laneAt(int lane,double tick,float &out) const {
        const auto &l=lanes[size_t(lane)];const int n=l.count.load(std::memory_order_acquire);
        if(n<=0)return false;
        if(tick<=l.tick[0].load(std::memory_order_relaxed)){out=l.value[0].load(std::memory_order_relaxed);return true;}
        int lo=0,hi=n-1;
        if(tick>=l.tick[size_t(hi)].load(std::memory_order_relaxed)){out=l.value[size_t(hi)].load(std::memory_order_relaxed);return true;}
        while(hi-lo>1){const int mid=(lo+hi)/2;if(l.tick[size_t(mid)].load(std::memory_order_relaxed)<=tick)lo=mid;else hi=mid;}
        const double t0=l.tick[size_t(lo)].load(std::memory_order_relaxed),t1=l.tick[size_t(hi)].load(std::memory_order_relaxed);
        const float v0=l.value[size_t(lo)].load(std::memory_order_relaxed),v1=l.value[size_t(hi)].load(std::memory_order_relaxed);
        out=float(v0+(v1-v0)*((tick-t0)/std::max(1.0,t1-t0)));return true;
    }
    std::array<std::atomic<float>,MaxTracks> glideTime{};
    std::array<std::atomic<int>,MaxTracks> synthOn{},synthWave{};std::array<std::atomic<float>,MaxTracks> synthCutoff{},synthResonance{},synthAttack{},synthDecay{},synthSustain{},synthRelease{};
    void releaseVoice(Voice &v){if(v.releaseArmed)v.releaseAt=std::min(v.releaseAt,v.age);if(v.track>=0&&v.track<MaxTracks&&expressions[size_t(v.track)].mono)monoEnd[size_t(v.track)]=std::min(monoEnd[size_t(v.track)],double(rendered));if(v.synth){v.noteEnd=std::min(v.noteEnd,v.age);v.duration=std::min(v.duration,v.age+v.sR);}else if(v.release>0){v.noteOff=std::min(v.noteOff,v.age);v.duration=std::min(v.duration,v.noteOff+v.release);}else v.duration=std::min(v.duration,v.age+0.008);}
    // 58 · Per-track feel. lg_track_feel publishes under a sequence lock (one control writer);
    // the audio thread adopts a consistent copy at the start of a block, never mid-block.
    std::array<std::array<std::atomic<float>,8>,MaxTracks> feelValues{};std::array<std::atomic<int32_t>,MaxTracks> feelOrigin{};std::array<std::atomic<uint64_t>,MaxTracks> feelIdentity{};
    std::atomic<uint32_t> feelSequence{0};uint32_t feelSeen=0;std::array<FeelTrack,MaxTracks> feel{};const FeelTrack noFeel{};std::array<uint32_t,MaxTracks> liveHits{};
    void adoptFeel(){
        const uint32_t before=feelSequence.load(std::memory_order_acquire);
        if(before==feelSeen||(before&1u))return;
        std::array<FeelTrack,MaxTracks> next{};
        for(int t=0;t<MaxTracks;t++){
            auto &f=next[size_t(t)];const auto &v=feelValues[size_t(t)];
            f.release=v[0].load(std::memory_order_relaxed);f.sameFade=v[1].load(std::memory_order_relaxed);f.curve=v[2].load(std::memory_order_relaxed);f.tone=v[3].load(std::memory_order_relaxed);
            f.cents=v[4].load(std::memory_order_relaxed);f.gainDB=v[5].load(std::memory_order_relaxed);f.toneSpread=v[6].load(std::memory_order_relaxed);f.loopRelease=v[7].load(std::memory_order_relaxed);
            f.seedOrigin=feelOrigin[size_t(t)].load(std::memory_order_relaxed);f.identity=feelIdentity[size_t(t)].load(std::memory_order_relaxed);
        }
        std::atomic_thread_fence(std::memory_order_acquire);
        if(feelSequence.load(std::memory_order_relaxed)!=before)return;   // a write raced the copy: next block
        feel=next;feelSeen=before;
    }
    // The per-hit seed: (identity, tick + seedOrigin, pitch or pad). A note without a song tick
    // (keyboard, MIDI, pads, arpeggio) takes the track's live counter instead.
    uint64_t hitSeed(int track,int pitch,int pad,int64_t tick){
        const auto &f=feel[size_t(track)];
        const uint64_t identity=f.identity?f.identity:uint64_t(track+1);
        const uint64_t when=tick>=0?uint64_t(tick+f.seedOrigin):(uint64_t(1)<<62)+liveHits[size_t(track)]++;
        return mix64(mix64(identity^mix64(when))^uint64_t(pad>=0?128+pad:pitch));
    }
    float velocityGain(const FeelTrack &f,int velocity) const {
        if(f.curve<=0)return float(velocity/127.0);
        return float(std::pow(velocity/100.0,double(f.curve))*100.0/127.0);
    }
    // A1 · A2 · A3 on a voice that trigger() has just set up classically.
    void applyHitFeel(Voice &v,const FeelTrack &f,int velocity,uint64_t seed){
        v.noteVelocity=velocity;
        if(f.curve>0)v.velocity=velocityGain(f,velocity);
        if(f.gainDB>0)v.velocity*=float(std::pow(10.0,double(f.gainDB)*spread(seed,1)/20));
        if(f.cents>0){
            const double ratio=std::exp2(double(f.cents)*spread(seed,2)/1200);
            if(v.sample){v.playbackRatio*=ratio;if(v.pad<0&&v.sample->ringsOut)v.duration=std::min(v.v3?double(V3MaxSeconds):8.,double(v.zone.frames)/(sr*v.playbackRatio));}
            else if(v.synth||v.pad<0)v.phaseStep*=ratio;
            else if(v.presetVersion>=3)v.playbackRatio*=ratio;
        }
        // Built-in v3/v4 kit pads already use toneState for their own tone.
        if(f.tone>0&&!(v.pad>=0&&!v.sample&&v.presetVersion>=3)){
            const double reference=v.pad>=0?120.0:440*std::exp2((v.pitch-69)/12.0);
            const double b=std::clamp(velocity/127.0,0.0,1.0),open=1+9*b*b;
            const double octaves=open+(1-std::min(1.0,double(f.tone)))*std::max(0.0,12-open);
            const double cutoff=reference*std::exp2(octaves)*(1+double(f.toneSpread)*spread(seed,3));
            if(cutoff<sr*0.45){v.toneAlpha=1-std::exp(-2*Pi*cutoff/sr);v.toneState=0;v.toneOn=true;v.shaped=true;}
        }
        if(f.release>0&&v.sample&&v.pad<0&&!v.sample->ringsOut){v.release=f.release;v.noteOff=v.duration;v.duration+=double(f.release);v.shaped=true;}
    }
    // A fade over `seconds` (a repeated note, the loop seam); a shorter running fade wins.
    void fadeOut(Voice &v,double seconds){
        if(v.fade.on&&v.fade.end<=v.age+seconds)return;
        endOutput(v);v.fade.start(seconds,sr,v.age);v.duration=std::min(v.duration,v.age+seconds);v.shaped=true;
    }
    float shapedSample(Voice &v,double bend,double remaining){
        double envelope=std::min(1.,v.age/0.001)*std::min(1.,remaining/0.008),shape=1;
        if(v.release>0&&v.age>=v.noteOff){if(!v.rel.on)v.rel.start(v.release,sr,v.age);shape*=v.rel.next();}
        if(v.fade.on)shape*=v.fade.next();
        v.envGain=float(shape);
        // A one-shot zone that has played out ends its voice instead of holding it silent.
        if(v.zone.loopStart<=0&&v.sampleCursor>=v.zone.frames)v.duration=std::min(v.duration,v.age);
        float sample=sampleFrame(v,bend,this)*v.velocity*float(envelope*shape);
        if(v.sideWidth>0)v.sideOut=v.side*v.velocity*float(envelope*shape);
        if(v.toneOn){
            v.toneState+=float(v.toneAlpha)*(sample-v.toneState);sample=v.toneState;
            if(v.sideWidth>0){v.sideTone+=float(v.toneAlpha)*(v.sideOut-v.sideTone);v.sideOut=v.sideTone;}
        }
        return sample;
    }
    float shapeOther(Voice &v,float sample){
        if(v.fade.on){const double gain=v.fade.next();v.envGain=float(gain);sample*=float(gain);}
        if(v.toneOn){v.toneState+=float(v.toneAlpha)*(sample-v.toneState);sample=v.toneState;}
        return sample;
    }
    // A11 · the loop seam: song voices of a track with loopReleaseSeconds fade over it; the rest
    // retire in 3 ms exactly as silence() does.
    void loopSeam(){
        // 61 · A: the hosted slots end their sequenced notes, and the seam is a safe point for a change of D.
        if(hosted){if(hostedOn)grilla::hosted::allNotesOff(hosted,false,int64_t(rendered));hostedOn=grilla::hosted::safePoint(hosted,hostedKeys(),hostedKeyCount(),int64_t(rendered));}
        for(auto &v:voices)if(v.sourceKey<0){
            const float seconds=v.on&&v.track>=0&&v.track<MaxTracks?feel[size_t(v.track)].loopRelease:0;
            if(seconds>0){fadeOut(v,double(seconds));continue;}
            retire(v);endOutput(v);v.on=false;
        }
    }
    // 59 · Per-track expression (lg_track_expression), published under a sequence lock like the
    // feel and adopted at the start of a block.
    struct ExpressionTrack {float vibRate=0,vibCents=0,vibDelay=0,tremDB=0,legato=0,attackSkip=0,portamento=0,releaseGainDB=0,chokeFadeMs=0;int32_t mono=0;};
    std::array<std::array<std::atomic<float>,9>,MaxTracks> expressionValues{};std::array<std::atomic<int32_t>,MaxTracks> expressionMono{};
    std::atomic<uint32_t> expressionSequence{0};uint32_t expressionSeen=0;std::array<ExpressionTrack,MaxTracks> expressions{};
    void adoptExpression(){
        const uint32_t before=expressionSequence.load(std::memory_order_acquire);
        if(before==expressionSeen||(before&1u))return;
        std::array<ExpressionTrack,MaxTracks> next{};
        for(int t=0;t<MaxTracks;t++){
            auto &e=next[size_t(t)];const auto &v=expressionValues[size_t(t)];
            e.vibRate=v[0].load(std::memory_order_relaxed);e.vibCents=v[1].load(std::memory_order_relaxed);e.vibDelay=v[2].load(std::memory_order_relaxed);
            e.tremDB=v[3].load(std::memory_order_relaxed);e.legato=v[4].load(std::memory_order_relaxed);e.attackSkip=v[5].load(std::memory_order_relaxed);
            e.portamento=v[6].load(std::memory_order_relaxed);e.releaseGainDB=v[7].load(std::memory_order_relaxed);e.chokeFadeMs=v[8].load(std::memory_order_relaxed);
            e.mono=expressionMono[size_t(t)].load(std::memory_order_relaxed);
        }
        std::atomic_thread_fence(std::memory_order_acquire);
        if(expressionSequence.load(std::memory_order_relaxed)!=before)return;
        expressions=next;expressionSeen=before;
    }
    // 65 · Per-track realism (lg_track_realism), published and adopted like the expression. With
    // every track zero `realismOn` stays false and the block renders exactly as before 65.
    // A section's width is constant-power like a voice's side: the copy plays at ensemble × `ensembleKeep`
    // and the track's highs (the band the copy has) stay in the centre at `ensembleKeep` = 1/√(1 + ensemble²),
    // so the track's energy is what it was.
    struct RealismTrack {float width=0,keySpread=0,ensemble=0,borrow=0,damp=0,ensembleKeep=1;bool stereo() const {return width>0||keySpread!=0||ensemble>0;}};
    std::array<std::array<std::atomic<float>,5>,MaxTracks> realismValues{};
    std::atomic<uint32_t> realismSequence{0};uint32_t realismSeen=0;std::array<RealismTrack,MaxTracks> realism{};bool realismOn=false;
    // The ensemble decorrelator of a track: two Schroeder allpasses (3.1 and 5.3 ms at any rate up
    // to 96 kHz), then a 250 Hz high-pass so the lows stay in the centre. `centre` is the track's dry
    // sound with its highs over the same one-pole split at `keep` (the one-pole low and high bands
    // are in quadrature, so their energies add): with the copy at ensemble × keep in the side the
    // energy the copy takes comes out of the centre's highs.
    struct Ensemble {std::array<float,512> a{};std::array<float,1024> b{};int ia=0,ib=0,na=1,nb=1;float hpState=0,hpAlpha=0,lowState=0;
        void prepare(double rate){na=std::clamp(int(rate*0.0031),1,511);nb=std::clamp(int(rate*0.0053),1,1023);hpAlpha=float(1-std::exp(-2*Pi*250/rate));}
        void clear(){a.fill(0);b.fill(0);hpState=0;lowState=0;}
        float process(float x){
            const float da=a[size_t(ia)],ya=-0.5f*x+da;a[size_t(ia)]=x+0.5f*ya;ia=(ia+1)%na;
            const float db=b[size_t(ib)],yb=-0.5f*ya+db;b[size_t(ib)]=ya+0.5f*yb;ib=(ib+1)%nb;
            hpState+=hpAlpha*(yb-hpState);return yb-hpState;
        }
        float centre(float x,float keep){lowState+=hpAlpha*(x-lowState);return lowState+(x-lowState)*keep;}
    };
    std::array<Ensemble,MaxTracks> ensembles{};bool ensemblesReady=false;
    std::array<EQChannel,MaxTracks> sideEQ{};
    void adoptRealism(){
        const uint32_t before=realismSequence.load(std::memory_order_acquire);
        if(before==realismSeen||(before&1u))return;
        std::array<RealismTrack,MaxTracks> next{};
        for(int t=0;t<MaxTracks;t++){
            auto &r=next[size_t(t)];const auto &v=realismValues[size_t(t)];
            r.width=v[0].load(std::memory_order_relaxed);r.keySpread=v[1].load(std::memory_order_relaxed);
            r.ensemble=v[2].load(std::memory_order_relaxed);r.borrow=v[3].load(std::memory_order_relaxed);r.damp=v[4].load(std::memory_order_relaxed);
            r.ensembleKeep=r.ensemble>0?float(1/std::sqrt(1+double(r.ensemble)*r.ensemble)):1.f;
        }
        std::atomic_thread_fence(std::memory_order_acquire);
        if(realismSequence.load(std::memory_order_relaxed)!=before)return;
        if(!ensemblesReady){for(auto &e:ensembles)e.prepare(sr);ensemblesReady=true;}
        for(int t=0;t<MaxTracks;t++)if(next[size_t(t)].ensemble<=0&&realism[size_t(t)].ensemble>0)ensembles[size_t(t)].clear();
        realism=next;realismSeen=before;
        realismOn=false;for(const auto &r:realism)realismOn=realismOn||r.stereo();
    }
    // 65 · A voice's side gains, decided at trigger: the recorded side of a stereo zone and the
    // key position of a melodic voice. Both 0 = no side (every voice before 65). The side is
    // position × mid + width × the recorded side, so the voice's energy over both channels would be
    // mid² + side² = mid² · (1 + position² + width² · sideShare + 2 · position · width · sideCross)
    // (the zone's side energy and correlation as shares of its mid's); `stereoGain` brings that back
    // to mid², the energy of the voice played in the centre: constant power, the image unchanged.
    void placeVoice(Voice &v){
        v.sideWidth=0;v.sidePosition=0;v.stereoGain=1;
        if(v.track<0||v.track>=MaxTracks||!v.sample)return;
        const auto &r=realism[size_t(v.track)];
        // 84 · A take that sounds in one channel only is a mono recording its pack holds panned to one side
        // (all of the African drums, the brush kit but for its bass drum): its side is its mid, plus or
        // minus. It plays in the centre, as loud as it did at the side.
        const bool oneSided=v.z3&&std::abs(v.z3->sideShare-1)<1e-3f&&std::abs(v.z3->sideCross)>0.999f;
        if(r.width>0&&v.v3&&v.stereo&&!oneSided)v.sideWidth=r.width;
        if(r.keySpread!=0&&v.pad<0)v.sidePosition=r.keySpread*float(std::clamp((64-v.pitch)/36.0,-1.0,1.0));
        if(v.sideWidth>0||v.sidePosition!=0){
            const double p=v.sidePosition,w=v.sideWidth,share=w>0&&v.z3?v.z3->sideShare:0,cross=w>0&&v.z3?v.z3->sideCross:0;
            v.stereoGain=float(1/std::sqrt(std::max(1.0,1+p*p+w*w*share+2*p*w*cross)));
        }
    }
    // 65 · Neighbour round robin: a single-variant note zone lends about half its hits to the
    // nearest zone of its layer at another pitch within `borrow` semitones of the note. An
    // unlooped neighbour must ring at least 80% as long as the note's own zone at this pitch, so
    // a borrowed take never cuts a ringing note short, and sound within 300 cents as bright
    // (RMS frequency of the first 250 ms, both transposed to the note), so no hit jumps in tone.
    const LGSampleBank::Zone3 *borrowZone(const LGSampleBank &b,const LGSampleBank::Zone3 *z,int pitch,float borrow,uint64_t seed) const {
        if(borrow<=0||!z||z->variants>1||b.kit||spread(seed,9)<0)return z;
        const auto *first=b.zones3.data(),*end=first+b.zones3.size();
        const LGSampleBank::Zone3 *best=nullptr;int bestDistance=1000;
        const bool looped=z->loopEnd>z->loopStart;
        const double own=double(z->frames)*std::exp2(double(z->pitch-pitch)/12);
        const double tone=double(z->bright)*z->tune*std::exp2(double(pitch-z->pitch)/12);
        const auto consider=[&](const LGSampleBank::Zone3 *c){
            if(c->kind!=z->kind||c->top!=z->top||c->pitch==z->pitch||c->variant!=0)return;
            if(!looped&&double(c->frames)*std::exp2(double(c->pitch-pitch)/12)<0.8*own)return;
            if(tone>0&&c->bright>0&&std::abs(std::log2(double(c->bright)*c->tune*std::exp2(double(pitch-c->pitch)/12)/tone))>0.25)return;
            const int distance=std::abs(int(c->pitch)-pitch);
            if(distance<=int(borrow)&&(distance<bestDistance||(distance==bestDistance&&spread(seed,10)>=0)))best=c,bestDistance=distance;
        };
        for(const auto *c=z-1;c>=first&&c->kind==z->kind&&std::abs(int(c->pitch)-pitch)<=int(borrow)+1;--c)consider(c);
        for(const auto *c=z+1;c<end&&c->kind==z->kind&&std::abs(int(c->pitch)-pitch)<=int(borrow)+1;++c)consider(c);
        return best?best:z;
    }
    // A choked pad fades over the track's chokeFadeMs; a recorded (LGS3 kit) pad over 5 ms; else 0
    // keeps the classic cut.
    double chokeSeconds(const Voice &v) const {
        const float ms=v.track>=0&&v.track<MaxTracks?expressions[size_t(v.track)].chokeFadeMs:0.f;
        if(ms>0)return double(ms)/1000;
        return v.v3&&v.sample&&v.sample->kit?0.005:0;
    }
    // 59 · Per-note curves (lg_note_curves): three slots staged by revision like the mixer,
    // allocated on first use (a kernel that never gets curves never pays for them).
    static constexpr int MaxCurves=4096,MaxCurvePoints=65536;
    struct CurveSlot {std::atomic<int> state{0};int revision=-1,count=0;uint64_t serial=0;std::array<LGNoteCurve,MaxCurves> curves{};std::array<LGCurvePoint,MaxCurvePoints> points{};};
    struct CurveStore {std::array<CurveSlot,3> slots;};
    std::unique_ptr<CurveStore> curveOwner;std::atomic<CurveStore*> curveStore{nullptr};std::atomic<uint64_t> curveSerial{0};
    CurveStore *curveBlock=nullptr;int curveCurrent=-1;
    const LGNoteCurve *findCurve(int track,int64_t tick,int pitch) const {
        if(curveCurrent<0||!curveBlock)return nullptr;
        const auto &slot=curveBlock->slots[size_t(curveCurrent)];
        const auto key=[](const LGNoteCurve &c){return std::make_tuple(c.track,int64_t(c.tick),c.pitch);};
        const auto wanted=std::make_tuple(track,tick,pitch);
        int lo=0,hi=slot.count;
        while(lo<hi){const int mid=(lo+hi)/2;if(key(slot.curves[size_t(mid)])<wanted)lo=mid+1;else hi=mid;}
        return lo<slot.count&&key(slot.curves[size_t(lo)])==wanted?&slot.curves[size_t(lo)]:nullptr;
    }
    // The vibrato of the track, overridden by the note's curve (and its vibrato) when there is one.
    void attachModulation(Voice &v){
        const auto &e=expressions[size_t(v.track)];
        v.vibCents=e.vibCents;v.tremDB=e.tremDB;v.vibDelay=e.vibDelay;
        float rate=e.vibRate>0?e.vibRate:5.5f;
        v.curve=nullptr;v.curvePoints=nullptr;v.curvePoint=0;
        if(const auto *c=v.tick>=0&&!v.releaseSample?findCurve(v.track,v.tick,v.pitch):nullptr){
            v.curve=c;v.curvePoints=curveBlock->slots[size_t(curveCurrent)].points.data()+c->first;
            if(c->vibratoCents>0){v.vibCents=c->vibratoCents;v.vibDelay=c->vibratoDelaySeconds;rate=c->vibratoRateHz>0?c->vibratoRateHz:5.5f;}
        }
        v.vibRate=float(double(rate)*(1+0.03*spread(v.seed,4)));
        if(v.vibCents>0||v.tremDB>0||v.curve)v.modOn=true;
    }
    void adoptCurves(){
        auto *store=curveStore.load(std::memory_order_acquire);
        if(!store)return;
        curveBlock=store;
        const int musical=current<0?-1:slots[current].revision.load(std::memory_order_relaxed);
        int chosen=-1;uint64_t best=0;
        for(int i=0;i<3;i++){
            auto &s=store->slots[size_t(i)];
            if(i==curveCurrent||s.state.load(std::memory_order_acquire)!=2)continue;
            int ready=2;if(!s.state.compare_exchange_strong(ready,3,std::memory_order_acq_rel))continue;
            if(s.revision<musical){s.state.store(0,std::memory_order_release);continue;}
            if(s.revision>musical){s.state.store(2,std::memory_order_release);continue;}
            if(chosen<0||s.serial>best){if(chosen>=0)store->slots[size_t(chosen)].state.store(0,std::memory_order_release);chosen=i;best=s.serial;}
            else s.state.store(0,std::memory_order_release);
        }
        bool changed=false;
        if(chosen>=0){if(curveCurrent>=0)store->slots[size_t(curveCurrent)].state.store(0,std::memory_order_release);curveCurrent=chosen;changed=true;}
        else if(curveCurrent>=0&&store->slots[size_t(curveCurrent)].revision!=musical){store->slots[size_t(curveCurrent)].state.store(0,std::memory_order_release);curveCurrent=-1;changed=true;}
        // Voices already sounding (curves staged after their music) pick up their curve now.
        if(changed)for(auto &v:voices)if(v.on&&v.pad<0&&v.tick>=0&&!v.releaseSample&&v.track>=0&&v.track<MaxTracks&&(v.modOn||curveCurrent>=0))attachModulation(v);
    }
    // Control rate (every 8 frames): the curve and the vibrato; per frame: the legato crossfade.
    double modulate(Voice &v){
        if((v.modCounter++&7u)==0){
            const double t=v.age-v.modStart+v.modInto;double cents=0,db=0;
            if(v.curve&&v.curve->count>0){
                const auto *p=v.curvePoints;const int n=v.curve->count;
                while(v.curvePoint+1<n&&double(p[v.curvePoint+1].seconds)<=t)v.curvePoint++;
                const auto &a=p[v.curvePoint];
                if(v.curvePoint+1>=n||t<=double(a.seconds)){cents=a.cents;db=a.gainDB;}
                else{const auto &b=p[v.curvePoint+1];const double u=(t-double(a.seconds))/std::max(1e-9,double(b.seconds-a.seconds));cents=a.cents+(b.cents-a.cents)*u;db=a.gainDB+(b.gainDB-a.gainDB)*u;}
            }
            if(v.vibCents>0||v.tremDB>0){
                const double ramp=std::clamp((t-double(v.vibDelay))/0.25,0.0,1.0);
                if(ramp>0){const double lfo=std::sin(2*Pi*v.vibPhase);cents+=double(v.vibCents)*ramp*lfo;db+=double(v.tremDB)*ramp*lfo;}
                v.vibPhase+=double(v.vibRate)*8/sr;v.vibPhase-=std::floor(v.vibPhase);
            }
            v.modBend=cents!=0?std::exp2(cents/1200):1.0;v.modGain=db!=0?float(std::pow(10.0,db/20)):1.f;
        }
        float gain=v.modGain;
        if(v.xfadeTotal>0){
            const double x=double(v.xfade)/double(v.xfadeTotal);
            gain*=float(v.xfadeIn?std::sin(0.5*Pi*x):std::cos(0.5*Pi*x));
            if(++v.xfade>=v.xfadeTotal){if(v.xfadeIn)v.xfadeTotal=0;else v.duration=std::min(v.duration,v.age);}
        }
        v.frameGain=gain;
        return v.modBend;
    }
    // 59 · Release samples: note-offs found in the voice loop wait here and sound after it.
    struct PendingRelease {const LGSampleBank *bank;int track,pitch,velocity,instrument;float gain;uint64_t seed;};
    std::array<PendingRelease,64> pendingReleases{};int pendingReleaseCount=0;
    void queueRelease(Voice &v){
        v.releaseArmed=false;
        if(!v.sample||v.track<0||v.track>=MaxTracks||pendingReleaseCount>=int(pendingReleases.size()))return;
        const auto &e=expressions[size_t(v.track)];
        const double held=std::max(0.0,std::min(v.age,v.releaseAt)+v.modInto);
        const int velocity=std::clamp(v.noteVelocity,1,127);
        const double gain=std::pow(10.0,double(e.releaseGainDB)/20)*velocityGain(feel[size_t(v.track)],velocity)*std::min(1.0,held/0.3);
        pendingReleases[size_t(pendingReleaseCount++)]={v.sample,v.track,v.pitch,velocity,v.instrument,float(gain),v.seed};
    }
    void flushReleases(){
        for(int i=0;i<pendingReleaseCount;i++){
            const auto &r=pendingReleases[size_t(i)];
            const auto *z=r.bank->pick3(LG_ZONE_RELEASE,r.pitch,r.velocity,mix64(r.seed^0x7E1EA5Eull));
            if(!z)continue;
            Voice *v=nullptr;for(auto &x:voices)if(!x.on){v=&x;break;}
            if(!v)for(auto &x:voices)if(x.releasing()&&(!v||x.envGain<v->envGain))v=&x;
            if(!v)v=&*std::min_element(voices.begin(),voices.end(),[](auto&a,auto&b){return a.level<b.level;});
            if(v->streamSlot>=0)releaseStream(*v);
            retire(*v);endOutput(*v);
            *v=Voice{true,r.pitch,r.track,-1,r.instrument,0,0,1e9,r.gain,0};
            v->outputAllowed=false;v->presetVersion=presets[size_t(r.track)].load(std::memory_order_relaxed);
            v->sample=r.bank;v->releaseSample=true;v->seed=r.seed;v->noteVelocity=r.velocity;
            setupZone3(*v,*z,r.pitch,-1);
            if(realismOn)placeVoice(*v);
            v->duration=double(z->frames)/(sr*v->playbackRatio);
            if(v->resident<z->frames)startStream(*v);
            v->velocity*=v->zoneGain;
        }
        pendingReleaseCount=0;
    }
    // An LGS3 zone on a voice: tune at trigger, the loop end as the zone's end, a pitch transpose
    // for melodic notes.
    void setupZone3(Voice &v,const LGSampleBank::Zone3 &z,int pitch,int pad){
        const auto &b=*v.sample;
        v.v3=true;v.z3=&z;v.hermite=b.hermite;v.stereo=b.channels==2;v.resident=z.resident;v.zoneGain=z.gain;
        v.zone={z.pitch,z.offset,z.loopStart>0&&z.loopEnd>0?z.loopEnd:z.frames,z.loopStart};
        v.playbackRatio=double(b.rate)/sr*z.tune;
        if(pad<0)v.playbackRatio*=std::exp2(double(pitch-z.pitch)/12);
    }
    // 59 · Streams (GrillaStream.h). The engine is published once by lg_stream_config; the audio
    // thread caches it per block. A slot belongs to one voice (`owner`) until the voice ends.
    std::unique_ptr<grilla::StreamEngine> streamOwner;std::atomic<grilla::StreamEngine*> streams{nullptr};grilla::StreamEngine *streamBlock=nullptr;
    int voiceIndex(const Voice &v) const {return int(&v-voices.data());}
    static uint64_t streamConsumed(const Voice &v){const int64_t used=int64_t(v.sampleCursor)-1-v.resident;return used>0?uint64_t(used):0;}
    void releaseStream(Voice &v){
        if(v.streamSlot>=0&&streamBlock)streamBlock->cancel(v.streamSlot);
        v.streamSlot=-1;v.ring=nullptr;
    }
    // Asks the reader for the rest of the zone. Without a free slot a streamed voice is stolen
    // (releasing first, then the quietest); without an engine the voice plays its head and fades.
    void startStream(Voice &v){
        auto *e=streamBlock;auto *bank=const_cast<LGSampleBank*>(v.sample);
        if(!e||!e->started()||!bank||!bank->stream||!v.z3)return;
        int chosen=-1;
        for(int i=0;i<e->slotCount&&chosen<0;i++){
            auto &slot=e->slot(i);
            if(slot.owner<0)chosen=i;
            else if(!voices[size_t(slot.owner)].on){voices[size_t(slot.owner)].streamSlot=-1;e->cancel(i);chosen=i;}
        }
        if(chosen<0){
            Voice *victim=nullptr;
            for(int i=0;i<e->slotCount;i++){
                auto &x=voices[size_t(e->slot(i).owner)];
                if(&x==&v)continue;
                if(!victim||(x.releasing()&&!victim->releasing())||(x.releasing()==victim->releasing()&&x.level<victim->level))victim=&x;
            }
            if(!victim)return;
            chosen=victim->streamSlot;retire(*victim);endOutput(*victim);victim->on=false;releaseStream(*victim);
        }
        bank->references.fetch_add(1,std::memory_order_relaxed);
        const auto &z=*v.z3;
        v.streamTag=e->post(chosen,bank,bank->stream,z.fileOffset,z.resident,z.frames,bank->channels);
        e->slot(chosen).owner=voiceIndex(v);
        v.streamSlot=chosen;v.ring=e->ring(chosen);v.ringMask=uint32_t(e->ringFrames-1);v.streamAvail=0;
    }
    // Whether the ring holds zone frame `need`. Synchronous mode (offline) fills it right here.
    bool streamReady(Voice &v,int need){
        const uint64_t want=uint64_t(need-v.resident)+1;
        if(want<=v.streamAvail)return true;
        auto *e=streamBlock;
        if(!e||v.streamSlot<0)return false;
        v.streamAvail=e->available(v.streamSlot,v.streamTag);
        if(want<=v.streamAvail)return true;
        if(e->threaded())return false;
        e->fillNow(v.streamSlot,v.streamTag,streamConsumed(v));
        v.streamAvail=e->available(v.streamSlot,v.streamTag);
        return want<=v.streamAvail;
    }
    // An underrun: fade over 5 ms from the last sample and retire; never block, never resume.
    void streamUnderrun(Voice &v){
        if(streamBlock)streamBlock->underruns.fetch_add(1,std::memory_order_relaxed);
        auto *tail=&*std::min_element(retirements.begin(),retirements.end(),[](const auto &a,const auto &b){return std::abs(a.sample)*a.remaining/a.total<std::abs(b.sample)*b.remaining/b.total;});
        const int count=std::max(1,int(std::ceil(sr*0.005)));*tail={v.lastSample,v.track,count,count};
        endOutput(v);v.on=false;releaseStream(v);
    }
    // End of a block: hand back the slots of ended voices, publish consumption, count.
    void streamBlockEnd(){
        auto *e=streamBlock;if(!e)return;
        const bool threaded=e->threaded();uint32_t active=0;float worst=std::numeric_limits<float>::infinity();
        for(int i=0;i<e->slotCount;i++){
            auto &slot=e->slot(i);if(slot.owner<0)continue;
            auto &v=voices[size_t(slot.owner)];
            if(!v.on||v.streamSlot!=i){if(v.streamSlot==i){v.streamSlot=-1;v.ring=nullptr;}e->cancel(i);continue;}
            active++;
            e->consume(i,v.streamTag,streamConsumed(v));
            if(threaded&&v.z3){
                const uint64_t total=uint64_t(v.z3->frames-v.resident),available=e->available(i,v.streamTag);
                if(available<total){const double ahead=double(v.resident)+double(available)-v.sampleCursor;worst=std::min(worst,float(ahead/(sr*std::max(1e-6,v.playbackRatio))*1000));}
            }
        }
        e->active.store(active,std::memory_order_relaxed);
        if(active>e->peak.load(std::memory_order_relaxed))e->peak.store(active,std::memory_order_relaxed);
        if(worst<e->worstMarginMs.load(std::memory_order_relaxed))e->worstMarginMs.store(worst,std::memory_order_relaxed);
        if(!threaded)e->drain();
    }
    // 59 · A mono track plays one voice. With legato a note that starts while the previous one
    // still sounds (or less than legatoSeconds after it ended) slurs: with portamento the previous
    // voice glides to the new pitch (returned in `slid`); else it crossfades into the new voice
    // over 40 ms (equal power) and the new voice skips its attack (`legatoFrom`). Other voices of
    // the track fade over 10 ms. `monoEnd` (rendered frames) remembers when the track's last note
    // ends, so a slur across a short gap still skips the attack after its voice has gone.
    std::array<double,MaxTracks> monoEnd=[]{std::array<double,MaxTracks> a{};a.fill(-1e18);return a;}();
    bool monoNote(int pitch,int track,double duration,int64_t tick,double into,Voice *&slid,bool &slurIn){
        const auto &e=expressions[size_t(track)];
        Voice *previous=nullptr;
        for(auto &x:voices)if(x.on&&x.track==track&&x.pad<0&&!x.releaseSample&&!x.fade.on&&!(x.xfadeTotal>0&&!x.xfadeIn)&&(!previous||x.age<previous->age))previous=&x;
        const double now=double(rendered),window=double(e.legato)*sr;
        const bool held=previous&&previous->age<previous->noteEndTime();
        const bool slur=e.legato>0&&(held||(previous&&previous->age<previous->noteEndTime()+double(e.legato))||now<monoEnd[size_t(track)]+window);
        monoEnd[size_t(track)]=now+duration*sr;
        if(slur&&e.portamento>0&&held&&previous->sample&&!previous->synth){
            auto &p=*previous;
            double target=double(p.sample->rate)/sr*std::exp2(double(pitch-p.zone.pitch)/12);
            if(p.v3)target*=p.z3->tune;
            const int frames=std::max(1,int(double(e.portamento)*sr));
            p.glideStep=std::pow(target/p.playbackRatio,1.0/frames);p.glideFrames=frames;
            p.pitch=pitch;p.duration=p.age+duration;
            if(p.release>0){p.noteOff=p.duration;p.duration+=p.release;}
            if(p.releaseArmed)p.releaseAt=p.release>0?p.noteOff:p.duration;
            p.tick=tick;p.modStart=p.age;p.modInto=into;
            if(p.modOn||curveCurrent>=0)attachModulation(p);
            for(auto &x:voices)if(&x!=&p&&x.on&&x.track==track&&x.pad<0&&!x.releaseSample)fadeOut(x,0.01);
            slid=&p;return true;
        }
        for(auto &x:voices)if(x.on&&x.track==track&&x.pad<0&&!x.releaseSample&&!(slur&&&x==previous))fadeOut(x,0.01);
        if(slur&&previous){
            auto &p=*previous;
            p.releaseArmed=false;p.xfade=0;p.xfadeTotal=std::max(1,int(0.04*sr));p.xfadeIn=false;p.modOn=true;
            p.duration=std::min(p.duration,p.age+0.04+1/sr);
        }
        slurIn=slur;
        return false;
    }
    // 59 · The expression of a melodic voice that trigger() has just set up.
    void expressVoice(Voice &v,int64_t tick,double into,double duration,bool legatoFrom){
        v.tick=tick;v.modInto=into;
        const auto &e=expressions[size_t(v.track)];
        if(e.vibCents>0||e.tremDB>0||(curveCurrent>=0&&tick>=0)){v.vibPhase=0.5+0.5*spread(v.seed,5);attachModulation(v);}
        if(legatoFrom){
            if(v.sample&&e.attackSkip>0){
                double skip=double(e.attackSkip)*v.sample->rate;
                if(v.v3&&v.resident<v.z3->frames)skip=std::min(skip,0.5*v.resident);
                v.sampleCursor=std::min(skip,double(std::max(0,v.zone.frames-2)));
            }
            v.xfade=0;v.xfadeTotal=std::max(1,int(0.04*sr));v.xfadeIn=true;v.modOn=true;
        }
        if(v.v3&&v.sample->tables3[LG_ZONE_RELEASE].layers>0){v.releaseArmed=true;v.releaseAt=v.release>0?v.noteOff:v.sample->ringsOut?duration:v.duration;}
    }
    ~LGKernel(){if(streamOwner){streamOwner->stop();streamOwner->releaseAll();}}
    // 58 · glue: the master bus compressor (lg_glue), off = never touched. A stereo-linked RMS
    // detector (attack 20 ms, release 250 ms) against a threshold that sits GlueOffsetDB under the
    // mix's own slow loudness (attack 0.4 s, release 3 s, floor −60 dBFS): 2:1 with a 6 dB soft
    // knee, at most 4 dB, no make-up. The reduction follows the music, not the song's level, so a
    // quiet ballad and a loud beat both lose about 2 dB.
    static constexpr double GlueOffsetDB=3,GlueFloorDB=-60,GlueKneeDB=6,GlueRatio=2,GlueMaxDB=4;
    std::atomic<int> glueOn{0};bool glueActive=false;double glueLevel=0,glueLoudness=0,glueReduction=0,glueAttack=0,glueRelease=0,glueRise=0,glueFall=0;
    void glue(float &left,float &right){
        const bool on=glueOn.load(std::memory_order_relaxed)!=0;
        if(!glueActive){glueActive=true;glueLevel=0;glueLoudness=0;glueReduction=0;}
        const double peak=std::max(std::abs(double(left)),std::abs(double(right))),power=peak*peak;
        glueLevel+=(power>glueLevel?glueAttack:glueRelease)*(power-glueLevel);
        glueLoudness+=(power>glueLoudness?glueRise:glueFall)*(power-glueLoudness);
        if(on){
            const double threshold=std::max(GlueFloorDB,10*std::log10(glueLoudness+1e-30)-GlueOffsetDB);
            const double over=10*std::log10(glueLevel+1e-30)-threshold;
            const double above=over<=-GlueKneeDB/2?0:over>=GlueKneeDB/2?over:(over+GlueKneeDB/2)*(over+GlueKneeDB/2)/(2*GlueKneeDB);
            glueReduction=std::min(GlueMaxDB,above*(1-1/GlueRatio));
        }else{
            glueReduction-=glueRelease*glueReduction;
            if(glueReduction<1e-4){glueActive=false;return;}
        }
        const float gain=float(std::pow(10.0,-glueReduction/20));
        left*=gain;right*=gain;
    }
    std::array<std::atomic<int>,MaxTracks+1> voiceCounts{};
    std::atomic<int> clockOut{0};bool clockRunning=false;double clockNext=0;
    void clockEmit(int status,int a=0,int b=0){renderHub->outputEvent(outputState,hostNow,status,a,b);}
    void clockTick(){
        if(!renderHub)return;
        if(clockOut.load(std::memory_order_relaxed)==0){if(clockRunning){clockEmit(0xFC);clockRunning=false;}return;}
        const bool running=active&&current>=0&&counting==0;
        const double tick=position.load(std::memory_order_relaxed);
        if(running&&!clockRunning){
            if(tick<0.5)clockEmit(0xFA);
            else{const int spp=std::min(16383,int(tick/240));clockEmit(0xF2,spp&127,(spp>>7)&127);clockEmit(0xFB);}
            clockNext=std::ceil(tick/40-1e-9)*40;clockRunning=true;
        }else if(!running&&clockRunning){clockEmit(0xFC);clockRunning=false;return;}
        if(!running)return;
        const double half=0.5*ticksPerFrame();
        if(tick+40<clockNext)clockNext=std::ceil(tick/40-1e-9)*40;     // loop restart
        if(tick>=clockNext-half){clockEmit(0xF8);clockNext+=40;}
    }
    std::array<std::atomic<int>,16> arpPitches{};std::atomic<int> arpCount{0},arpStep{240},arpMode{0},arpOctaves{1},arpVelocity{100};std::atomic<uint64_t> arpIdentity{0};
    // 55: how long each arpeggio note sounds within its step (0.1…1) and the random order's state.
    std::atomic<float> arpGate{0.8f};uint32_t arpRandom=0x9E3779B9u;
    std::atomic<uint32_t> arpSerial{0};uint32_t arpSeen=0;double arpNextTick=-1,arpFrames=0;int arpIndex=0;
    // I29: a custom pattern of up to 16 steps; each step is a held-note index (0…15) plus
    // 16 × octave (0…2), or −1 for a rest. Used by arpeggio mode 4.
    std::array<std::atomic<int>,16> arpPattern{};std::atomic<int> arpPatternLength{0};
    void arpTick(){
        const int count=std::min(16,arpCount.load(std::memory_order_acquire));
        if(count<=0)return;
        const uint32_t serial=arpSerial.load(std::memory_order_acquire);
        const int step=arpStep.load(std::memory_order_relaxed);
        bool fire=false;
        const double bpm=current>=0?slots[current].bpm:120;
        if(serial!=arpSeen){arpSeen=serial;arpIndex=0;arpRandom=0x9E3779B9u;fire=true;
            if(active&&current>=0){const double tick=position.load(std::memory_order_relaxed);arpNextTick=std::floor((tick+0.5*ticksPerFrame())/step+1)*step;}
            arpFrames=step/960.0*60/bpm*sr;
        }else if(active&&current>=0){
            const double tick=position.load(std::memory_order_relaxed),half=0.5*ticksPerFrame();
            if(tick+step<arpNextTick)arpNextTick=std::floor((tick+half)/step+1)*step;
            if(tick>=arpNextTick-half){fire=true;arpNextTick+=step;}
        }else if(--arpFrames<=0){fire=true;arpFrames+=step/960.0*60/bpm*sr;}
        if(!fire)return;
        const int track=identityTrack(arpIdentity.load(std::memory_order_relaxed));
        if(track<0)return;
        std::array<int,48> sequence{};int length=0;
        std::array<int,16> held{};for(int i=0;i<count;i++)held[size_t(i)]=arpPitches[size_t(i)].load(std::memory_order_relaxed);
        const int mode=arpMode.load(std::memory_order_relaxed),octaves=std::clamp(arpOctaves.load(std::memory_order_relaxed),1,3);
        const double gate=std::clamp(double(arpGate.load(std::memory_order_relaxed)),0.1,1.0);
        if(mode!=3)std::sort(held.begin(),held.begin()+count);
        if(mode==4){
            const int steps=std::clamp(arpPatternLength.load(std::memory_order_acquire),0,16);
            if(steps==0)return;
            const int code=arpPattern[size_t(arpIndex%steps)].load(std::memory_order_relaxed);++arpIndex;
            if(code<0)return;                                    // a rest keeps its place on the grid
            const int pitch=held[size_t((code&15)%count)]+12*((code>>4)&3);
            if(pitch>127)return;
            trigger(pitch,arpVelocity.load(std::memory_order_relaxed),track,-1,slots[current].instruments[track],step*gate/960.0*60/bpm);
            return;
        }
        for(int o=0;o<octaves;o++)for(int i=0;i<count;i++){const int p=held[size_t(i)]+12*o;if(p<=127)sequence[size_t(length++)]=p;}
        if(length==0)return;
        int position=arpIndex;
        if(mode==5){arpRandom^=arpRandom<<13;arpRandom^=arpRandom>>17;arpRandom^=arpRandom<<5;position=int(arpRandom%uint32_t(length));}
        else if(mode==1)position=length-1-(arpIndex%length);
        else if(mode==2&&length>1){const int period=2*length-2;const int k=arpIndex%period;position=k<length?k:period-k;}
        else position=arpIndex%length;
        ++arpIndex;
        const int pitch=sequence[size_t(std::clamp(position,0,length-1))];
        trigger(pitch,arpVelocity.load(std::memory_order_relaxed),track,-1,slots[current].instruments[track],step*gate/960.0*60/bpm);
    }
    void repeatTick(){
        const int pad=repeatPad.load(std::memory_order_acquire);
        if(pad<0)return;
        const uint32_t serial=repeatSerial.load(std::memory_order_acquire);
        const int step=repeatStep.load(std::memory_order_relaxed);
        bool fire=false;
        if(active&&current>=0){
            const double tick=position.load(std::memory_order_relaxed),half=0.5*ticksPerFrame();
            if(serial!=repeatSeen||tick+step<repeatNextTick){repeatSeen=serial;repeatNextTick=std::floor((tick+half)/step+1)*step;}
            if(tick>=repeatNextTick-half){fire=true;repeatNextTick+=step;}
        }else{
            const double bpm=current>=0?slots[current].bpm:120,frames=step/960.0*60/bpm*sr;
            if(serial!=repeatSeen){repeatSeen=serial;repeatFrames=frames;}
            if(--repeatFrames<=0){fire=true;repeatFrames+=frames;}
        }
        if(!fire)return;
        const int track=roleTrack(1,1);if(track<0)return;
        const int velocity=repeatVelocity.load(std::memory_order_relaxed);
        performance.emit(8,track,float(velocity),pad,1);trigger(36,velocity,track,pad,1,1);
    }
    static constexpr int LimiterMax=256;
    std::array<float,LimiterMax> limL{},limR{},limReq{},limGain{};int limPos=0,limLength=0;float limG1=1,limCoef=0;double limSum=0;bool limWasOn=false;
    void click(bool downbeat){
        static constexpr int pitches[3][2]={{96,84},{103,91},{84,72}};
        const int sound=std::clamp(metroSound.load(std::memory_order_relaxed),0,2);
        const bool accent=downbeat&&metroAccent.load(std::memory_order_relaxed)!=0;
        const int velocity=std::clamp(int(std::lround(65*metroGain.load(std::memory_order_relaxed))),1,127);
        trigger(pitches[sound][accent?0:1],velocity,Master,-1,0,0.035);
    }
    void dynamics(float *buses,int hostedMask=0,float *sides=nullptr){
        // Sidechain envelope: 10 ms attack hold after each kick, ~120 ms release.
        if(scHold>0){scEnv+=(1-scEnv)*float(1-std::exp(-1/(sr*0.002)));--scHold;}else if(scEnv>0){scEnv*=float(std::exp(-1/(sr*0.12)));if(scEnv<1e-5f)scEnv=0;}
        // 61 · A: a hosted strip sounds D frames after its notes, so it ducks under the envelope D frames late.
        const float hostedEnv=hostedOn?grilla::hosted::sidechain(hosted,scEnv,int64_t(rendered)):0.f;
        for(int t=0;t<MaxTracks;t++){
            const float depth=sidechainDepth[t].load(std::memory_order_relaxed);
            const float env=(hostedMask>>t)&1?hostedEnv:scEnv;
            if(depth>0&&env>0){const float duck=1-(1-std::pow(10.f,-depth/20))*env;buses[t]*=duck;if(sides)sides[t]*=duck;}
            const float amount=drive[t].load(std::memory_order_relaxed);
            if(amount>0){const float g=1+9*amount;buses[t]=std::tanh(g*buses[t])/g*(1+amount);}
            const int bits=crush[t].load(std::memory_order_relaxed);
            if(bits>0){const float steps=float(1<<(bits-1));buses[t]=std::round(buses[t]*steps)/steps;}
        }
    }
    bool limit(float &left,float &right){
        // Look-ahead peak limiter. The delay line is always written, so the
        // disabled path returns the input untouched (bit-identical). Enabled:
        // the required gain is held at its minimum over the look-ahead window,
        // released over ~80 ms and box-averaged over the same window. Each
        // averaged gain is at most the gain the delayed sample needs, and the
        // final min() makes that exact despite rounding.
        if(limLength==0){limLength=std::clamp(int(std::lround(sr*0.0015)),8,LimiterMax-2);limReq.fill(1);limGain.fill(1);limSum=limLength+1;limCoef=float(1-std::exp(-1/(sr*0.08)));}
        const float ceiling=limiterCeiling.load(std::memory_order_relaxed);
        const float peak=std::max(std::abs(left),std::abs(right));
        limPos=(limPos+1)%LimiterMax;
        limL[limPos]=left;limR[limPos]=right;limReq[limPos]=peak>ceiling?ceiling/peak:1.f;
        if(limiterOn.load(std::memory_order_relaxed)==0){
            if(limWasOn){limGain.fill(1);limSum=limLength+1;limG1=1;limWasOn=false;}
            return false;
        }
        limWasOn=true;
        float hold=1;for(int i=0;i<=limLength;i++)hold=std::min(hold,limReq[(limPos-i+LimiterMax)%LimiterMax]);
        limG1=std::min(hold,limG1+(1-limG1)*limCoef);
        const int oldest=(limPos-limLength-1+LimiterMax)%LimiterMax,out=(limPos-limLength+LimiterMax)%LimiterMax;
        limSum+=double(limG1)-double(limGain[oldest]);limGain[limPos]=limG1;
        const float gain=std::min(float(limSum/double(limLength+1)),limReq[out]);
        left=limL[out]*gain;right=limR[out]*gain;
        return true;
    }

    std::atomic<double> position{0}; std::atomic<uint64_t> clock{0};
    std::array<std::atomic<float>,Buses> gains, pans, meters; std::array<float,Buses> smooth{}, smoothPan{};std::array<float,MaxTracks> panValue{},panLeft{},panRight{};
    bool active=false,pendingInitialPlay=false; double origin=0; uint64_t elapsed=0,rendered=0; double previous=-1; long long cycle=0; int cursor=0; int lastBeat=-1;
    uint64_t trackLayoutToken=0;std::array<uint64_t,MaxTracks> trackLayoutKeys{};int trackLayoutCount=0;float lastLeft=0,lastRight=0,layoutFadeLeft=0,layoutFadeRight=0;int layoutFadeRemaining=0,layoutFadeTotal=1;
    // ---- 60 · Audio lanes 2.0, take streams, monitor ring, live tune and vocoder slots, latency lab (group K) ----
    // Lane strips (state per lane), the tempo delay and the lane meters.
    std::array<grilla::StripState,MaxAudioLanes> strips{};
    grilla::SendDelay sendDelay;
    std::atomic<int> delayDivision{0};std::atomic<float> delayFeedback{0.35f},delayHighCut{6000};std::atomic<uint32_t> delaySerial{0};uint32_t delaySeen=UINT32_MAX;
    struct LaneMeter {std::atomic<float> peakL{0},peakR{0},comp{0},deess{0};};
    std::array<LaneMeter,MaxAudioLanes> laneMeters{};
    std::array<float,MaxAudioLanes> lanePeakL{},lanePeakR{};
    uint64_t audioAdopted=0;bool lanesClassic=true;
    std::array<bool,MaxAudioLanes> laneModern{};std::array<double,MaxAudioLanes> laneLead{};std::array<int,MaxAudioLanes> laneIdle{};
    static constexpr int LaneIdleFrames=8192;
    const grilla::StripDesign defaultDesign=[]{grilla::StripDesign d;d.modern=true;d.gain=1;d.panLeft=d.panRight=std::cos(float(Pi/4));return d;}();
    float streamFadeStep=1;
    // Clips that can sound in this block (a superset, in clip order), rebuilt when the tick leaves the range.
    std::array<int16_t,MaxAudioClips> candidates{};int candidateCount=0;double candidateLow=1,candidateHigh=0,wrapLow=1,wrapHigh=0;
    void forgetCandidates(){candidateLow=1;candidateHigh=0;wrapLow=1;wrapHigh=0;candidateCount=0;}
    bool candidatesCover(double tick) const {return (tick>=candidateLow&&tick<=candidateHigh)||(tick>=wrapLow&&tick<=wrapHigh);}
    void buildCandidates(const AudioSnapshot &a,double tick,int frames){
        const auto &s=slots[size_t(current)];
        candidateLow=tick-1;candidateHigh=tick+std::max(1.0,ticksPerFrame()*double(frames+16));wrapLow=1;wrapHigh=0;
        if(s.loop&&candidateHigh>=s.end){wrapLow=s.start;wrapHigh=s.start+(candidateHigh-s.end)+1;}
        candidateCount=0;
        for(int i=0;i<a.count;i++){
            const auto &c=a.clips[size_t(i)].clip;
            if((c.endTick>candidateLow&&c.startTick<=candidateHigh)||(wrapHigh>wrapLow&&c.endTick>wrapLow&&c.startTick<=wrapHigh))candidates[size_t(candidateCount++)]=int16_t(i);
        }
    }
    // Live tune (LGLiveTune; the insert is group T's lgtune::LiveTune). lg_audio_tune initialises a lane's
    // insert on the control thread the first time it is enabled and publishes it; the audio thread hands
    // it the settings at a block boundary, runs it after the high-pass where it applies (playback, or the
    // monitored input with applyOnMonitor) and reads that lane's clips its latency early.
    std::array<Staged<LGLiveTune>,MaxAudioLanes> tuneStaged{};std::array<LGLiveTune,MaxAudioLanes> tunes{};std::array<const LGLiveTune*,MaxAudioLanes> tuneAdopted{};
    std::array<bool,MaxAudioLanes> tuneOn{},tuneWasOn{};std::array<int32_t,MaxAudioLanes> tuneMask{};std::array<int,MaxAudioLanes> tuneLatency{};
    std::array<LGLiveTune,MaxAudioLanes> tuneControl{};   // the control thread's copy (lg_tune_latency)
#if GRILLA_LIVE_TUNE
    std::array<std::unique_ptr<lgtune::LiveTune>,MaxAudioLanes> tuneOwners{};std::array<std::atomic<lgtune::LiveTune*>,MaxAudioLanes> tuneInserts{};std::array<lgtune::LiveTune*,MaxAudioLanes> tuneSeen{};
#endif
    // Block start: settings to the insert, whether it runs on this lane now, the mask in force.
    void adoptTune(int l,bool monitored){
        const auto *t=tuneStaged[size_t(l)].adopt();
        const bool changed=t&&t!=tuneAdopted[size_t(l)];
        if(changed){tunes[size_t(l)]=*t;tuneAdopted[size_t(l)]=t;}
#if GRILLA_LIVE_TUNE
        auto *insert=tuneInserts[size_t(l)].load(std::memory_order_acquire);
        if(insert&&(changed||insert!=tuneSeen[size_t(l)])){const bool fresh=insert!=tuneSeen[size_t(l)];insert->setParams(tunes[size_t(l)]);if(fresh)insert->reset();tuneSeen[size_t(l)]=insert;}
        const auto &settings=tunes[size_t(l)];
        tuneOn[size_t(l)]=insert&&settings.enabled&&(monitored?settings.applyOnMonitor:settings.applyOnPlayback);
        if(tuneOn[size_t(l)]&&!tuneWasOn[size_t(l)])insert->reset();
        tuneLatency[size_t(l)]=tuneOn[size_t(l)]?insert->latencyFrames():0;
        if(tuneOn[size_t(l)]){
            const auto *chords=chordCurrent>=0?&chordSlots[size_t(chordCurrent)]:nullptr;
            tuneMask[size_t(l)]=settings.followChords&&chords?lgtune::chordMaskAt(chords->chords.data(),chords->count,int64_t(position.load(std::memory_order_relaxed)),settings.pitchClassMask):settings.pitchClassMask;
        }
#else
        (void)monitored;tuneOn[size_t(l)]=false;tuneLatency[size_t(l)]=0;
#endif
        tuneWasOn[size_t(l)]=tuneOn[size_t(l)];
    }
    void tuneFrame(int lane,float &l,float &r,bool stereo){
#if GRILLA_LIVE_TUNE
        float *io[2]={&l,&r};
        tuneSeen[size_t(lane)]->process(io,stereo?2:1,1,tuneMask[size_t(lane)]);
#else
        (void)lane;(void)l;(void)r;(void)stereo;
#endif
    }
    void tuneReset(int lane){
#if GRILLA_LIVE_TUNE
        if(tuneOn[size_t(lane)])tuneSeen[size_t(lane)]->reset();
#else
        (void)lane;
#endif
    }
    // Vocoder (Vocoder.hpp): designs published by lg_audio_vocoder, state per lane.
    std::array<Staged<grilla::VocoderDesign>,MaxAudioLanes> vocoderStaged{};std::array<const grilla::VocoderDesign*,MaxAudioLanes> vocoderDesigns{};
    std::array<grilla::VocoderState,MaxAudioLanes> vocoders{};
    // The chord track's tone masks (lg_tune_chords), staged with the music revision like the curves.
    std::array<TuneChordSlot,3> chordSlots{};std::atomic<uint64_t> chordSerial{0};int chordCurrent=-1;
    void adoptTuneChords(){
        const int musical=current<0?-1:slots[size_t(current)].revision.load(std::memory_order_relaxed);
        int chosen=-1;uint64_t best=0;
        for(int i=0;i<3;i++){
            auto &s=chordSlots[size_t(i)];
            if(i==chordCurrent||s.state.load(std::memory_order_acquire)!=2)continue;
            int ready=2;if(!s.state.compare_exchange_strong(ready,3,std::memory_order_acq_rel))continue;
            if(s.revision<musical){s.state.store(0,std::memory_order_release);continue;}
            if(s.revision>musical){s.state.store(2,std::memory_order_release);continue;}
            if(chosen<0||s.serial>best){if(chosen>=0)chordSlots[size_t(chosen)].state.store(0,std::memory_order_release);chosen=i;best=s.serial;}
            else s.state.store(0,std::memory_order_release);
        }
        if(chosen>=0){if(chordCurrent>=0)chordSlots[size_t(chordCurrent)].state.store(0,std::memory_order_release);chordCurrent=chosen;}
        else if(chordCurrent>=0&&chordSlots[size_t(chordCurrent)].revision!=musical){chordSlots[size_t(chordCurrent)].state.store(0,std::memory_order_release);chordCurrent=-1;}
    }
    int chordMaskAt(double tick) const {
        if(chordCurrent<0)return 0;
        const auto &s=chordSlots[size_t(chordCurrent)];
        int lo=0,hi=s.count;
        while(lo<hi){const int mid=(lo+hi)/2;if(double(s.chords[size_t(mid)].tick)<=tick)lo=mid+1;else hi=mid;}
        if(lo==0)return 0;
        const auto &c=s.chords[size_t(lo-1)];
        return tick<double(c.tick)+double(c.duration)?c.pitchClassMask:0;
    }
    // The carrier's pitches (at most 6): the source track's sounding notes, the chord's tones from C3, or one note.
    void vocoderPitches(int lane,const grilla::VocoderDesign &d){
        int pitches[grilla::VocoderVoices];int count=0;
        if(d.carrier==2)pitches[count++]=d.fixedPitch;
        else if(d.carrier==1){const int mask=chordMaskAt(position.load(std::memory_order_relaxed));for(int pc=0;pc<12&&count<grilla::VocoderVoices;pc++)if(mask&(1<<pc))pitches[count++]=48+pc;}
        else{
            for(const auto &v:voices){
                if(!v.on||v.track!=d.sourceTrack||v.pad>=0||v.releasing()||v.age>=v.noteEndTime())continue;
                bool seen=false;for(int i=0;i<count;i++)if(pitches[i]==v.pitch)seen=true;
                if(!seen&&count<grilla::VocoderVoices)pitches[count++]=v.pitch;
            }
            for(int i=1;i<count;i++)for(int j=i;j>0&&pitches[j-1]>pitches[j];j--)std::swap(pitches[j-1],pitches[j]);
        }
        vocoders[size_t(lane)].setPitches(pitches,count,sr);
    }
    // Monitor ring (lg_monitor_*).
    std::unique_ptr<MonitorRing> monitorOwner;std::vector<std::unique_ptr<MonitorRing>> monitorRetired;std::atomic<MonitorRing*> monitorRing{nullptr};
    Staged<LGMonitorRoute> routeStaged{};LGMonitorRoute route{};bool routeOn=false;float routeGain=1;double punchWidth=1;
    MonitorRing *monitorSeen=nullptr;uint64_t monitorRead=0,monitorWindow=0,monitorSlack=UINT64_MAX;uint32_t monitorCushion=0,monitorValid=0;
    std::atomic<uint32_t> monitorCushionOut{0},monitorUnderruns{0},monitorOverruns{0};std::atomic<float> monitorLatency{0};
    void monitorBlockStart(int frames,uint64_t hostTime,double ticksPerSecond){
        monitorValid=0;
        auto *ring=monitorRing.load(std::memory_order_acquire);
        routeOn=ring&&route.enabled==1;
        if(!ring)return;
        const uint64_t written=ring->written.load(std::memory_order_acquire),want=uint64_t(frames);
        // A new ring: its newest block is this render's (the input callback ran first, as usual).
        if(ring!=monitorSeen){monitorSeen=ring;monitorRead=written-std::min(written,want);monitorCushion=0;monitorSlack=UINT64_MAX;monitorWindow=0;}
        if(!routeOn){monitorRead=written;monitorCushion=0;return;}
        uint64_t lag=written-monitorRead;
        if(lag>uint64_t(ring->frames)||lag>3*want+monitorCushion){   // far behind (a stall): skip ahead
            monitorOverruns.fetch_add(1,std::memory_order_relaxed);
            monitorRead=written-std::min<uint64_t>(written,want+monitorCushion);lag=written-monitorRead;
        }else if(lag<want){                                           // the input is late: one block more of cushion
            monitorUnderruns.fetch_add(1,std::memory_order_relaxed);
            monitorCushion=std::min<uint32_t>(monitorCushion+uint32_t(frames),ring->frames/4);
            monitorRead=written-std::min<uint64_t>(written,want+monitorCushion);lag=written-monitorRead;
            monitorSlack=UINT64_MAX;monitorWindow=0;
        }else{
            monitorSlack=std::min(monitorSlack,lag-want);monitorWindow+=want;
            if(monitorWindow>=uint64_t(2*sr)){
                if(monitorCushion>0&&monitorSlack>=monitorCushion){const uint32_t drop=std::min<uint32_t>(monitorCushion,uint32_t(frames));monitorCushion-=drop;monitorRead+=drop;lag-=drop;}
                monitorSlack=UINT64_MAX;monitorWindow=0;
            }
        }
        monitorValid=uint32_t(std::min<uint64_t>(lag,want));
        float latency=float(double(lag)/sr*1000);
        if(hostTime&&ticksPerSecond>0){
            const uint32_t before=ring->pushSequence.load(std::memory_order_acquire);
            const uint64_t pushHost=ring->pushHost.load(std::memory_order_relaxed),pushFrame=ring->pushFrame.load(std::memory_order_relaxed);
            if(!(before&1u)&&ring->pushSequence.load(std::memory_order_acquire)==before&&pushHost){
                const double inputHost=double(pushHost)+(double(int64_t(monitorRead-pushFrame))/sr)*ticksPerSecond;
                latency=float((double(hostTime)-inputHost)/ticksPerSecond*1000);
            }
        }
        monitorCushionOut.store(monitorCushion,std::memory_order_relaxed);monitorLatency.store(latency,std::memory_order_relaxed);
    }
    // The monitored input into its lane, ahead of the strip: punch crossfades centred on the punch ticks.
    void monitorMix(const grilla::StripDesign &d,int f,double tick,bool playing,float &l,float &r){
        float mL=0,mR=0;const auto *ring=monitorSeen;
        if(f<int(monitorValid)){const float *p=ring->data.get()+size_t((monitorRead+uint64_t(f))&ring->mask)*size_t(ring->channels);mL=p[0];mR=ring->channels==2?p[1]:p[0];}
        float inputGain=routeGain,playGain=route.hearLane?1.f:0.f;
        if(route.punchIn>=0){
            if(!playing)playGain=0;
            else{
                const auto ramp=[&](double centre){return std::clamp((tick-(centre-0.5*punchWidth))/punchWidth,0.0,1.0);};
                double u=ramp(route.punchIn);if(route.punchOut>=0)u-=ramp(route.punchOut);
                u=std::clamp(u,0.0,1.0);
                inputGain=float(double(routeGain)*std::sin(0.5*Pi*u));playGain=float(std::cos(0.5*Pi*u));
            }
        }
        if(d.stereo){
            if(ring->channels==2){l=l*playGain+mL*inputGain;r=r*playGain+mR*inputGain;}
            else{const float c=mL*inputGain*0.70710678f;l=l*playGain+c;r=r*playGain+c;}
        }else l=l*playGain+(ring->channels==2?0.5f*(mL+mR):mL)*inputGain;
    }
    // Take streams (GrillaTake.h): the per-block pass keys the slots by (take, first frame).
    bool primeHold=false;int primeFrames=0;uint32_t passSerial=0;
    struct TakeNeed {int16_t clip;int8_t next;int64_t frame;int slot;};
    std::array<TakeNeed,128> needs{};std::array<uint64_t,64> needLow{};
    void takePass(){
        auto *e=streamBlock;const int slotCount=e->takeSlots();
        ++passSerial;int needCount=0;
        auto *a=audioCurrent>=0?&audioSlots[size_t(audioCurrent)]:nullptr;
        if(a&&a->takeCount>0&&current>=0){
            const auto &s=slots[size_t(current)];
            const double tick=position.load(std::memory_order_relaxed),spt=60.0/(s.bpm*960),window=0.5/spt;
            const auto add=[&](int clip,int next,double into){
                const auto &slot=a->clips[size_t(clip)];
                const double seconds=slot.clip.offsetSeconds+into+laneLead[size_t(slot.clip.lane)]-slot.adtMaxSeconds;
                const int64_t frame=std::max<int64_t>(0,int64_t(std::floor(seconds*slot.rate))-2);
                if(frame>=slot.frames-1||needCount>=int(needs.size()))return;
                needs[size_t(needCount++)]={int16_t(clip),int8_t(next),frame,-1};
            };
            for(int n=0;n<a->takeCount;n++){
                const int clip=a->takeClips[size_t(n)];auto &slot=a->clips[size_t(clip)];
                slot.slotNow=slot.slotNext=-1;
                const auto &c=slot.clip;
                if(tick>=c.startTick&&tick<c.endTick)add(clip,0,(tick-c.startTick)*spt);
                else if(c.startTick>tick&&c.startTick<=tick+window)add(clip,0,0);
                if(s.loop&&tick+window>=s.end){
                    const double over=tick+window-s.end,entry=std::max(double(s.start),c.startTick);
                    if(entry<c.endTick&&entry<=s.start+over)add(clip,1,(entry-c.startTick)*spt);
                }
            }
        }
        const uint64_t reach=uint64_t(e->takeRingFrames-e->takeChunkFrames);
        // Needs a running slot already covers (same take, frames not yet released, within the ring's reach):
        // the clips' current needs first; then the loop-seam needs, which may share a slot only where they
        // do not hold back a current need (else that slot could never move on).
        for(int kind=0;kind<2;kind++)for(int i=0;i<needCount;i++){
            auto &need=needs[size_t(i)];if(need.next!=kind)continue;
            const auto *take=a->clips[size_t(need.clip)].take;
            int64_t best=-1;   // of the slots that cover it, the one holding the most frames from the need on
            for(int j=0;j<slotCount;j++){
                auto &t=e->take(j);
                if(!t.used||t.held!=take)continue;
                const int64_t rel=need.frame-t.start;
                if(rel<int64_t(t.low)||uint64_t(rel)-t.low>=reach)continue;
                if(kind==1&&t.mark==passSerial&&uint64_t(rel)<needLow[size_t(j)])continue;
                const int64_t held=int64_t(e->takeAvailable(j,t.tag))-rel;
                if(need.slot<0||held>best){need.slot=j;best=held;}
            }
            if(need.slot>=0){auto &t=e->take(need.slot);const uint64_t rel=uint64_t(need.frame-t.start);if(t.mark!=passSerial){t.mark=passSerial;needLow[size_t(need.slot)]=rel;}else needLow[size_t(need.slot)]=std::min(needLow[size_t(need.slot)],rel);}
        }
        // The rest get a free slot, or one no need kept.
        for(int i=0;i<needCount;i++){
            auto &need=needs[size_t(i)];if(need.slot>=0)continue;
            int chosen=-1;
            for(int j=0;j<slotCount&&chosen<0;j++)if(!e->take(j).used)chosen=j;
            for(int j=0;j<slotCount&&chosen<0;j++)if(e->take(j).mark!=passSerial){e->cancelTake(j);chosen=j;}
            if(chosen<0)continue;
            auto *take=a->clips[size_t(need.clip)].take;
            take->references.fetch_add(1,std::memory_order_relaxed);
            e->postTake(chosen,take,need.frame);
            e->take(chosen).mark=passSerial;needLow[size_t(chosen)]=0;need.slot=chosen;
            // A later need of the same stretch shares it.
            for(int k2=i+1;k2<needCount;k2++){auto &other=needs[size_t(k2)];if(other.slot<0&&a->clips[size_t(other.clip)].take==take&&other.frame>=need.frame&&uint64_t(other.frame-need.frame)<reach)other.slot=chosen;}
        }
        for(int i=0;i<needCount;i++){auto &need=needs[size_t(i)];if(need.slot<0)continue;auto &slot=a->clips[size_t(need.clip)];(need.next?slot.slotNext:slot.slotNow)=need.slot;}
        uint32_t activeSlots=0;
        for(int j=0;j<slotCount;j++){
            auto &t=e->take(j);if(!t.used)continue;
            if(t.mark!=passSerial){e->cancelTake(j);continue;}
            activeSlots++;t.low=needLow[size_t(j)];
            e->takeConsume(j,t.tag,t.low);
            if(!e->threaded())e->takeFillNow(j);
            t.avail=e->takeAvailable(j,t.tag);
        }
        e->takeActive.store(activeSlots,std::memory_order_relaxed);
        if(activeSlots>e->takePeak.load(std::memory_order_relaxed))e->takePeak.store(activeSlots,std::memory_order_relaxed);
    }
    // Whether every clip under the playhead holds 50 ms (or the rest of its take).
    bool takesReady(){
        auto *e=streamBlock;const auto *a=audioCurrent>=0?&audioSlots[size_t(audioCurrent)]:nullptr;
        if(!a||current<0)return true;
        const double tick=position.load(std::memory_order_relaxed),spt=60.0/(slots[size_t(current)].bpm*960);
        for(int n=0;n<a->takeCount;n++){
            const auto &slot=a->clips[size_t(a->takeClips[size_t(n)])];const auto &c=slot.clip;
            if(tick<c.startTick||tick>=c.endTick)continue;
            const int64_t at=int64_t((c.offsetSeconds+(tick-c.startTick)*spt+laneLead[size_t(c.lane)])*slot.rate);
            if(at>=slot.frames-1)continue;
            if(slot.slotNow<0)return false;
            auto &t=e->take(slot.slotNow);
            const int64_t wanted=std::min<int64_t>(int64_t(0.05*slot.rate),slot.frames-1-at);
            if(int64_t(e->takeAvailable(slot.slotNow,t.tag))-(at-t.start)<wanted)return false;
        }
        return true;
    }
    void takeBlockStart(bool begun,int frames){
        auto *e=streamBlock;
        if(!e||!e->started()||e->takeSlots()<=0){primeHold=false;return;}
        takePass();
        if(!active){primeHold=false;return;}
        if(begun&&e->threaded()&&!takesReady()){primeHold=true;primeFrames=0;silence();e->primeWaits.fetch_add(1,std::memory_order_relaxed);return;}
        if(primeHold){
            primeFrames+=frames;
            const bool ready=takesReady();
            // Up to 150 ms late rather than a dropout: 60 ms was too short for 35 streams on a busy machine
            // (the macOS CI runner, and older iPhones), and the first blocks then played starved.
            if(ready||primeFrames>=int(sr*0.15)){if(!ready)e->primeLate.fetch_add(1,std::memory_order_relaxed);primeHold=false;resetCursor(position.load(std::memory_order_relaxed));}
        }
    }
    // A streamed clip's frame at `position` (fractional): false when its frames are not in a ring (an
    // underrun); silence outside the take.
    bool takeRead(const AudioClipSlot &slot,double position,float &l,float &r){
        const int64_t index=int64_t(std::floor(position));
        if(index<0||index+1>=slot.frames){l=r=0;return true;}
        auto *e=streamBlock;if(!e)return false;
        const uint64_t ring=uint64_t(e->takeRingFrames);
        for(int pass=0;pass<2;pass++){
            const int j=pass==0?slot.slotNow:slot.slotNext;if(j<0)continue;
            auto &t=e->take(j);
            const int64_t rel=index-t.start;
            if(rel<int64_t(t.low)||uint64_t(rel)-t.low>=ring)continue;
            if(uint64_t(rel+1)>=t.avail){
                t.avail=e->takeAvailable(j,t.tag);
                if(uint64_t(rel+1)>=t.avail&&!e->threaded()){
                    // Offline: release half a ring behind and fill here (never on a live thread).
                    t.low=std::max<uint64_t>(t.low,uint64_t(std::max<int64_t>(0,rel-int64_t(ring/2))));
                    e->takeConsume(j,t.tag,t.low);e->takeFillNow(j);t.avail=e->takeAvailable(j,t.tag);
                }
                if(uint64_t(rel+1)>=t.avail)return false;
            }
            const uint64_t mask=ring-1;const int ch=slot.channels;
            const float *a0=t.ring+(uint64_t(rel)&mask)*uint64_t(ch),*a1=t.ring+(uint64_t(rel+1)&mask)*uint64_t(ch);
            const float fraction=float(position-double(index));
            l=a0[0]+(a1[0]-a0[0])*fraction;r=ch==2?a0[1]+(a1[1]-a0[1])*fraction:l;
            return true;
        }
        return false;
    }
    // Block start: adopt the layout, settings and routes; decide which lanes take the strip path; prime.
    void adoptAudio(){
        int chosen=-1;uint64_t best=audioCurrent>=0?audioSlots[size_t(audioCurrent)].sequence:0;
        for(int i=0;i<3;i++)if(i!=audioCurrent&&audioSlots[size_t(i)].state.load(std::memory_order_acquire)==2&&audioSlots[size_t(i)].sequence>best){best=audioSlots[size_t(i)].sequence;chosen=i;}
        if(chosen>=0){int ready=2;if(audioSlots[size_t(chosen)].state.compare_exchange_strong(ready,3,std::memory_order_acq_rel)){
            if(audioCurrent>=0)audioSlots[size_t(audioCurrent)].state.store(0,std::memory_order_release);
            audioCurrent=chosen;}}
    }
    void laneBlockStart(bool begun,int frames,uint64_t hostTime,double ticksPerSecond){
        adoptAudio();
        const AudioSnapshot *a=audioCurrent>=0?&audioSlots[size_t(audioCurrent)]:nullptr;
        if(a&&a->sequence!=audioAdopted){audioAdopted=a->sequence;for(int l=0;l<MaxAudioLanes;l++)strips[size_t(l)].adopt(l<a->laneCount?a->designs[size_t(l)]:defaultDesign,sr);forgetCandidates();}
        {const uint32_t serial=delaySerial.load(std::memory_order_acquire);if(serial!=delaySeen){delaySeen=serial;sendDelay.configure(delayDivision.load(std::memory_order_relaxed),delayFeedback.load(std::memory_order_relaxed),delayHighCut.load(std::memory_order_relaxed));}}
        if(const auto *r=routeStaged.adopt())route=*r;
        routeGain=std::pow(10.f,std::clamp(route.gainDB,-60.f,12.f)/20);
        punchWidth=current>=0?std::max(1e-6,double(route.crossfadeMs)/1000*slots[size_t(current)].bpm*960/60):1;
        monitorBlockStart(frames,hostTime,ticksPerSecond);
        adoptTuneChords();
        for(int l=0;l<MaxAudioLanes;l++){
            adoptTune(l,routeOn&&route.lane==l);
            const auto *v=vocoderStaged[size_t(l)].adopt();
            const bool on=v&&v->on;
            if(on&&!vocoderDesigns[size_t(l)])vocoders[size_t(l)].reset();
            vocoderDesigns[size_t(l)]=on?v:nullptr;
        }
        lanesClassic=true;
        for(int l=0;l<MaxAudioLanes;l++){
            const bool inLayout=a&&l<a->laneCount,monitored=routeOn&&route.lane==l;
            laneModern[size_t(l)]=(inLayout&&a->designs[size_t(l)].modern)||tuneOn[size_t(l)]||vocoderDesigns[size_t(l)]||monitored;
            if(laneModern[size_t(l)])lanesClassic=false;
            double lead=inLayout?double(a->designs[size_t(l)].latency):0.0;
            if(tuneOn[size_t(l)])lead+=tuneLatency[size_t(l)];
            laneLead[size_t(l)]=lead/sr;
        }
        // Play or a seek starts the strips from silence, so they equal an export from the same start.
        if(begun){for(int l=0;l<MaxAudioLanes;l++)if(!(routeOn&&route.lane==l)){strips[size_t(l)].reset();vocoders[size_t(l)].reset();tuneReset(l);laneIdle[size_t(l)]=0;}}
        takeBlockStart(begun,frames);
    }
    void laneBlockEnd(int frames){
        if(routeOn&&monitorSeen)monitorRead+=monitorValid;
        const float decay=float(std::exp(-double(frames)/(sr*0.12)));
        for(int l=0;l<MaxAudioLanes;l++){
            auto &m=laneMeters[size_t(l)];
            m.peakL.store(std::max(lanePeakL[size_t(l)],m.peakL.load(std::memory_order_relaxed)*decay),std::memory_order_relaxed);
            m.peakR.store(std::max(lanePeakR[size_t(l)],m.peakR.load(std::memory_order_relaxed)*decay),std::memory_order_relaxed);
            const auto *a=audioCurrent>=0?&audioSlots[size_t(audioCurrent)]:nullptr;
            const bool strip=laneModern[size_t(l)]&&a&&l<a->laneCount;
            m.comp.store(strip&&a->designs[size_t(l)].comp?float(strips[size_t(l)].compReduction):0.f,std::memory_order_relaxed);
            m.deess.store(strip&&a->designs[size_t(l)].deess?float(-strips[size_t(l)].deessApplied):0.f,std::memory_order_relaxed);
        }
        lanePeakL.fill(0);lanePeakR.fill(0);
    }
    // One lane's strip on one frame (mono lanes use `l` only).
    void stripFrame(int lane,const grilla::StripDesign &d,float &l,float &r,uint64_t grid){
        auto &st=strips[size_t(lane)];const bool stereo=d.stereo;
        l=st.highPassL.process(l);if(stereo)r=st.highPassR.process(r);
        if(tuneOn[size_t(lane)])tuneFrame(lane,l,r,stereo);
        if(const auto *v=vocoderDesigns[size_t(lane)]){
            if((grid&31u)==0||vocoders[size_t(lane)].fresh){vocoderPitches(lane,*v);vocoders[size_t(lane)].fresh=false;}
            const float y=vocoders[size_t(lane)].process(*v,stereo?0.5f*(l+r):l);
            l=y;if(stereo)r=y;
        }
        l=st.eqL.process(l);if(stereo)r=st.eqR.process(r);
        if(d.deess)st.deess(d,l,r,stereo);
        if(d.comp)st.compress(d,l,r,stereo);
        if(d.saturation){l=st.satL.process(l,d.drive);if(stereo)r=st.satR.process(r,d.drive);}
    }
    // The audio lanes on one frame when any lane takes the strip path (54 lanes keep their exact arithmetic).
    void lanesFrame(float &left,float &right,float &send,float &delayIn,float ramp,float *audioPeak,int f,int frames){
        auto *a=audioCurrent>=0?&audioSlots[size_t(audioCurrent)]:nullptr;
        const bool playing=a&&active&&current>=0&&!primeHold;
        float inL[MaxAudioLanes]={},inR[MaxAudioLanes]={};
        double tick=current>=0?position.load(std::memory_order_relaxed):0;
        if(playing&&a->count>0){
            const double secondsPerTick=60.0/(slots[size_t(current)].bpm*960);
            if(!candidatesCover(tick))buildCandidates(*a,tick,frames-f);
            for(int n=0;n<candidateCount;n++){
                auto &slot=a->clips[size_t(candidates[size_t(n)])];const auto &c=slot.clip;
                if(tick<c.startTick||tick>=c.endTick)continue;
                const int lane=c.lane;
                const double into=(tick-c.startTick)*secondsPerTick,until=(c.endTick-tick)*secondsPerTick;
                double envelope=std::min(1.0,std::min(into,until)/0.002);
                if(c.fadeInSeconds>0)envelope=std::min(envelope,into/c.fadeInSeconds);
                if(c.fadeOutSeconds>0)envelope=std::min(envelope,until/c.fadeOutSeconds);
                if(!laneModern[size_t(lane)]){
                    // The 54 read, unchanged.
                    const auto &buffer=*slot.buffer;const double position=(c.offsetSeconds+into)*buffer.rate;
                    const int64_t index=int64_t(position);
                    if(index<0||index+1>=int64_t(buffer.samples.size()))continue;
                    const float fraction=float(position-double(index));
                    const float value=buffer.samples[size_t(index)]+(buffer.samples[size_t(index+1)]-buffer.samples[size_t(index)])*fraction;
                    inL[lane]+=value*slot.gain*float(envelope);
                    continue;
                }
                if(slot.fadeShape==1)envelope=std::sin(0.5*Pi*envelope);
                double seconds=c.offsetSeconds+into+laneLead[size_t(lane)];
                if(slot.adt)seconds-=slot.adtDelay(into);
                float vL=0,vR=0;bool mono=true;
                if(slot.buffer){
                    const auto &buffer=*slot.buffer;const double position=seconds*buffer.rate;
                    const int64_t index=int64_t(position);
                    if(index<0||index+1>=int64_t(buffer.samples.size()))continue;
                    const float fraction=float(position-double(index));
                    vL=vR=buffer.samples[size_t(index)]+(buffer.samples[size_t(index+1)]-buffer.samples[size_t(index)])*fraction;
                }else{
                    mono=slot.channels==1;
                    if(takeRead(slot,seconds*slot.rate,vL,vR)){
                        slot.heldL=vL;slot.heldR=vR;slot.starved=false;
                        if(slot.streamGain<1){slot.streamGain=std::min(1.f,slot.streamGain+streamFadeStep);vL*=slot.streamGain;vR*=slot.streamGain;}
                    }else{
                        if(!slot.starved){slot.starved=true;if(streamBlock)streamBlock->takeUnderruns.fetch_add(1,std::memory_order_relaxed);}
                        slot.streamGain=std::max(0.f,slot.streamGain-streamFadeStep);vL=slot.heldL*slot.streamGain;vR=slot.heldR*slot.streamGain;
                    }
                }
                if(a->designs[size_t(lane)].stereo){inL[lane]+=vL*slot.gain*float(envelope)*slot.panLeft;inR[lane]+=vR*slot.gain*float(envelope)*slot.panRight;}
                else inL[lane]+=(mono?vL:0.5f*(vL+vR))*slot.gain*float(envelope);
            }
        }
        const uint64_t grid=playing?elapsed:rendered;
        for(int lane=0;lane<MaxAudioLanes;lane++){
            const bool inLayout=a&&lane<a->laneCount,monitored=routeOn&&route.lane==lane;
            if(!laneModern[size_t(lane)]){
                if(!inLayout||!playing||a->count<=0)continue;
                // The 54 lane, unchanged.
                audioSmooth[size_t(lane)]+=(a->gain[size_t(lane)]-audioSmooth[size_t(lane)])*ramp;
                const float amp=inL[lane]*audioSmooth[size_t(lane)];
                const float outL=amp*a->panLeft[size_t(lane)],outR=amp*a->panRight[size_t(lane)];
                left+=outL;right+=outR;
                audioPeak[lane]=std::max(audioPeak[lane],std::abs(amp));
                lanePeakL[size_t(lane)]=std::max(lanePeakL[size_t(lane)],std::abs(outL));lanePeakR[size_t(lane)]=std::max(lanePeakR[size_t(lane)],std::abs(outR));
                continue;
            }
            if(!(playing&&inLayout)&&!monitored)continue;
            const auto &d=inLayout?a->designs[size_t(lane)]:defaultDesign;
            float l=inL[lane],r=d.stereo?inR[lane]:0.f;
            if(monitored)monitorMix(d,f,tick,playing,l,r);
            if(l==0&&r==0&&!monitored&&!vocoderDesigns[size_t(lane)]&&!tuneOn[size_t(lane)]){
                // A silent lane past its tail: the strip rests (deterministic, so live still equals export).
                if(laneIdle[size_t(lane)]>=LaneIdleFrames){audioSmooth[size_t(lane)]+=(d.gain-audioSmooth[size_t(lane)])*ramp;continue;}
                laneIdle[size_t(lane)]++;
            }else laneIdle[size_t(lane)]=0;
            stripFrame(lane,d,l,r,grid);
            auto &st=strips[size_t(lane)];
            audioSmooth[size_t(lane)]+=(d.gain-audioSmooth[size_t(lane)])*ramp;
            st.roomLevel+=(d.sendRoom-st.roomLevel)*ramp;st.delayLevel+=(d.sendDelay-st.delayLevel)*ramp;
            const float gain=audioSmooth[size_t(lane)];
            float outL,outR;
            if(d.stereo){
                const float ampL=l*gain,ampR=r*gain,mid=0.5f*(ampL+ampR);
                if(st.roomLevel!=0)send+=mid*st.roomLevel;
                if(st.delayLevel!=0)delayIn+=mid*st.delayLevel;
                outL=ampL*d.panLeft;outR=ampR*d.panRight;
                audioPeak[lane]=std::max(audioPeak[lane],std::max(std::abs(ampL),std::abs(ampR)));
            }else{
                const float amp=l*gain;
                if(st.roomLevel!=0)send+=amp*st.roomLevel;
                if(st.delayLevel!=0)delayIn+=amp*st.delayLevel;
                outL=amp*d.panLeft;outR=amp*d.panRight;
                audioPeak[lane]=std::max(audioPeak[lane],std::abs(amp));
            }
            left+=outL;right+=outR;
            lanePeakL[size_t(lane)]=std::max(lanePeakL[size_t(lane)],std::abs(outL));lanePeakR[size_t(lane)]=std::max(lanePeakR[size_t(lane)],std::abs(outR));
        }
    }
    // Latency probe (lg_latency_probe): played after the master chain, stamped per probe.
    Staged<ProbeRequest> probeStaged{};const ProbeRequest *probe=nullptr;int probeIndex=0,probePos=-1;uint64_t probeNext=0;
    std::array<std::atomic<uint64_t>,32> probeFrameStamps{},probeHostStamps{};std::atomic<int> probeCount{0},probeDone{0};
    void probeBlockStart(){
        const auto *p=probeStaged.adopt();
        if(p!=probe){probe=p;probeIndex=0;probePos=-1;probeNext=rendered;}
    }
    float probeSample(){
        if(!probe)return 0;
        if(probeIndex<probe->repeats&&rendered==probeNext){
            probeFrameStamps[size_t(probeIndex)].store(rendered,std::memory_order_relaxed);probeHostStamps[size_t(probeIndex)].store(hostNow,std::memory_order_relaxed);
            probeIndex++;probeDone.store(probeIndex,std::memory_order_release);
            probePos=0;probeNext+=uint64_t(probe->interval);
        }
        if(probePos<0)return 0;
        const float value=probe->signal[size_t(probePos)]*probe->level;
        if(++probePos>=probe->length)probePos=-1;
        return value;
    }
    // Touch stamps (lg_pad_at): the last 64 pad hits with the touch's host time.
    std::array<std::atomic<uint64_t>,64> touchTouch{},touchTrigger{},touchFrame{};std::array<std::atomic<int32_t>,64> touchPad{};std::atomic<uint32_t> touchWrite{0};
    void stampTouch(uint64_t touch,int pad){
        const uint32_t w=touchWrite.load(std::memory_order_relaxed);const size_t at=w%64;
        touchTouch[at].store(touch,std::memory_order_relaxed);touchTrigger[at].store(hostNow,std::memory_order_relaxed);touchFrame[at].store(rendered,std::memory_order_relaxed);touchPad[at].store(pad,std::memory_order_relaxed);
        touchWrite.store(w+1,std::memory_order_release);
    }
    // Render load (lg_render_load) and the low-latency flag (lg_low_latency).
    std::atomic<uint64_t> loadBlocks{0},loadOver{0},loadNear{0};std::atomic<float> loadWorst{0},loadMean{0};std::atomic<uint32_t> loadFrames{0};std::atomic<int> loadReset{0};
    uint64_t loadCount=0,loadOverCount=0,loadNearCount=0;double loadSum=0,loadWorstValue=0;
    std::atomic<int> lowLatency{0};
    void measureLoad(std::chrono::steady_clock::time_point begin,int frames){
        if(loadReset.exchange(0,std::memory_order_acq_rel)){loadCount=loadOverCount=loadNearCount=0;loadSum=loadWorstValue=0;}
        const double seconds=std::chrono::duration<double>(std::chrono::steady_clock::now()-begin).count();
        const double ratio=frames>0?seconds/(double(frames)/sr):0;
        loadCount++;loadSum+=ratio;loadWorstValue=std::max(loadWorstValue,ratio);
        if(ratio>1)loadOverCount++;else if(ratio>0.8)loadNearCount++;
        loadBlocks.store(loadCount,std::memory_order_relaxed);loadOver.store(loadOverCount,std::memory_order_relaxed);loadNear.store(loadNearCount,std::memory_order_relaxed);
        loadWorst.store(float(loadWorstValue),std::memory_order_relaxed);loadMean.store(float(loadSum/double(loadCount)),std::memory_order_relaxed);
        loadFrames.store(uint32_t(std::max(0,frames)),std::memory_order_relaxed);
    }
    explicit LGKernel(double rate):sr(rate),fx(rate),kitFrames(int(std::ceil(rate))),reverb(rate),sendDelay(rate) {
        // 60 · Lane strips: the half-band table is built here, never first on an audio thread.
        grilla::halfbandTaps();for(auto &strip:strips)strip.prepare(rate);
        streamFadeStep=float(1/(0.005*rate));
        glueAttack=1-std::exp(-1/(rate*0.020));glueRelease=1-std::exp(-1/(rate*0.250));glueRise=1-std::exp(-1/(rate*0.4));glueFall=1-std::exp(-1/(rate*3.0));
        panValue.fill(std::numeric_limits<float>::quiet_NaN());
        for(int i=0;i<Buses;i++){presets[i].store(1);gains[i].store(i==Master?0.708f:0.5f);pans[i].store(0);meters[i].store(0);smooth[i]=gains[i].load(); }
        auto generate=[&](std::array<std::vector<float>,16>&bank,int frames){
        uint32_t noise=0x4c47524c;
        for(int pad=0;pad<16;pad++) {
            bank[pad].resize(frames);
            double low=0;
            for(int f=0;f<frames;f++) {
                double t=f/sr; noise^=noise<<13;noise^=noise>>17;noise^=noise<<5; double n=double(noise)/2147483648.0-1;
                double x=0;
                if(pad==0) x=std::sin(2*Pi*(48*t+7*(1-std::exp(-t*35))))*std::exp(-t*12);
                else if(pad==1||pad==4||pad==5) x=(n*0.72+std::sin(2*Pi*(pad==5?420:185)*t)*0.28)*std::exp(-t*(pad==5?55:18));
                else if(pad==2||pad==3||pad==9||pad==10||pad==11||pad==14) {low+=0.18*(n-low);x=(n-low)*std::exp(-t*(pad==3?9:pad==9?4:pad==2?65:22));}
                else x=(std::sin(2*Pi*(95+(pad-6)*44)*t)+0.18*n)*std::exp(-t*(pad==12?20:12));
                bank[pad][f]=float(x*0.5*std::min(1.0,t*2000));
            }
        }
        };generate(kit,LegacyKitFrames);if(kitFrames!=LegacyKitFrames)generate(kitV2,kitFrames);
    }
    void endOutput(Voice &v){if(renderHub&&v.outputChannel>=0&&v.outputEpoch==uint32_t(outputState>>33))renderHub->outputOff(outputState,hostNow,v.outputChannel,v.outputPitch);v.outputChannel=-1;}
    void startOutput(Voice &v){if(!renderHub||!v.outputAllowed)return;const auto remainingFrames=uint64_t(std::max(0.0,std::round((std::min(v.duration,v.noteOff)-v.age)*sr)));if(remainingFrames==0)return;constexpr int map[16]={36,38,42,46,39,37,45,47,50,49,51,54,56,75,70,82};v.outputPitch=v.pad>=0?map[v.pad]:v.pitch;v.outputEpoch=uint32_t(outputState>>33);v.outputEndFrame=rendered+remainingFrames;v.outputChannel=renderHub->outputOn(outputState,hostNow,v.track,v.outputPitch,v.noteVelocity>0?v.noteVelocity:int(v.velocity*127+0.5f));}
    void retire(const Voice &v){
        if(!v.on||(!v.sample&&v.presetVersion<2)||v.lastSample==0)return;
        auto *tail=&*std::min_element(retirements.begin(),retirements.end(),[](const auto &a,const auto &b){return std::abs(a.sample)*a.remaining/a.total<std::abs(b.sample)*b.remaining/b.total;});
        const int count=std::max(1,int(std::ceil(sr*0.003)));*tail={v.lastSample,v.track,count,count};
    }
    // 61 · A: the hosted slots get their all notes off with the voices (all: live notes and the pedal too).
    void silence(bool all=false){if(hostedOn)grilla::hosted::allNotesOff(hosted,all,int64_t(rendered));for(auto &v:voices)if(all||v.sourceKey<0){if(!all)retire(v);endOutput(v);v.on=false;}if(all){sustain.fill(false);for(auto &tail:retirements)tail.remaining=0;layoutFadeRemaining=0;}}
    // I34: which layer of a layered pad sounds — an equal velocity split, or the next in turn.
    std::array<uint32_t,16> padRobin{};
    // U37: how many times each pad has sounded (live and from the song); read by the UI to light pads.
    std::array<std::atomic<uint32_t>,16> padHits{};
    int padLayer(int pad,int velocity,const LGSampleBank &bank){
        if(bank.layers<2||pad<0||pad>=16)return 0;
        if(bank.layerMode==1)return int(padRobin[size_t(pad)]++%uint32_t(bank.layers));
        return std::min(bank.layers-1,std::clamp(velocity,1,127)*bank.layers/128);
    }
    // `tick` is the song tick of a scheduled note (the per-hit seed); -1 for live notes.
    // `into`: seconds of the note already gone (a note started mid-way), for its curve.
    Voice *trigger(int pitch,int velocity,int track,int pad,int instrument,double duration,bool output=true,int64_t tick=-1,double into=0){
        const bool tracked=track>=0&&track<MaxTracks;
        // 61 · A: a track played by a hosted slot makes no voice; the note goes to its slot's events (pads as GM
        // notes). Its kick still drives the sidechain and the pads still light; a mono track's note curve bends it.
        if(hostedOn&&tracked&&grilla::hosted::owns(hosted,track)){
            if(pad==0)scHold=std::max(1,int(sr*0.01));
            if(pad>=0&&pad<16)padHits[size_t(pad)].fetch_add(1,std::memory_order_relaxed);
            if(pad<0&&expressions[size_t(track)].mono)hostedCurves[size_t(track)]={tick,pitch,rendered,into};
            grilla::hosted::noteOn(hosted,track,pitch,pad,velocity,duration,int64_t(rendered));return nullptr;
        }
        const FeelTrack &feeling=tracked?feel[size_t(track)]:noFeel;
        // A sampled melodic track with a glide slides a still-sounding note to the new pitch
        // instead of starting another one (overlapping notes = a slide).
        if(pad<0&&tracked){
            const float glide=glideTime[size_t(track)].load(std::memory_order_relaxed);
            if(glide>0)for(auto &x:voices)if(x.on&&x.track==track&&x.pad<0&&x.sample&&!x.synth&&x.age<x.duration-0.012&&x.age<x.noteOff){
                double target=double(x.sample->rate)/sr*std::exp2(double(pitch-x.zone.pitch)/12);
                if(x.v3)target*=x.z3->tune;
                const int frames=std::max(1,int(double(glide)*sr));
                x.glideStep=std::pow(target/x.playbackRatio,1.0/frames);x.glideFrames=frames;
                x.pitch=pitch;x.duration=x.age+duration;x.velocity=std::max(x.velocity,velocityGain(feeling,velocity));
                if(x.release>0){x.noteOff=x.duration;x.duration+=x.release;}
                if(x.releaseArmed)x.releaseAt=x.release>0?x.noteOff:x.duration;
                return &x;
            }
        }
        // 59 · A mono track (lg_track_expression): legato, portamento, one voice at a time.
        bool legatoFrom=false;
        if(pad<0&&tracked&&expressions[size_t(track)].mono){Voice *slid=nullptr;if(monoNote(pitch,track,duration,tick,into,slid,legatoFrom))return slid;}
        if(pad==2)for(auto &v:voices)if(v.on&&v.pad==3){if(const double fade=chokeSeconds(v);fade>0)fadeOut(v,fade);else if(v.presetVersion>=2){retire(v);endOutput(v);v.on=false;}else{v.duration=std::min(v.duration,v.age+0.004);}}
        if(pad>=0&&track>=0&&track<MaxTracks){
            const int group=choke[track][pad].load(std::memory_order_relaxed);
            if(group>0)for(auto &v:voices)if(v.on&&v.track==track&&v.pad>=0&&v.pad!=pad&&choke[track][v.pad].load(std::memory_order_relaxed)==group){if(const double fade=chokeSeconds(v);fade>0)fadeOut(v,fade);else{retire(v);endOutput(v);v.on=false;}}
            if(pad==0)scHold=std::max(1,int(sr*0.01));
        }
        if(pad>=0&&pad<16)padHits[size_t(pad)].fetch_add(1,std::memory_order_relaxed);
        // A1 · a repeat of the same pitch (the same pad) fades the newest earlier voice and
        // retires any older one, so a (track, pitch) never holds more than 2 voices.
        if(tracked&&feeling.sameFade>0){
            const auto same=[&](const Voice &x){return x.on&&x.track==track&&(pad>=0?x.pad==pad:(x.pad<0&&x.pitch==pitch));};
            Voice *newest=nullptr;
            for(auto &x:voices)if(same(x)&&(!newest||x.age<newest->age))newest=&x;
            if(newest){
                for(auto &x:voices)if(&x!=newest&&same(x)){retire(x);endOutput(x);x.on=false;}
                fadeOut(*newest,double(feeling.sameFade)/1000);
            }
        }
        Voice *v=nullptr; for(auto &x:voices)if(!x.on){v=&x;break;}
        // Steal a voice in release (or fading) first, the quietest; none exist without feel.
        if(!v)for(auto &x:voices)if(x.releasing()&&(!v||x.envGain<v->envGain))v=&x;
        if(!v) v=&*std::min_element(voices.begin(),voices.end(),[](auto&a,auto&b){return a.level<b.level;});
        if(v->streamSlot>=0)releaseStream(*v);
        retire(*v);endOutput(*v);*v=Voice{true,pitch,track,pad,instrument,0,0,duration,float(velocity/127.0),0};v->outputAllowed=output;v->presetVersion=presets[track].load(std::memory_order_relaxed);
        v->phaseStep=440*std::pow(2.,(pitch-69)/12.)/sr;
        if(v->presetVersion>=2){if(pad>=0)v->duration=kitFrames/sr;v->decayStep=std::exp(-(instrument==2?1.5:0.7)/sr);}
        if(v->presetVersion>=3){
            const bool warm=v->presetVersion==3;
            if(pad>=0){
                // Derive each kit from the existing rate-correct bank. Per-voice
                // pitch and tone state need no extra sample banks or RT memory.
                v->playbackRatio=warm?0.92:1.10;
                v->duration=std::ceil(kitFrames/v->playbackRatio)/sr;
                const double cutoff=pad==0?900:(pad==2||pad==3?4800:2600);
                v->toneAlpha=1-std::exp(-2*Pi*std::min(sr*0.4,cutoff)/sr);
                if(!warm)v->attack=0.002;
            }else{
                const double second=warm?(instrument==2?0.06:0.10):(instrument==3?0.48:0.38);
                const double third=warm?0:(instrument==2?0.16:0.22);
                const std::array<double,4> weights={1,second,third,warm?0:0.08};
                for(int harmonic=1;harmonic<=4;harmonic++)v->partials[harmonic-1]=weights[harmonic-1]*std::clamp((0.49-v->phaseStep*harmonic)/0.04,0.0,1.0);
                v->attack=warm?0.006:0.0025;
                const double decay=warm?(instrument==2?0.9:0.45):(instrument==2?1.7:1.1);
                v->decayStep=std::exp(-decay/sr);
            }
        }
        const uint64_t seed=tracked?hitSeed(track,pitch,pad,tick):0;
        v->seed=seed;
        if(current>=0){
            v->sample=slots[current].sampleAt(track,pad);
            if(v->sample&&v->sample->v3){
                // 59 · LGS3: the zone of this kind, layer and variant (a kit pad never borrows a pad).
                const auto *z=v->sample->pick3(LG_ZONE_NOTE,pad>=0?pad:pitch,velocity,mix64(seed^0x5EEDu));
                // 65 · neighbour round robin (lg_track_realism borrow)
                const auto *own=z;
                if(z&&pad<0&&tracked&&realism[size_t(track)].borrow>0)z=borrowZone(*v->sample,z,pitch,realism[size_t(track)].borrow,seed);
                if(!z)v->sample=nullptr;
                else{
                    setupZone3(*v,*z,pitch,pad);v->noteVelocity=velocity;
                    // A borrowed take plays at the level of the note's own zone (within ±6 dB).
                    if(z!=own&&own->level>0&&z->level>0)v->zoneGain*=std::clamp(own->level/z->level,0.5f,2.f);
                    if(pad>=0)v->duration=double(z->frames)/(sr*v->playbackRatio);
                    else if(v->sample->ringsOut)v->duration=std::min(double(V3MaxSeconds),double(z->frames)/(sr*v->playbackRatio));
                }
            }else if(v->sample){
                if(v->sample->v2Layers>0)v->zone=v->sample->v2Zone(pad>=0?pad:pitch,velocity,mix64(seed^0x5EEDu));
                else v->zone=v->sample->nearest[pad>=0?padLayer(pad,velocity,*v->sample):pitch];
                v->playbackRatio=double(v->sample->rate)/sr;
                if(pad>=0)v->duration=double(v->zone.frames)/v->sample->rate;
                else {
                    v->playbackRatio*=std::exp2(double(pitch-v->zone.pitch)/12);
                    if(v->sample->ringsOut)v->duration=std::min(8.,double(v->zone.frames)/(sr*v->playbackRatio));
                }
            }
        }
        if(!v->sample&&pad<0&&track>=0&&track<MaxTracks&&synthOn[size_t(track)].load(std::memory_order_relaxed)){
            v->synth=true;v->wave=synthWave[size_t(track)].load(std::memory_order_relaxed);
            const double cutoff=80*std::pow(200.0,double(synthCutoff[size_t(track)].load(std::memory_order_relaxed)));
            const double g=std::tan(Pi*std::min(cutoff,sr*0.45)/sr),damping=1.414-1.3*double(synthResonance[size_t(track)].load(std::memory_order_relaxed));
            v->svfA1=1/(1+g*(g+damping));v->svfA2=g*v->svfA1;v->svfA3=g*v->svfA2;
            v->sA=std::max(0.001,double(synthAttack[size_t(track)].load(std::memory_order_relaxed)));v->sD=double(synthDecay[size_t(track)].load(std::memory_order_relaxed));
            v->sS=double(synthSustain[size_t(track)].load(std::memory_order_relaxed));v->sR=std::max(0.005,double(synthRelease[size_t(track)].load(std::memory_order_relaxed)));
            v->noteEnd=duration;v->duration=duration+v->sR;
        }
        if(tracked&&feeling.hit())applyHitFeel(*v,feeling,velocity,seed);
        // 65 · A ringing string is damped at its note-off (lg_track_realism damp), as a hand stops it.
        if(tracked&&pad<0&&v->sample&&v->sample->ringsOut&&realism[size_t(track)].damp>0){
            const double damp=realism[size_t(track)].damp;
            if(duration+damp<v->duration){v->release=damp;v->noteOff=duration;v->duration=duration+damp;v->shaped=true;}
        }
        if(tracked&&pad<0)expressVoice(*v,tick,into,duration,legatoFrom);
        if(realismOn&&tracked)placeVoice(*v);
        startOutput(*v);
        if(v->v3){if(v->resident<v->z3->frames)startStream(*v);v->velocity*=v->zoneGain;}
        return v;
    }
    void midiClear(int source,bool capture=true){
        for(int channel=0;channel<16;channel++){keyBend[size_t((source*16+channel)&255)]=1.0;keyPressure[size_t((source*16+channel)&255)]=-1.f;}
        for(auto &v:voices)if(v.on&&v.sourceKey>=0&&v.sourceKey/16==source){endOutput(v);v.duration=std::min(v.duration,v.age+0.008);}
        for(int channel=0;channel<16;channel++)sustain[source*16+channel]=false;
        if(capture)performance.emit(13,-1,0,0,source);
    }
    // I54 MPE: pitch bend and pressure per input channel (= per note on an MPE controller).
    // Member channels bend ±48 semitones with MPE on; otherwise every channel bends ±2.
    std::atomic<int> mpeOn{0};
    std::array<double,256> keyBend=[]{std::array<double,256> a{};a.fill(1.0);return a;}();
    std::array<float,256> keyPressure=[]{std::array<float,256> a{};a.fill(-1.f);return a;}();
    void midiEvent(const LGMIDIEvent &e,bool capture=true){
        // 61 · A: live MIDI for a hosted track goes to its slot as it is (notes, bend, CC64, CC1).
        if(hostedOn&&e.track>=0&&e.track<MaxTracks&&grilla::hosted::owns(hosted,e.track)){grilla::hosted::midi(hosted,e.track,uint8_t(((e.status&15)<<4)|(e.channel&15)),uint8_t(e.a&127),uint8_t(e.b&127),int64_t(rendered));return;}
        const int key=e.source*16+e.channel;
        if(e.status==14){
            const int value=(((e.b&127)<<7)|(e.a&127))-8192;
            const double range=(mpeOn.load(std::memory_order_relaxed)&&e.channel!=0)?48.0:2.0;
            keyBend[size_t(key&255)]=std::exp2(double(value)/8192.0*range/12.0);return;
        }
        if(e.status==13){keyPressure[size_t(key&255)]=float(std::clamp(e.a,0,127))/127.f;return;}
        if(e.status==9&&e.instrument!=1)keyPressure[size_t(key&255)]=-1.f;
        if(e.status==9){
            if(e.instrument==1){
                constexpr int map[16]={36,38,42,46,39,37,45,47,50,49,51,54,56,75,70,82};int pad=-1;
                for(int i=0;i<16;i++)if(map[i]==e.a){pad=i;break;}
                if(pad>=0){trigger(36,e.b,e.track,pad,1,1,!capture);if(capture)performance.emit(8,e.track,float(e.b),pad);}return;
            }
            for(auto &v:voices)if(v.on&&v.sourceKey==key&&v.pitch==e.a){endOutput(v);v.duration=std::min(v.duration,v.age+0.008);}
            auto *voice=trigger(e.a,e.b,e.track,-1,e.instrument,1e9,!capture);voice->sourceKey=key;voice->keyDown=true;
            if(capture)performance.emit(10,e.track,float(e.b),e.a,key,e.instrument);
        }else if(e.status==8){
            if(e.instrument==1)return;
            for(auto &v:voices)if(v.on&&v.sourceKey==key&&v.pitch==e.a){v.keyDown=false;if(!sustain[key]){endOutput(v);releaseVoice(v);}}
            if(capture)performance.emit(11,e.track,0,e.a,key,e.instrument);
        }else if(e.status==11&&e.a==64){
            sustain[key]=e.b>=64;if(!sustain[key])for(auto &v:voices)if(v.on&&v.sourceKey==key&&!v.keyDown){endOutput(v);releaseVoice(v);}
            if(capture)performance.emit(12,-1,sustain[key]?1.f:0.f,0,key);
        }else if(e.status==11&&(e.a==120||e.a==123)){midiClear(e.source,capture);}
    }
    int roleTrack(int instrument,int fallback) const {
        if(current>=0&&slots[current].hasProjectMix){const auto &s=slots[current];for(int i=0;i<s.trackCount;i++)if(s.instruments[i]==instrument)return i;return -1;}
        return fallback;
    }
    int identityTrack(uint64_t identity)const {
        if(current>=0&&slots[current].hasProjectMix){const auto &s=slots[current];for(int i=0;i<s.trackCount;i++)if(s.trackKeys[i]==identity)return i;}
        return -1;
    }
    // 61 · A: × tempoTrim (exactly 1 unless the room trims; group A re-bases origin and elapsed when it changes).
    double ticksPerFrame() { return current<0?0:slots[current].bpm*960/(60*sr)*tempoTrim; }
    // 61 · A: the transport the hosted slots see for the sub-block that starts now (after this frame's sequencer):
    // the trimmed tempo, and not playing during a count-in or while takes prime.
    LGHostedTransport hostedTransport()const {
        LGHostedTransport t{};
        if(current<0)return t;
        const auto &s=slots[current];const double tick=position.load(std::memory_order_relaxed);
        t.bpm=s.bpm*tempoTrim;t.beat=tick/960;t.loopStartBeat=double(s.start)/960;t.loopEndBeat=double(s.end)/960;
        t.sampleTime=int64_t(rendered);t.playing=active&&counting==0&&!primeHold?1:0;t.looping=s.loop?1:0;t.changed=0;
        return t;
    }
    // 61 · A: every 64 frames, each hosted track's pitch bend (the keyboard bend; a mono track's note curve, ±2
    // semitones = the MIDI default range) and modulation (CC1); the slot sends only changes.
    void hostedControls(){
        const float semis=bendSemitones.load(std::memory_order_relaxed),modulation=bendModulation.load(std::memory_order_relaxed);
        const int bent=semis!=0||modulation!=0?identityTrack(bendIdentity.load(std::memory_order_relaxed)):-1;
        for(int t=0;t<MaxTracks;t++){
            if(!grilla::hosted::owns(hosted,t))continue;
            double semitones=t==bent?double(semis):0.0;
            const auto &c=hostedCurves[size_t(t)];
            if(c.tick>=0&&expressions[size_t(t)].mono)if(const auto *curve=findCurve(t,c.tick,c.pitch);curve&&curve->count>0){
                const auto *p=curveBlock->slots[size_t(curveCurrent)].points.data()+curve->first;
                const double seconds=double(rendered-c.frame)/sr+c.into;int i=0;
                while(i+1<curve->count&&double(p[i+1].seconds)<=seconds)i++;
                double cents=p[i].cents;
                if(i+1<curve->count&&seconds>double(p[i].seconds))cents+=(p[i+1].cents-p[i].cents)*(seconds-double(p[i].seconds))/std::max(1e-9,double(p[i+1].seconds-p[i].seconds));
                semitones+=cents/100;
            }
            const int bend=8192+int(std::lround(std::clamp(semitones/2,-1.0,1.0)*8191));
            grilla::hosted::control(hosted,t,bend,t==bent?int(std::lround(double(modulation)*127)):0,int64_t(rendered));
        }
    }
    void resetCursor(double tick){cursor=0;cycle=0;origin=tick;elapsed=0;previous=tick-1;lastBeat=-1;silence();
        if(current<0) return;
        auto&s=slots[current];
        while(cursor<s.count&&s.notes[cursor].tick<tick){auto&n=s.notes[cursor];if(active&&n.pad<0&&n.tick+n.duration>tick)trigger(n.pitch,n.velocity,n.track,-1,n.instrument,(std::min(n.tick+n.duration,s.end)-tick)/960*60/s.bpm,true,n.tick,(tick-n.tick)/960*60/s.bpm);cursor++;}
    }
    bool performAction(PerformanceControl control){
        if(current<0){return false;}auto &s=slots[current];
        if(control.kind==1){s.start=control.a;s.end=control.b;s.loop=true;resetCursor(s.start);position.store(s.start);return true;}
        if(control.kind==2){double tick=origin+elapsed*ticksPerFrame()-cycle*(s.end-s.start);double target=s.start+std::fmod(std::fmod(tick-s.start+control.value*960,s.end-s.start)+(s.end-s.start),s.end-s.start);resetCursor(target);position.store(target);return true;}
        if(control.kind==3){if(control.value==0){bool was=fx.repeating();fx.releaseRepeat();return was;}return fx.beginRepeat(int(control.value),s.bpm);}
        return false;
    }
    std::array<EQChannel,10> eqChannels{};
    void applyEQ(const EQDesk& desk,bool reset=false){
        const int frames=std::max(1,int(sr*0.008));
        for(int i=0;i<10;i++)eqChannels[i].set(desk[std::min(i,Master)],frames,reset);
        for(int i=0;i<MaxTracks;i++)sideEQ[size_t(i)].set(desk[i],frames,reset);
    }
    void adoptMix(){
        int chosen=-1;uint64_t best=mixSelection;const int musical=current<0?-1:slots[current].revision.load(std::memory_order_relaxed);
        for(int i=0;i<3;i++)if(mixSlots[i].state.load(std::memory_order_acquire)==2){
            // Claim before reading the non-atomic payload; a producer may replace
            // a ready slot. Future transactions remain ready for music adoption.
            int ready=2;if(!mixSlots[i].state.compare_exchange_strong(ready,3,std::memory_order_acq_rel))continue;
            const auto revision=mixSlots[i].revision.load(std::memory_order_relaxed);const int target=mixSlots[i].musicRevision;
            if(target>=0&&target<musical){mixSlots[i].state.store(0,std::memory_order_release);continue;}
            if(target>=0&&target!=musical){mixSlots[i].state.store(2,std::memory_order_release);continue;}
            if(revision<=mixSelection){mixSlots[i].state.store(0,std::memory_order_release);continue;}
            if(revision>best){if(chosen>=0)mixSlots[chosen].state.store(0,std::memory_order_release);best=revision;chosen=i;}
            else mixSlots[i].state.store(0,std::memory_order_release);
        }
        if(chosen<0){return;}auto &slot=mixSlots[chosen];
        const auto revision=slot.revision.load(std::memory_order_relaxed);
        if(revision>mixSelection){applyEQ(slot.eq);for(int t=0;t<Buses;t++){gains[t].store(slot.gain[t]);pans[t].store(slot.pan[t]);}filterTarget.store(slot.filter);delayTarget.store(slot.delay);mixSelection=revision;mixApplied=std::max(mixApplied,revision);mixPublished.store(mixApplied,std::memory_order_release);}
        slot.state.store(0,std::memory_order_release);
    }
    // 65 · A snapshot newer than the playing one waits for adoption (adopt's own choice, without claiming it).
    bool snapshotWaiting()const{
        const int best=applied.load(std::memory_order_relaxed);
        for(int i=0;i<3;i++)if(i!=current&&slots[i].state.load(std::memory_order_acquire)==2&&slots[i].revision.load()>=best)return true;
        return false;
    }
    void adopt(bool force,double tick){
        int chosen=-1,best=applied.load(std::memory_order_relaxed);
        for(int i=0;i<3;i++)if(slots[i].state.load(std::memory_order_acquire)==2){int rev=slots[i].revision.load();if(rev>=best){best=rev;chosen=i;}}
        if(chosen<0)return;
        // Match note scheduling's nearest-sample boundary rule. At 44.1 kHz the
        // exact bar can be represented as 3839.9999999999995; truncating that
        // value otherwise defers a project by one sample.
        const double halfSample=0.5*ticksPerFrame();
        if(!force && current>=0 && int((tick+halfSample)/3840)==int((std::max(0.0,previous)+halfSample)/3840))return;
        int ready=2;if(!slots[chosen].state.compare_exchange_strong(ready,3,std::memory_order_acq_rel))return;
        // A control producer may have replaced this ready slot after the scan.
        // Recheck the claimed generation before releasing the current project.
        if(slots[chosen].revision.load(std::memory_order_relaxed)<applied.load(std::memory_order_relaxed)){slots[chosen].state.store(0,std::memory_order_release);return;}
        if(current>=0){
            auto &previousSlot=slots[current];const auto &nextSlot=slots[chosen];
            // Voices borrow their PCM from the current claimed snapshot. Stop
            // changed routes before a control thread can reclaim that slot.
            // Identical routes keep ringing and remain owned by the next slot.
            if(previousSlot.sampleInstruments!=nextSlot.sampleInstruments||previousSlot.samplePads!=nextSlot.samplePads){
                for(auto &voice:voices)if(voice.on&&previousSlot.sampleAt(voice.track,voice.pad)!=nextSlot.sampleAt(voice.track,voice.pad)){
                    retire(voice);endOutput(voice);voice.on=false;voice.sample=nullptr;
                }
            }
            previousSlot.state.store(0,std::memory_order_release);
        }
        // A future project's control can predate the last old-project control.
        // Its ordering floor is local to this music generation, while the
        // public publication high-water mark remains monotonic.
        current=chosen;auto&s=slots[current];mixSelection=0;
        // 61 · A: the slots follow their tracks into the new snapshot before its notes are triggered.
        if(hostedOn)grilla::hosted::remap(hosted,hostedKeys(),hostedKeyCount());
        if(!s.hasProjectMix)applyEQ(s.eq);
        if(s.hasProjectMix){
            const bool changed=s.layoutToken!=trackLayoutToken||s.trackCount!=trackLayoutCount||s.trackKeys!=trackLayoutKeys;
            if(changed){
                const bool fade=active;const float oldLeft=lastLeft,oldRight=lastRight;
                // A held MIDI note belongs to its old track index. Clear it and
                // sustain rather than silently moving it onto a different track.
                silence(true);
                if(fx.repeating())performance.emit(3,-1,0);
                fx.resetTrackHistory();performance.repeatTicks.store(0);
                if(fade){layoutFadeLeft=oldLeft;layoutFadeRight=oldRight;layoutFadeTotal=std::max(1,int(std::ceil(sr*0.003)));layoutFadeRemaining=layoutFadeTotal;}
            }
            applyEQ(s.eq,changed);
            for(int t=0;t<Buses;t++){gains[t].store(s.gain[t]);pans[t].store(s.pan[t]);if(changed){smooth[t]=s.gain[t];smoothPan[t]=s.pan[t];}}
            for(int t=0;t<MaxTracks;t++)presets[t].store(s.preset[t],std::memory_order_relaxed);
            filterTarget.store(s.filter);delayTarget.store(s.delay);mixSelection=s.mixSequence;mixApplied=std::max(mixApplied,s.mixSequence);mixPublished.store(mixApplied,std::memory_order_release);
            adoptMix();
            if(renderHub){
                renderHub->adoptLayout(trackLayoutKeys.data(),trackLayoutCount,s.trackKeys.data(),s.instruments.data(),s.midiChannels.data(),s.trackCount,[&](int source){midiClear(source);});
                const auto next=renderHub->outputConfiguration();
                if((next>>32)!=(outputState>>32)){renderHub->resetOutputRefs();for(auto &voice:voices)voice.outputChannel=-1;}
                outputState=next;
            }
            trackLayoutToken=s.layoutToken;trackLayoutKeys=s.trackKeys;trackLayoutCount=s.trackCount;
        }
        adoptCurves();   // 59 · the note curves staged for this music revision
        resetCursor(tick>=s.start && tick<s.end ? tick : s.start);
        applied.store(s.revision.load(std::memory_order_relaxed),std::memory_order_release);
    }
};
// 59 · One frame of an LGS3 zone (mono, or the mean of L and R): the resident PCM, then the ring.
static inline float frame3(const Voice &v,int i){
    const size_t width=v.stereo?2:1;
    const int16_t *p=i<v.resident?v.sample->pcm.data()+size_t(v.zone.offset+i)*width:v.ring+size_t(uint32_t(i-v.resident)&v.ringMask)*width;
    return v.stereo?(float(p[0])+float(p[1]))*0.5f:float(p[0]);
}
// 65 · The side (L−R)/2 of a frame of a stereo LGS3 zone.
static inline float side3(const Voice &v,int i){
    const int16_t *p=i<v.resident?v.sample->pcm.data()+size_t(v.zone.offset+i)*2:v.ring+size_t(uint32_t(i-v.resident)&v.ringMask)*2;
    return (float(p[0])-float(p[1]))*0.5f;
}
// The LGS3 read: the LGS2 path (linear, the same 256-frame loop crossfade, bit-identical for a
// mono bank without tune, gain or flags), 4-point Hermite with LG_V3_HERMITE, and a streamed zone
// read from its ring once the resident head is played. A missing frame marks an underrun.
static float sampleFrameV3(LGKernel &k,Voice &voice,double bend){
    if(voice.glideFrames>0){voice.playbackRatio*=voice.glideStep;voice.glideFrames--;}
    const auto &zone=voice.zone;
    constexpr int crossfade=256;
    auto &cursor=voice.sampleCursor;
    if(cursor>=zone.frames){
        if(zone.loopStart<=0)return 0;
        const int begin=zone.loopStart+crossfade;
        cursor=begin+std::fmod(cursor-zone.frames,zone.frames-begin);
    }
    const int index=int(cursor),last=zone.frames-1;
    if(voice.resident<zone.frames){
        const int need=std::min(last,index+(voice.hermite?2:1));
        if(need>=voice.resident&&!k.streamReady(voice,need)){voice.underrun=true;return 0;}
    }
    const auto read=[&](double position){
        const int i=int(position);const float t=float(position-i);
        if(!voice.hermite){const float a=frame3(voice,i),b=frame3(voice,std::min(last,i+1));return (a+(b-a)*t)/32768.f;}
        const float xm=frame3(voice,std::max(0,i-1)),x0=frame3(voice,i),x1=frame3(voice,std::min(last,i+1)),x2=frame3(voice,std::min(last,i+2));
        const float c1=0.5f*(x1-xm),c2=xm-2.5f*x0+2*x1-0.5f*x2,c3=0.5f*(x2-xm)+1.5f*(x0-x1);
        return (((c3*t+c2)*t+c1)*t+x0)/32768.f;
    };
    float value=read(cursor);
    if(zone.loopStart>0&&cursor>=zone.frames-crossfade){
        const double offset=cursor-(zone.frames-crossfade);
        const float weight=float(offset/crossfade);
        value=value*(1-weight)+read(zone.loopStart+offset)*weight;
    }
    // 65 · The recorded side, read the same way (lg_track_realism width).
    if(voice.sideWidth>0){
        const auto readSide=[&](double position){
            const int i=int(position);const float t=float(position-i);
            if(!voice.hermite){const float a=side3(voice,i),b=side3(voice,std::min(last,i+1));return (a+(b-a)*t)/32768.f;}
            const float xm=side3(voice,std::max(0,i-1)),x0=side3(voice,i),x1=side3(voice,std::min(last,i+1)),x2=side3(voice,std::min(last,i+2));
            const float c1=0.5f*(x1-xm),c2=xm-2.5f*x0+2*x1-0.5f*x2,c3=0.5f*(x2-xm)+1.5f*(x0-x1);
            return (((c3*t+c2)*t+c1)*t+x0)/32768.f;
        };
        float side=readSide(cursor);
        if(zone.loopStart>0&&cursor>=zone.frames-crossfade){
            const double offset=cursor-(zone.frames-crossfade);
            const float weight=float(offset/crossfade);
            side=side*(1-weight)+readSide(zone.loopStart+offset)*weight;
        }
        voice.side=side*voice.sideWidth;
    }
    cursor+=voice.playbackRatio*bend;
    return value;
}
static bool validNotes(LGKernel*k,const LGNote*notes,int count,double bpm,int start,int end){
    if(!k||(count>0&&!notes)||count<0||count>MaxNotes||!std::isfinite(bpm)||bpm<40||bpm>240||start<0||end<=start||end>SongTickLimit)return false;
    for(int n=0;n<count;n++)if(notes[n].tick<0||notes[n].duration<=0||notes[n].duration>SongTickLimit||notes[n].tick>SongTickLimit-notes[n].duration||notes[n].pitch<0||notes[n].pitch>127||notes[n].track<0||notes[n].track>=MaxTracks||notes[n].pad < -1||notes[n].pad>15||notes[n].instrument<0||notes[n].instrument>3||notes[n].velocity<1||notes[n].velocity>127)return false;
    return true;
}
static bool validMix(LGKernel*k,const LGTrackMix*tracks,int count,float masterDB,float filter,float delay){
    if(!k||count<0||count>MaxTracks||(count>0&&!tracks)||!std::isfinite(masterDB)||masterDB< -61||masterDB>6||!std::isfinite(filter)||filter< -1||filter>1||!std::isfinite(delay)||delay<0||delay>0.5)return false;
    for(int i=0;i<count;i++)if(!std::isfinite(tracks[i].gainDB)||tracks[i].gainDB< -61||tracks[i].gainDB>6||!std::isfinite(tracks[i].pan)||tracks[i].pan< -1||tracks[i].pan>1||tracks[i].audible<0||tracks[i].audible>1)return false;
    return true;
}
static float mixGain(float db,int audible=1){return audible&&db> -61?std::pow(10.f,std::clamp(db,-60.f,6.f)/20):0;}
static int submitSnapshot(LGKernel*k,const LGNote*notes,int count,double bpm,int start,int end,int loop,int rev,uint64_t layoutToken,const LGProjectTrack*tracks,int trackCount,float masterDB,float filter,float delay,bool project,LGSampleBank *const *instruments=nullptr,LGSampleBank *const *pads=nullptr,const LGEQBand *eq=nullptr){
    if(!validNotes(k,notes,count,bpm,start,end)||(project&&(loop<0||loop>1)))return 0;
    if(project){
        if(rev<0||rev<k->applied.load(std::memory_order_acquire)||layoutToken==0||trackCount<0||trackCount>MaxTracks||(trackCount>0&&!tracks)||!validMix(k,nullptr,0,masterDB,filter,delay))return 0;
        for(int i=0;i<trackCount;i++){
            const auto &track=tracks[i];if(!validMix(k,&track.mix,1,masterDB,filter,delay)||track.presetVersion<1||track.presetVersion>4||track.instrument<0||track.instrument>3||track.midiChannel<0||track.midiChannel>15||track.identity==0)return 0;
            for(int j=0;j<i;j++)if(tracks[j].identity==track.identity)return 0;
        }
        for(int n=0;n<count;n++)if(notes[n].track>=trackCount)return 0;
    }
    EQDesk desk{}; if(!eqPrepare(eq,k->sr,desk))return 0;
    // 59 · An LGS3 bank plays only once sealed (lg_sample_seal); older banks are born sealed.
    for(int i=0;instruments&&i<MaxTracks;i++)if(instruments[i]&&!instruments[i]->sealed)return 0;
    for(int i=0;pads&&i<16;i++)if(pads[i]&&!pads[i]->sealed)return 0;
    for(auto&s:k->slots){int expected=0;if(!s.state.compare_exchange_strong(expected,1)){expected=2;if(!s.state.compare_exchange_strong(expected,1))continue;}
        if(count>0){std::copy(notes,notes+count,s.notes.begin());}s.count=count;s.bpm=bpm;s.start=start;s.end=end;s.loop=loop;s.hasProjectMix=project;s.eq=desk;
        replaceBanks(s.sampleInstruments,instruments);replaceBanks(s.samplePads,pads);
        if(project){
            s.gain.fill(0);s.pan.fill(0);s.preset.fill(1);s.trackKeys.fill(0);s.instruments.fill(0);s.midiChannels.fill(0);s.trackCount=trackCount;
            for(int t=0;t<trackCount;t++){s.gain[t]=mixGain(tracks[t].mix.gainDB,tracks[t].mix.audible);s.pan[t]=tracks[t].mix.pan;s.preset[t]=tracks[t].presetVersion;s.trackKeys[t]=tracks[t].identity;s.instruments[t]=tracks[t].instrument;s.midiChannels[t]=tracks[t].midiChannel;}
            s.gain[Master]=mixGain(masterDB);s.filter=filter;s.delay=delay;s.layoutToken=layoutToken;s.mixSequence=k->mixSerial.fetch_add(1)+1;
        }
        std::sort(s.notes.begin(),s.notes.begin()+count,[](auto&a,auto&b){return a.tick<b.tick;});
        s.revision.store(rev);s.state.store(2,std::memory_order_release);return 1;
    }return 0;
}
static int publishMix(LGKernel*k,const LGTrackMix*tracks,int count,float masterDB,float filter,float delay,int musicRevision,const LGEQBand *eq=nullptr){
    if(!validMix(k,tracks,count,masterDB,filter,delay))return 0;
    EQDesk desk{}; if(!eqPrepare(eq,k->sr,desk))return 0;
    // Keep a pending generation's controls when a current-generation update
    // arrives: use empty storage before replacing an unconsumed transaction.
    for(int pass=0;pass<3;pass++)for(auto &slot:k->mixSlots){
        // The serialized producer is the only payload writer, so inspecting
        // the target here is safe; rendering only changes ownership flags.
        if(pass==1&&slot.musicRevision!=musicRevision)continue;
        int expected=pass==0?0:2;if(!slot.state.compare_exchange_strong(expected,1))continue;
        slot.eq=desk;slot.gain.fill(0);slot.pan.fill(0);
        for(int i=0;i<count;i++){slot.gain[i]=mixGain(tracks[i].gainDB,tracks[i].audible);slot.pan[i]=tracks[i].pan;}
        slot.gain[Master]=mixGain(masterDB);slot.filter=filter;slot.delay=delay;slot.musicRevision=musicRevision;
        slot.revision.store(k->mixSerial.fetch_add(1)+1);slot.state.store(2,std::memory_order_release);return 1;
    }return 0;
}
extern "C" {
double lg_eq_response(const LGEQBand* b,double rate,double frequency){
    if(!b||!(rate>=8000)||frequency<=0)return 0;
    const auto z=std::polar(1.0,-2*Pi*frequency/rate);double db=0;
    for(int i=0;i<4;i++){
        const auto c=eqDesign(b[i],rate);
        db+=20*std::log10(std::max(1e-10,std::abs((c.b0+c.b1*z+c.b2*z*z)/(1.+c.a1*z+c.a2*z*z))));
    }
    return db;
}
int lg_submit_project_eq(LGKernel*k,const LGNote*n,int count,double bpm,int start,int end,int loop,int rev,uint64_t token,const LGProjectTrack*t,int tc,float master,float filter,float delay,LGSampleBank *const *in,LGSampleBank *const *pads,const LGEQBand* eq){
    return submitSnapshot(k,n,count,bpm,start,end,loop,rev,token,t,tc,master,filter,delay,true,in,pads,eq);
}
int lg_submit_samples_eq(LGKernel*k,const LGNote*n,int count,double bpm,int start,int end,int loop,int rev,LGSampleBank *const *in,LGSampleBank *const *pads,const LGEQBand* eq){
    return submitSnapshot(k,n,count,bpm,start,end,loop,rev,0,nullptr,0,0,0,0,false,in,pads,eq);
}
int lg_mix_revision_eq(LGKernel*k,const LGTrackMix*t,int count,float master,float filter,float delay,int rev,const LGEQBand* eq){
    return rev<0?0:publishMix(k,t,count,master,filter,delay,rev,eq);
}
LGSampleBank *lg_sample_create(int32_t rate,const LGSampleZone *zones,int32_t count,const int16_t *pcm,int32_t frames){
    return lg_sample_create_with_release(rate,zones,count,pcm,frames,0);
}
LGSampleBank *lg_sample_create_with_release(int32_t rate,const LGSampleZone *zones,int32_t count,const int16_t *pcm,int32_t frames,int32_t ringsOut){
    if(rate<8000||rate>48000||count<1||count>128||frames<32||frames>3999000||!zones||!pcm)return nullptr;
    int previous=-1;
    for(int i=0;i<count;i++){
        const auto &zone=zones[i];
        if((ringsOut && zone.loopStart!=0)||zone.pitch<=previous||zone.pitch>127||zone.offset<0||zone.frames<32||zone.frames>rate*8||
           zone.frames>frames||zone.offset>frames-zone.frames||zone.loopStart<0||
           (zone.loopStart&&(zone.frames<1025||zone.loopStart>zone.frames-1024)))return nullptr;
        previous=zone.pitch;
    }
    try{
        auto pcmCopy=std::vector<int16_t>(pcm,pcm+frames);
        auto *bank=new LGSampleBank;
        bank->rate=rate;bank->ringsOut=ringsOut!=0;bank->pcm=std::move(pcmCopy);
        int nearest=0;
        for(int pitch=0;pitch<128;pitch++){
            while(nearest+1<count&&std::abs(zones[nearest+1].pitch-pitch)<std::abs(zones[nearest].pitch-pitch))nearest++;
            bank->nearest[pitch]=zones[nearest];
        }
        return bank;
    }catch(...){return nullptr;}
}
LGSampleBank *lg_sample_create_layers(int32_t rate,const LGSampleZone *zones,int32_t count,const int16_t *pcm,int32_t frames,int32_t mode){
    if(count<2||count>4||(mode!=0&&mode!=1)||!zones)return nullptr;
    for(int i=0;i<count;i++)if(zones[i].pitch!=i||zones[i].loopStart!=0)return nullptr;
    auto *bank=lg_sample_create_with_release(rate,zones,count,pcm,frames,0);
    if(bank){bank->layers=count;bank->layerMode=mode;}
    return bank;
}
void lg_sample_release(LGSampleBank *bank){if(bank&&bank->references.fetch_sub(1,std::memory_order_acq_rel)==1)delete bank;}
LGKernel*lg_create(double sr){
    if(!std::isfinite(sr)||sr<8000||sr>192000)return nullptr;
    // Swift callers treat a null result as a recoverable preparation failure.
    // Catch the whole constructor: nothrow new alone does not cover allocations
    // made by the DSP's vector members during construction.
    LGKernel *k=nullptr;
    try{k=new LGKernel(sr);}catch(...){return nullptr;}
    // 61 · A, M: their stages. The hosted slots and the master stage are part of every kernel: if either cannot be
    // allocated the kernel is not made either (null, fully unwound), as for every other allocation of lg_create.
    k->hosted=grilla::hosted::create(sr);
    if(!k->hosted){delete k;return nullptr;}
    k->master2=grilla::master2::create(sr);
    if(!k->master2){grilla::hosted::destroy(k->hosted);delete k;return nullptr;}
    return k;
}
void lg_destroy(LGKernel*k){if(k){grilla::hosted::destroy(k->hosted);grilla::master2::destroy(k->master2);}delete k;}
int lg_submit(LGKernel*k,const LGNote*notes,int count,double bpm,int start,int end,int loop,int rev){
    return submitSnapshot(k,notes,count,bpm,start,end,loop,rev,0,nullptr,0,0,0,0,false);
}
int lg_submit_project(LGKernel*k,const LGNote*notes,int count,double bpm,int start,int end,int loop,int rev,uint64_t layoutToken,const LGProjectTrack*tracks,int trackCount,float masterDB,float filter,float delay){return submitSnapshot(k,notes,count,bpm,start,end,loop,rev,layoutToken,tracks,trackCount,masterDB,filter,delay,true);}
int lg_submit_project_samples(LGKernel*k,const LGNote*notes,int count,double bpm,int start,int end,int loop,int rev,uint64_t layoutToken,const LGProjectTrack*tracks,int trackCount,float masterDB,float filter,float delay,LGSampleBank *const *instruments,LGSampleBank *const *pads){return submitSnapshot(k,notes,count,bpm,start,end,loop,rev,layoutToken,tracks,trackCount,masterDB,filter,delay,true,instruments,pads);}
int lg_submit_samples(LGKernel*k,const LGNote*notes,int count,double bpm,int start,int end,int loop,int rev,LGSampleBank *const *instruments,LGSampleBank *const *pads){return submitSnapshot(k,notes,count,bpm,start,end,loop,rev,0,nullptr,0,0,0,0,false,instruments,pads);}
int lg_snapshot_generations(LGKernel*k,int32_t*revisions,int capacity){
    if(!k||!revisions||capacity<1)return 0;
    int count=0;
    // The serialized producer cannot replace slot payloads during this call.
    // Adoption changes ownership flags, but never these atomic revision IDs.
    // Include free slots too: a handover during the read cannot hide a layout.
    for(const auto &slot:k->slots){const int revision=slot.revision.load(std::memory_order_acquire);if(revision<0)continue;bool seen=false;for(int i=0;i<count;i++)if(revisions[i]==revision)seen=true;if(!seen&&count<capacity)revisions[count++]=revision;}
    return count;
}
void lg_countin(LGKernel*k,int frames){k->countRequest.store(frames);}
int lg_countremaining(LGKernel*k){return k->countRemaining.load();}
void lg_play(LGKernel*k,int play){k->command.store(play?1:-1,std::memory_order_release);}
void lg_restart(LGKernel*k){k->command.store(2,std::memory_order_release);}
void lg_seek(LGKernel*k,int tick){if(tick>=0)k->seek.store(std::min(SongTickLimit,tick));}
static int enqueue(LGKernel*k,Input value){unsigned w=k->write.load(std::memory_order_relaxed),r=k->read.load(std::memory_order_acquire);if(w-r>=256){k->overflow.fetch_add(1);return 0;}k->input[w%256]=value;k->write.store(w+1,std::memory_order_release);return 1;}
int lg_arp(LGKernel*k,uint64_t identity,const int32_t*pitches,int count,int step,int mode,int octaves,int velocity){
    if(!k||count<0||count>16||(count>0&&(!pitches||identity==0))||mode<0||mode>5||octaves<1||octaves>3)return 0;
    if(count>0&&step!=120&&step!=160&&step!=240&&step!=320&&step!=480&&step!=960)return 0;
    for(int i=0;i<count;i++)if(pitches[i]<0||pitches[i]>127)return 0;
    if(count==0){k->arpCount.store(0,std::memory_order_release);return 1;}
    const bool starting=k->arpCount.load(std::memory_order_acquire)==0;
    for(int i=0;i<count;i++)k->arpPitches[size_t(i)].store(pitches[i],std::memory_order_relaxed);
    k->arpStep.store(step,std::memory_order_relaxed);k->arpMode.store(mode,std::memory_order_relaxed);k->arpOctaves.store(octaves,std::memory_order_relaxed);
    k->arpVelocity.store(std::clamp(velocity,1,127),std::memory_order_relaxed);k->arpIdentity.store(identity,std::memory_order_relaxed);
    if(starting)k->arpSerial.fetch_add(1,std::memory_order_acq_rel);
    k->arpCount.store(count,std::memory_order_release);return 1;
}
int lg_arp_gate(LGKernel*k,float gate){
    if(!k||!std::isfinite(gate)||gate<0.1f||gate>1.0f)return 0;
    k->arpGate.store(gate,std::memory_order_relaxed);return 1;
}
int lg_arp_pattern(LGKernel*k,const int32_t*steps,int count){
    if(!k||count<0||count>16||(count>0&&!steps))return 0;
    for(int i=0;i<count;i++){const int v=steps[i];if(v!=-1&&(v<0||(v&15)>15||(v>>4)>2))return 0;}
    k->arpPatternLength.store(0,std::memory_order_release);
    for(int i=0;i<count;i++)k->arpPattern[size_t(i)].store(steps[i],std::memory_order_relaxed);
    k->arpPatternLength.store(count,std::memory_order_release);return 1;
}
void lg_pitch_bend(LGKernel*k,uint64_t identity,float semitones,float modulation){
    if(!k||!std::isfinite(semitones)||!std::isfinite(modulation))return;
    k->bendIdentity.store(identity,std::memory_order_relaxed);
    k->bendSemitones.store(std::clamp(semitones,-12.f,12.f),std::memory_order_relaxed);
    k->bendModulation.store(std::clamp(modulation,0.f,1.f),std::memory_order_relaxed);
}
int lg_filter_automation(LGKernel*k,const LGFilterRamp*ramps,int count){
    if(!k||count<0||count>32||(count>0&&!ramps))return 0;
    int previous=-1;
    for(int i=0;i<count;i++){const auto &r=ramps[i];if(r.start<0||r.end<=r.start||r.start<previous||!std::isfinite(r.from)||!std::isfinite(r.to)||r.from< -1||r.from>1||r.to< -1||r.to>1)return 0;previous=r.end;}
    k->rampCount.store(0,std::memory_order_release);
    for(int i=0;i<count;i++){k->rampStart[size_t(i)].store(ramps[i].start,std::memory_order_relaxed);k->rampEnd[size_t(i)].store(ramps[i].end,std::memory_order_relaxed);k->rampFrom[size_t(i)].store(ramps[i].from,std::memory_order_relaxed);k->rampTo[size_t(i)].store(ramps[i].to,std::memory_order_relaxed);}
    k->rampCount.store(count,std::memory_order_release);return 1;
}
int lg_track_automation(LGKernel*k,int track,int parameter,const LGAutomationPoint*points,int count){
    if(!k||track<0||track>=MaxTracks||(parameter!=0&&parameter!=1)||count<0||count>LGKernel::AutomationPoints||(count>0&&!points))return 0;
    int previous=-1;
    for(int i=0;i<count;i++){
        const auto &p=points[i];
        if(p.tick<0||p.tick>SongTickLimit||p.tick<=previous||!std::isfinite(p.value))return 0;
        if(parameter==0?(p.value< -60||p.value>6):(p.value< -1||p.value>1))return 0;
        previous=p.tick;
    }
    auto &lane=k->lanes[size_t(track*2+parameter)];
    lane.count.store(0,std::memory_order_release);
    for(int i=0;i<count;i++){lane.tick[size_t(i)].store(points[i].tick,std::memory_order_relaxed);lane.value[size_t(i)].store(points[i].value,std::memory_order_relaxed);}
    lane.count.store(count,std::memory_order_release);
    const int bit=1<<(track*2+parameter);
    if(count>0)k->laneMask.fetch_or(bit,std::memory_order_acq_rel);else k->laneMask.fetch_and(~bit,std::memory_order_acq_rel);
    return 1;
}
int lg_voice_treat(float*samples,int frames,int rate,int preset){
    if(!samples||frames<=0||frames>48000*60||rate<8000||rate>192000)return 0;
    return grilla::voiceTreat(samples,frames,double(rate),preset)?1:0;
}
int lg_voice_compress(float*samples,int frames,int rate,float thresholdDB,float ratio,float attackMs,float releaseMs,float makeupDB){
    if(!samples||frames<=0||rate<8000||!(ratio>=1)||!(attackMs>0)||!(releaseMs>0)||!std::isfinite(thresholdDB)||!std::isfinite(makeupDB))return 0;
    grilla::voiceCompress(samples,frames,double(rate),thresholdDB,ratio,attackMs,releaseMs,makeupDB);return 1;
}
int lg_voice_deess(float*samples,int frames,int rate,float frequency,float thresholdDB,float maxReductionDB){
    if(!samples||frames<=0||rate<8000||!(frequency>1000)||frequency>rate*0.4f||!(maxReductionDB>=0)||!std::isfinite(thresholdDB))return 0;
    grilla::voiceDeess(samples,frames,double(rate),frequency,thresholdDB,maxReductionDB);return 1;
}
int lg_space(LGKernel*k,int space){
    if(!k||space<0||space>4)return 0;
    if(space==0){k->space.store(nullptr,std::memory_order_release);return 1;}
    auto &slot=k->spaces[size_t(space-1)];
    if(!slot){try{slot=std::make_unique<grilla::SpaceReverb>(grilla::Space(space),k->sr);}catch(...){return 0;}}
    k->space.store(slot.get(),std::memory_order_release);return 1;
}
void lg_mpe(LGKernel*k,int enabled){if(k)k->mpeOn.store(enabled?1:0,std::memory_order_relaxed);}
int lg_glide(LGKernel*k,int track,float seconds){
    if(!k||track<0||track>=MaxTracks||!std::isfinite(seconds)||seconds<0||seconds>0.5f)return 0;
    k->glideTime[size_t(track)].store(seconds,std::memory_order_relaxed);return 1;
}
int lg_synth(LGKernel*k,int track,const LGSynthPatch*p){
    if(!k||track<0||track>=MaxTracks)return 0;
    if(!p){k->synthOn[size_t(track)].store(0,std::memory_order_relaxed);return 1;}
    const float values[]={p->cutoff,p->resonance,p->attack,p->decay,p->sustain,p->release};
    for(float v:values)if(!std::isfinite(v))return 0;
    if(p->wave<0||p->wave>2||p->cutoff<0||p->cutoff>1||p->resonance<0||p->resonance>0.9f||p->attack<0||p->attack>4||p->decay<0||p->decay>6||p->sustain<0||p->sustain>1||p->release<0||p->release>8)return 0;
    const size_t t=size_t(track);
    k->synthWave[t].store(p->wave,std::memory_order_relaxed);k->synthCutoff[t].store(p->cutoff,std::memory_order_relaxed);k->synthResonance[t].store(p->resonance,std::memory_order_relaxed);
    k->synthAttack[t].store(p->attack,std::memory_order_relaxed);k->synthDecay[t].store(p->decay,std::memory_order_relaxed);k->synthSustain[t].store(p->sustain,std::memory_order_relaxed);k->synthRelease[t].store(p->release,std::memory_order_relaxed);
    k->synthOn[t].store(1,std::memory_order_release);return 1;
}
void lg_midi_clock_out(LGKernel*k,int enabled){if(k)k->clockOut.store(enabled?1:0,std::memory_order_relaxed);}
int lg_pad_repeat(LGKernel*k,int pad,int step,int velocity){
    if(!k||pad< -1||pad>15)return 0;
    if(pad<0){k->repeatPad.store(-1,std::memory_order_release);return 1;}
    if(step!=120&&step!=160&&step!=240&&step!=320&&step!=480)return 0;
    k->repeatStep.store(step,std::memory_order_relaxed);k->repeatVelocity.store(std::clamp(velocity,1,127),std::memory_order_relaxed);
    k->repeatSerial.fetch_add(1,std::memory_order_acq_rel);k->repeatPad.store(pad,std::memory_order_release);return 1;
}
int lg_pad(LGKernel*k,int pad,int velocity){if(pad<0||pad>15)return 0;return enqueue(k,{pad,std::clamp(velocity,1,127),1,1,false});}
void lg_note_preview(LGKernel*k,int pitch,int track,int instrument){if(pitch>=0&&pitch<=127&&track>=0&&track<MaxTracks&&instrument>=0&&instrument<=3)enqueue(k,{pitch,95,track,instrument,true});}
int lg_note_preview_track(LGKernel*k,int pitch,uint64_t identity){return k&&pitch>=0&&pitch<=127&&identity!=0?enqueue(k,{pitch,95,-1,0,true,identity}):0;}
void lg_preview(LGKernel*k,int pitch){if(pitch>=0&&pitch<=127)enqueue(k,{pitch,95,-1,0,true});}
void lg_mix(LGKernel*k,int t,float db,float pan,int audible){if(t<0||t>=MaxTracks||!std::isfinite(db)||!std::isfinite(pan))return;k->gains[t].store(audible&&db> -61?std::pow(10.f,std::clamp(db,-60.f,6.f)/20):0);k->pans[t].store(std::clamp(pan,-1.f,1.f));}
int lg_mix_snapshot(LGKernel*k,const LGTrackMix*tracks,int count,float masterDB,float filter,float delay){
    return publishMix(k,tracks,count,masterDB,filter,delay,-1);
}
int lg_mix_snapshot_for_revision(LGKernel*k,const LGTrackMix*tracks,int count,float masterDB,float filter,float delay,int revision){return revision<0?0:publishMix(k,tracks,count,masterDB,filter,delay,revision);}
uint64_t lg_mix_revision(LGKernel*k){return k->mixPublished.load(std::memory_order_acquire);}
int lg_preset_version(LGKernel*k,int track,int version){if(!k||track<0||track>=MaxTracks||version<1||version>4)return 0;k->presets[track].store(version,std::memory_order_release);return 1;}
void lg_master(LGKernel*k,float db){if(std::isfinite(db))k->gains[Master].store(db> -61?std::pow(10.f,std::clamp(db,-60.f,6.f)/20):0);}
void lg_effects(LGKernel*k,float filter,float delay){if(std::isfinite(filter)&&std::isfinite(delay)){k->filterTarget.store(std::clamp(filter,-1.f,1.f));k->delayTarget.store(std::clamp(delay,0.f,0.5f));}}
int lg_perform_begin(LGKernel*k,int token,int epoch,int recording,uint64_t limit){
    // The app rounds the limit to a whole frame, so the longest one may be half a frame over.
    if(token<1||token>16||epoch<=0||(recording&&(limit==0||double(limit)>k->sr*PerformanceSeconds+1)))return 0;
    k->performance.requestToken.store(token);k->performance.requestEpoch.store(epoch);k->performance.requestCapture.store(recording?1:0);k->performance.requestLimit.store(limit);k->command.store(3,std::memory_order_release);
    return 1;
}
int lg_perform_replay_submit(LGKernel*k,const LGPerformanceEvent*events,int count,uint64_t duration,int epoch){
    if(!events||count<1||count>16384||duration==0||double(duration)>k->sr*PerformanceSeconds+1||epoch<=0||events[0].frame!=0||events[0].kind!=1)return 0;
    uint64_t previous=0;int sameFrame=0;
    for(int i=0;i<count;i++){
        const auto &e=events[i];if(e.frame<previous||e.frame>duration||!std::isfinite(e.value))return 0;
        sameFrame=e.frame==previous?sameFrame+1:1;if(sameFrame>512)return 0;previous=e.frame;
        if(e.kind==1){if(e.token<1||e.token>16||e.a<0||e.b<=e.a||e.b>SongTickLimit||e.a%3840||e.b%3840)return 0;}
        else if(e.kind==2){if(e.value!=1&&e.value!=-1&&e.value!=4&&e.value!=-4)return 0;}
        else if(e.kind==3){if(e.value!=0&&e.value!=240&&e.value!=480&&e.value!=960&&e.value!=1920)return 0;}
        else if(e.kind==4){if(e.value < -1||e.value>1)return 0;}
        else if(e.kind==5){if(e.value<0||e.value>0.5)return 0;}
        else if(e.kind==6){if(e.track<0||e.track>8||e.value<0||e.value>2)return 0;}
        else if(e.kind==7){if(e.track<0||e.track>=8||e.value < -1||e.value>1)return 0;}
        else if(e.kind==8){if(e.a<0||e.a>15||e.value<1||e.value>127)return 0;}
        else if(e.kind==9){if(e.a<0||e.a>127||e.b<0||e.b>3||e.track<0||e.track>=8||e.value<1||e.value>127)return 0;}
        else if(e.kind==10||e.kind==11){if(e.track<0||e.track>=8||e.a<0||e.a>127||e.b<0||e.b>=256||e.token<0||e.token>3||e.value<0||e.value>127||(e.kind==10&&e.value<1))return 0;}
        else if(e.kind==12){if(e.b<0||e.b>=256||(e.value!=0&&e.value!=1))return 0;}
        else if(e.kind==13){if(e.b<0||e.b>=16)return 0;}
        else return 0;
    }
    return k->performance.submitReplay(events,count,duration,epoch);
}
uint64_t lg_perform_queue(LGKernel*k,int kind,float value,int start,int end,int token){
    if(!std::isfinite(value))return 0;
    if(kind==1){if(token<0||token>16||(token!=0&&(start<0||end<=start||end>SongTickLimit||start%3840!=0||end%3840!=0)))return 0;}
    else if(kind==2){if(value!=1&&value!=-1&&value!=4&&value!=-4)return 0;}
    else if(kind==3){if(value!=0&&value!=240&&value!=480&&value!=960&&value!=1920)return 0;}
    else return 0;
    const uint64_t seq=k->performance.queue({kind,start,end,token,value});if(!seq)k->overflow.fetch_add(1);return seq;
}
uint64_t lg_perform_ack(LGKernel*k){return k->performance.ack();}
int lg_perform_pop(LGKernel*k,LGPerformanceEvent*events,int capacity){return k->performance.pop(events,capacity);}
void lg_perform_record_stop(LGKernel*k){k->performance.requestStop.store(1);}
int lg_perform_mode(LGKernel*k){return k->performance.mode.load();}
int lg_perform_recording(LGKernel*k){return k->performance.recording.load();}
int lg_perform_epoch(LGKernel*k){return k->performance.publishedEpoch.load();}
int lg_perform_active_token(LGKernel*k){return k->performance.activeToken.load();}
int lg_perform_pending_token(LGKernel*k){return k->performance.queuedToken.load();}
int lg_perform_repeat(LGKernel*k){return k->performance.repeatTicks.load();}
int lg_perform_error(LGKernel*k){return k->performance.error.load();}
int lg_perform_warning(LGKernel*k){return k->performance.warning.load();}
uint64_t lg_perform_clock(LGKernel*k){return k->performance.clock.load();}
uint64_t lg_perform_duration(LGKernel*k){return k->performance.duration.load();}
// The caller must stop/join its render engine before finalizing a paused kernel.
void lg_perform_finalize_paused(LGKernel*k){k->performance.stop();k->performance.publish();k->active=false;k->pendingInitialPlay=false;k->playing.store(0);k->silence(true);k->fx.reset();k->resetReverbs();}
float lg_gain_target(LGKernel*k,int t){return t>=0&&t<Buses?k->gains[t].load():0;}
float lg_pan_target(LGKernel*k,int t){return t>=0&&t<Buses?k->pans[t].load():0;}
float lg_filter_target(LGKernel*k){return k->filterTarget.load();}
float lg_delay_target(LGKernel*k){return k->delayTarget.load();}
void lg_panic(LGKernel*k){k->panicRequest.store(true,std::memory_order_release);k->command.store(-1);}
void lg_tail_on_end(LGKernel*k,int enabled){k->tailOnEnd.store(enabled);}
void lg_metronome(LGKernel*k,int on){k->metro.store(on);}
int lg_metronome_config(LGKernel*k,float gainDB,int accent,int sound){
    if(!k||!std::isfinite(gainDB)||gainDB< -24||gainDB>6||accent<0||accent>1||sound<0||sound>2)return 0;
    k->metroGain.store(std::pow(10.f,gainDB/20));k->metroAccent.store(accent);k->metroSound.store(sound);return 1;
}
int lg_dynamics(LGKernel*k,const LGTrackDynamics*tracks,int count,int limiter,float ceilingDB){
    if(!k||count<0||count>MaxTracks||(count>0&&!tracks)||limiter<0||limiter>1||!std::isfinite(ceilingDB)||ceilingDB< -12||ceilingDB> -0.2f)return 0;
    for(int t=0;t<count;t++){
        const auto &d=tracks[t];
        if(!std::isfinite(d.sidechainDB)||d.sidechainDB<0||d.sidechainDB>12||!std::isfinite(d.reverbSend)||d.reverbSend<0||d.reverbSend>1||!std::isfinite(d.drive)||d.drive<0||d.drive>1||(d.crushBits!=0&&(d.crushBits<4||d.crushBits>16)))return 0;
        for(int pad=0;pad<16;pad++)if(d.choke[pad]<0||d.choke[pad]>8)return 0;
    }
    for(int t=0;t<MaxTracks;t++){
        const bool set=t<count;
        for(int pad=0;pad<16;pad++)k->choke[t][pad].store(set?tracks[t].choke[pad]:0,std::memory_order_relaxed);
        k->sidechainDepth[t].store(set?tracks[t].sidechainDB:0,std::memory_order_relaxed);
        k->drive[t].store(set?tracks[t].drive:0,std::memory_order_relaxed);
        k->crush[t].store(set?tracks[t].crushBits:0,std::memory_order_relaxed);
        k->reverbSend[t].store(set?tracks[t].reverbSend:0,std::memory_order_relaxed);
    }
    k->limiterCeiling.store(std::pow(10.f,ceilingDB/20));k->limiterOn.store(limiter);return 1;
}
int lg_limiter_latency(LGKernel*k){return k&&k->limiterOn.load()?std::clamp(int(std::lround(k->sr*0.0015)),8,LGKernel::LimiterMax-2):0;}
uint64_t lg_output_timing_begin(LGKernel*k){if(!k)return 0;const uint64_t old=k->outputTiming.request.load(std::memory_order_relaxed);if(old==UINT64_MAX)return 0;k->outputTiming.request.store(old+1,std::memory_order_release);return old+1;}
int lg_output_timing_read(LGKernel*k,LGOutputTiming*timing){return k&&k->outputTiming.read(timing)?1:0;}
void lg_render_midi(LGKernel*k,LGMIDIHub*hub,uint64_t hostTime,double hostTicksPerSecond,float*l,float*r,int frames){
    const auto renderBegin=std::chrono::steady_clock::now();   // 60 · lg_render_load
    k->outputTiming.observe(hostTime,hostTicksPerSecond,frames,k->sr);
    k->renderHub=hub;k->hostNow=hostTime;
    bool outputChanged=false;
    if(hub){const auto state=hub->outputConfiguration();if((state>>32)!=(k->outputState>>32)){outputChanged=true;hub->resetOutputRefs();for(auto &voice:k->voices)voice.outputChannel=-1;}k->outputState=state;}
    const double hostPerSample=hostTicksPerSecond/k->sr;
    if(hub)hub->prepare([&](int source){k->midiClear(source);});
    k->adoptFeel();
    k->adoptExpression();k->adoptRealism();k->streamBlock=k->streams.load(std::memory_order_acquire);k->adoptCurves();
    k->adoptMix();const bool panic=k->panicRequest.exchange(false,std::memory_order_acq_rel);if(panic){k->filterTarget.store(0);k->delayTarget.store(0);}
    // 61 · A: a new tempo trim re-bases the transport (origin + elapsed × the old rate) so the tick does not jump.
    {const double trim=k->tempoTrimTarget.load(std::memory_order_relaxed);if(trim!=k->tempoTrim){if(k->current>=0){k->origin+=double(k->elapsed)*k->ticksPerFrame();k->elapsed=0;}k->tempoTrim=trim;}}
    int cmd=k->command.exchange(0);
    // A producer can temporarily own the only ready initial snapshot. Keep one
    // ordinary Play request until adoption succeeds on a later callback; never
    // spin on the publisher. New commands/Panic replace that deferred intent.
    if(panic||cmd!=0)k->pendingInitialPlay=false;
    if(cmd==1&&k->current<0)k->pendingInitialPlay=true;
    if(panic||cmd<0||cmd==2||cmd==3){k->performance.stop();k->active=false;k->counting=0;k->countRequest.store(0);k->countRemaining.store(0);k->fx.reset();k->resetReverbs();k->silence(true);if(hub)hub->outputEvent(k->outputState,k->hostNow,0,0,0);k->read.store(k->write.load());}
    // An explicit seek is already a discontinuity, so use the newest complete
    // project before interpreting its range. This also handles seeking beyond
    // an old one-bar loop into a newly extended arrangement.
    int seek=k->seek.exchange(-1);const int previousProject=k->current;
    // 61 · A: the hosted slots adopt attaches and detaches before any note of this block is triggered; a change
    // of D is safe while stopped (a stop this block included; a start comes from stopped) or at a seek.
    k->hostedOn=k->hosted&&grilla::hosted::blockStart(k->hosted,k->hostedKeys(),k->hostedKeyCount(),!k->active,seek>=0,int64_t(k->rendered));
    k->adopt(!k->active||seek>=0,seek>=0?seek:k->position.load());
    if(seek>=0){if(k->current==previousProject||k->origin!=seek)k->resetCursor(seek);k->position.store(seek);}
    bool begun=seek>=0&&k->active;   // 60 · the lane strips start from silence; takes prime
    if((cmd>0||k->pendingInitialPlay)&&k->current>=0){auto&s=k->slots[k->current];double p=k->position.load();k->active=true;k->pendingInitialPlay=false;k->resetCursor(p>=s.end?s.start:std::max(p,double(s.start)));begun=true;}
    // A queued project carries FX too; Panic must still win over that payload.
    if(panic){k->filterTarget.store(0);k->delayTarget.store(0);}
    float gainTargets[Buses],panTargets[Buses];
    for(int t=0;t<Buses;t++){gainTargets[t]=k->gains[t].load();panTargets[t]=k->pans[t].load();}
    const float filter=k->filterTarget.load(),delay=k->delayTarget.load();
    k->fx.prepare(filter,delay,k->current<0?120:k->slots[k->current].bpm);
    if(cmd==2||cmd==3){k->fx.reset();k->resetReverbs();}
    if(cmd==3&&k->current>=0){
        k->slots[k->current].loop=true;
        k->performance.begin(k->performance.requestToken.load(),k->performance.requestEpoch.load(),k->performance.requestCapture.load()!=0,k->performance.requestLimit.load());
        for(int t=0;t<Buses;t++){k->smooth[t]=gainTargets[t];k->smoothPan[t]=panTargets[t];k->capturedGain[t]=gainTargets[t];k->capturedPan[t]=panTargets[t];}
        k->capturedFilter=filter;k->capturedDelay=delay;
    }
    k->performance.consume([&](PerformanceControl control){return k->performAction(control);});
    // Chase only voices that survive Stop/Panic, seeks and queued section actions.
    if(outputChanged)for(auto &voice:k->voices)if(voice.on)k->startOutput(voice);
    if(k->performance.enabled){
        for(int t=0;t<Buses;t++){if(gainTargets[t]!=k->capturedGain[t])k->performance.emit(6,t,gainTargets[t]);if(panTargets[t]!=k->capturedPan[t])k->performance.emit(7,t,panTargets[t]);}
        if(filter!=k->capturedFilter){k->performance.emit(4,-1,filter);}if(delay!=k->capturedDelay){k->performance.emit(5,-1,delay);}
    }
    for(int t=0;t<Buses;t++){k->capturedGain[t]=gainTargets[t];k->capturedPan[t]=panTargets[t];}k->capturedFilter=filter;k->capturedDelay=delay;
    // Count-in needs the adopted tempo too. Retain its request while the first
    // snapshot is unavailable instead of indexing slots[-1] or advancing it.
    int request=k->current>=0?k->countRequest.exchange(0):0;if(request>0)k->counting=request;
    unsigned rd=k->read.load(),wr=k->write.load(std::memory_order_acquire);
    float peak[Buses]={};const float ramp=float(1-std::exp(-1/(k->sr*0.005)));
    // 54: adopt the newest audio-clip layout; the old one goes back to the control thread. 60: with the
    // strip designs, the live tune, vocoder and monitor settings, the take stream pass and priming.
    k->laneBlockStart(begun,frames,hostTime,hostTicksPerSecond);
    k->probeBlockStart();
    // 61 · A: where the transport is at this block's start, for the room's drift check (lg_transport_sample).
    {const uint32_t sequence=k->transportSequence.load(std::memory_order_relaxed);k->transportSequence.store(sequence+1,std::memory_order_relaxed);
     std::atomic_thread_fence(std::memory_order_release);
     k->transportHost.store(hostTime,std::memory_order_relaxed);k->transportTick.store(k->position.load(std::memory_order_relaxed),std::memory_order_relaxed);
     k->transportPlaying.store(k->active?1:0,std::memory_order_relaxed);k->transportSequence.store(sequence+2,std::memory_order_release);}
    // 61 · M: the master stage adopts its settings; false keeps every classic path (the hosted slots adopted theirs
    // before the commands' notes, above).
    k->master2On=k->master2&&grilla::master2::blockStart(k->master2,k->applied.load(std::memory_order_relaxed));
    float audioPeak[MaxAudioLanes]={};
    for(int f=0;f<frames;f++){
        k->hostNow=hostTime+uint64_t(double(f)*hostPerSample);
        // Release old gates before scheduling a retrigger at this same sample.
        for(auto &voice:k->voices)if(voice.on&&voice.outputChannel>=0&&k->rendered>=voice.outputEndFrame)k->endOutput(voice);
        if(k->active&&k->performance.enabled){
            bool replay=k->performance.replayDue([&](const LGPerformanceEvent &event){
                if(event.kind>=1&&event.kind<=3){k->performAction({event.kind,event.a,event.b,event.token,event.value});}
                else if(event.kind==4){k->filterTarget.store(event.value);k->fx.prepare(event.value,k->delayTarget.load(),k->slots[k->current].bpm);}
                else if(event.kind==5){k->delayTarget.store(event.value);k->fx.prepare(k->filterTarget.load(),event.value,k->slots[k->current].bpm);}
                else if(event.kind==6){gainTargets[event.track]=event.value;k->gains[event.track].store(event.value);}
                else if(event.kind==7){panTargets[event.track]=event.value;k->pans[event.track].store(event.value);}
                else if(event.kind==8){k->trigger(36,int(event.value),event.track,event.a,1,1);}
                else if(event.kind==9){k->trigger(event.a,int(event.value),event.track,-1,event.b,0.65);}
                else if(event.kind==10||event.kind==11){k->midiEvent({0,event.b/16,event.kind==10?9:8,event.b%16,event.a,int(event.value),event.track,event.token},false);}
                else if(event.kind==12){k->midiEvent({0,event.b/16,11,event.b%16,64,event.value>0?127:0,0,0},false);}
                else if(event.kind==13){k->midiClear(event.b,false);}
                else if(event.kind==99){k->active=false;k->fx.releaseRepeat();if(k->tailOnEnd.load()){for(auto &voice:k->voices)if(voice.on&&voice.pad<0)voice.duration=std::min(voice.duration,voice.age+0.008);}else{k->silence(true);k->fx.reset();k->resetReverbs();}}
            });
            if(!replay)k->performance.due(k->ticksPerFrame(),[&](PerformanceControl control){return k->performAction(control);});
        }
        if(k->counting>0){int beatFrames=int(k->sr*60/k->slots[k->current].bpm);if(k->counting%beatFrames==0)k->click(k->counting>beatFrames*3);k->counting--;k->countRemaining.store(k->counting);}
        else if(k->active&&k->current>=0&&!k->primeHold){   // 60 · the transport waits while takes prime
            auto*s=&k->slots[k->current];double tp=k->ticksPerFrame();double raw=k->origin+k->elapsed*tp;double tick=raw-k->cycle*(s->end-s->start);bool looped=false;
            // 65 · A snapshot waiting at the loop's end is taken there, before the wrap: a loop let go (or
            // lengthened) in its last bar plays on into the next bar instead of going round once more. One
            // that still loops here starts again at its start (adopt's resetCursor), as the wrap would.
            const bool playOn=tick>=s->end-0.5*tp&&s->loop&&k->snapshotWaiting();
            if(playOn)looped=true;
            else if(tick>=s->end-0.5*tp){if(s->loop){k->cycle++;tick-=s->end-s->start;k->cursor=0;k->loopSeam();while(k->cursor<s->count&&s->notes[k->cursor].tick<s->start)k->cursor++;k->lastBeat=-1;looped=true;}else{k->active=false;if(!k->tailOnEnd.load()){k->silence(true);k->fx.reset();k->resetReverbs();}tick=s->end;}}
            int old=k->current;k->adopt(looped||!k->active,tick);if(k->current!=old){
                s=&k->slots[k->current];tick=k->origin;tp=k->ticksPerFrame();
                // Adoption can occur inside a render block. Refresh local mix
                // targets here, not a buffer later, so the new notes cannot use
                // the preceding layout's gain/pan or FX for even one sample.
                for(int t=0;t<Buses;t++){gainTargets[t]=k->gains[t].load();panTargets[t]=k->pans[t].load();}
                k->fx.prepare(k->filterTarget.load(),k->delayTarget.load(),s->bpm);
                k->master2On=k->master2&&grilla::master2::blockStart(k->master2,k->applied.load(std::memory_order_relaxed));   // 84 · and its master
            }
            if(k->active){
                while(k->cursor<s->count&&s->notes[k->cursor].tick<=tick+0.5*tp){auto&n=s->notes[k->cursor++];if(n.tick>=s->start&&n.tick<s->end)k->trigger(n.pitch,n.velocity,n.track,n.pad,n.instrument,n.pad>=0?LegacyKitFrames/k->sr:std::min(n.duration,s->end-n.tick)/960.0*60/s->bpm,true,n.tick);}
                int beat=int(tick/960);if(beat!=k->lastBeat){if(k->metro.load())k->click(beat%4==0);k->lastBeat=beat;}
                k->position.store(tick,std::memory_order_relaxed);k->previous=tick;k->elapsed++;
            }else k->position.store(tick);
        }
        // 61 · A: the transport of the sub-block that starts here, after its first frame was sequenced.
        if(k->hostedOn&&grilla::hosted::wantsTransport(k->hosted,int64_t(k->rendered)))grilla::hosted::transport(k->hosted,k->hostedTransport(),int64_t(k->rendered));
        k->repeatTick();k->arpTick();k->clockTick();k->automationTick();
        if(f==0){while(rd<wr){auto v=k->input[rd++%256];if(v.identity){v.track=k->identityTrack(v.identity);if(v.track>=0)v.instrument=k->slots[k->current].instruments[v.track];}else if(!v.preview)v.track=k->roleTrack(1,1);else if(v.track<0)v.track=k->roleTrack(0,0);if(v.track<0)continue;k->performance.emit(v.preview?9:8,v.track,float(v.velocity),v.value,v.instrument);k->trigger(v.preview?v.value:36,v.velocity,v.track,v.preview?-1:v.value,v.instrument,v.preview?0.65:1);if(v.touch&&!v.preview)k->stampTouch(v.touch,v.value);}k->read.store(rd,std::memory_order_release);}
        // Boundary-time input belongs to the newly adopted layout. Applying it
        // before adoption would create an old-index voice and then clear it.
        if(hub)hub->dueWithOrigin(hostTime+uint64_t(double(f)*hostPerSample),uint64_t(std::max(1.0,hostPerSample)),[&](const LGMIDIEvent &event,bool){if(!k->performance.replaying())k->midiEvent(event,true);});
        if(k->active&&k->current>=0&&k->laneMask.load(std::memory_order_relaxed)!=0){
            // I37: automation reads over the mixer while playing; a muted track stays silent.
            const double tick=k->position.load(std::memory_order_relaxed);float value=0;
            for(int t=0;t<MaxTracks;t++){
                if(k->laneAt(t*2,tick,value))gainTargets[t]=k->gains[t].load(std::memory_order_relaxed)>0?std::pow(10.f,std::clamp(value,-60.f,6.f)/20):0;
                if(k->laneAt(t*2+1,tick,value))panTargets[t]=std::clamp(value,-1.f,1.f);
            }
        }
        for(int t=0;t<Buses;t++){k->smooth[t]+=(gainTargets[t]-k->smooth[t])*ramp;k->smoothPan[t]+=(panTargets[t]-k->smoothPan[t])*ramp;}
        if(k->hostedOn&&(k->rendered&63u)==0)k->hostedControls();   // 61 · A: pitch bend and CC1 of the hosted tracks
        float left=0,right=0;float buses[Buses]={};float sides[MaxTracks]={};
        // I16: one bent track at a time (the keyboard's); others keep factor 1.
        int bentTrack=-1;double bend=1;
        {const float semis=k->bendSemitones.load(std::memory_order_relaxed),mod=k->bendModulation.load(std::memory_order_relaxed);
         if(mod!=0){k->vibratoPhase+=5.5/k->sr;if(k->vibratoPhase>=1)k->vibratoPhase-=1;}
         if(semis!=0||mod!=0){bentTrack=k->identityTrack(k->bendIdentity.load(std::memory_order_relaxed));bend=std::pow(2.0,(double(semis)+0.5*double(mod)*std::sin(2*Pi*k->vibratoPhase))/12);}}
        for(auto&v:k->voices)if(v.on){
            const bool keyed=v.sourceKey>=0&&v.sourceKey<256;
            double voiceBend=(v.track==bentTrack?bend:1.0)*(keyed?k->keyBend[size_t(v.sourceKey)]:1.0);
            if(v.modOn)voiceBend*=k->modulate(v);   // 59 · vibrato, the note's curve, the legato crossfade
            const float expression=keyed&&k->keyPressure[size_t(v.sourceKey)]>=0?0.3f+0.7f*k->keyPressure[size_t(v.sourceKey)]:1.f;
            float sample=0;const double remaining=v.duration-v.age;
            if(v.releaseArmed&&v.age>=v.releaseAt)k->queueRelease(v);   // 59 · the key went up
            if(remaining<=0){k->endOutput(v);v.on=false;continue;}
            if(v.synth){
                sample=synthFrame(v,voiceBend)*float(std::min(1.,remaining/0.004));
                if(v.shaped)sample=k->shapeOther(v,sample);
                if(v.modOn)sample*=v.frameGain;
                v.age=double(++v.ageFrames)/k->sr;
                v.lastSample=sample;v.level=std::abs(sample);
                buses[v.track]+=sample*expression;
                continue;
            }
            if(v.sample){
                if(v.shaped)sample=k->shapedSample(v,voiceBend,remaining);
                else{
                    const float raw=sampleFrame(v,voiceBend,k),envelope=float(std::min(1.,v.age/0.001)*std::min(1.,remaining/0.008));
                    sample=raw*v.velocity*envelope;
                    if(v.sideWidth>0)v.sideOut=v.side*v.velocity*envelope;
                }
                if(v.underrun){k->streamUnderrun(v);continue;}
                if(v.modOn)sample*=v.frameGain;
                v.age=double(++v.ageFrames)/k->sr;
                v.level=std::abs(sample);
                // 65 · The voice's side: its recorded side and its key position, mid and side at the
                // voice's stereo gain (constant power).
                if(k->realismOn&&(v.sideWidth>0||v.sidePosition!=0)){
                    const float mid=sample*v.stereoGain;
                    float side=mid*v.sidePosition;
                    if(v.sideWidth>0)side+=(v.modOn?v.sideOut*v.frameGain:v.sideOut)*v.stereoGain;
                    v.lastSample=mid;
                    buses[v.track]+=mid*expression;
                    sides[v.track]+=side*expression;
                    continue;
                }
                v.lastSample=sample;
                buses[v.track]+=sample*expression;
                continue;
            }
            if(v.pad>=0){const auto &bank=v.presetVersion>=2&&k->kitFrames!=LegacyKitFrames?k->kitV2:k->kit;int frame=v.presetVersion>=3?int(double(v.ageFrames)*v.playbackRatio):v.presetVersion>=2?int(v.ageFrames):int(v.age*k->sr);if(frame>=int(bank[v.pad].size())){k->endOutput(v);v.on=false;continue;}sample=bank[v.pad][frame];if(v.presetVersion>=3){v.toneState+=float(v.toneAlpha)*(sample-v.toneState);sample=v.presetVersion==3?v.toneState:float((sample+0.65*(sample-v.toneState))*0.85);}}
            else {v.phase+=v.phaseStep*voiceBend;if(v.phase>=1)v.phase-=1;if(v.presetVersion<=2){sample=float((std::sin(2*Pi*v.phase)+(v.instrument==3?0.35:0.22)*std::sin(4*Pi*v.phase)+(v.instrument==3?0.12*std::sin(6*Pi*v.phase):0))*0.17);}else{const double sine=std::sin(2*Pi*v.phase),cosine=std::cos(2*Pi*v.phase),second=2*sine*cosine;sample=float((v.partials[0]*sine+v.partials[1]*second+v.partials[2]*sine*(3-4*sine*sine)+v.partials[3]*2*second*(1-2*sine*sine))*0.17);}}
            double envelope=std::min(1.,v.age/(v.presetVersion>=3?v.attack:0.004))*std::min(1.,remaining/0.008);if(v.pad<0)envelope*=v.presetVersion>=2?v.decay:std::exp(-v.age*(v.instrument==2?1.5:0.7));
            sample*=float(envelope)*v.velocity;if(v.shaped)sample=k->shapeOther(v,sample);if(v.modOn)sample*=v.frameGain;v.level=std::abs(sample);if(v.presetVersion>=2){v.age=double(++v.ageFrames)/k->sr;v.decay*=v.decayStep;}else{v.age+=1/k->sr;}
            v.lastSample=sample;
            buses[v.track]+=sample*expression;
        }
        for(auto &tail:k->retirements)if(tail.remaining>0){const float value=tail.sample*float(tail.remaining)/float(tail.total);buses[tail.track]+=value;--tail.remaining;}
        if(k->pendingReleaseCount>0)k->flushReleases();   // 59 · release samples, after the voice loop
        // 61 · A: each hosted slot's output joins its track bus (the mid; the side waits for the pan); the mask
        // names the tracks whose strips go to the hosted sum instead of the delayed internal one.
        int hostedMask=0;float hostedSide[MaxTracks]={};
        if(k->hostedOn)hostedMask=grilla::hosted::strips(k->hosted,buses,hostedSide,int64_t(k->rendered));
        k->dynamics(buses,hostedMask,k->realismOn?sides:nullptr);
        k->fx.processBuses(buses,k->active);
        if(k->realismOn&&k->fx.repeatAmount()>0)for(int t=0;t<MaxTracks;t++)sides[t]*=1-k->fx.repeatAmount();
        float send=0,delayIn=0,hostedLeft=0,hostedRight=0,hostedSend=0;
        for(int t=0;t<MaxTracks;t++){
            const float equalized=k->eqChannels[t].process(buses[t]),amp=equalized*k->smooth[t];
            if(k->panValue[t]!=k->smoothPan[t]){const float angle=(k->smoothPan[t]+1)*float(Pi/4);k->panLeft[t]=std::cos(angle);k->panRight[t]=std::sin(angle);k->panValue[t]=k->smoothPan[t];}
            if((hostedMask>>t)&1){
                // The side (L−R)/2 × the fader × √½, after the pan: a centred unit keeps its stereo image.
                const float side=hostedSide[t]*k->smooth[t]*0.70710678f;
                hostedLeft+=amp*k->panLeft[t]+side;hostedRight+=amp*k->panRight[t]-side;peak[t]=std::max(peak[t],std::abs(amp));
                hostedSend+=amp*k->reverbSend[t].load(std::memory_order_relaxed);
                continue;
            }
            peak[t]=std::max(peak[t],std::abs(amp));
            send+=amp*k->reverbSend[t].load(std::memory_order_relaxed);
            // 65 · The track's side (lg_track_realism), after its pan: its voices' side through the
            // track's equalizer, and the section width from its own sound, whose energy comes out of
            // the centre's highs (the room send keeps the whole track). The side turns the track's pan
            // position (L = centre·panL + side·panR, R = centre·panR − side·panL: a rotation, the
            // plain L ± side·√½ in the centre), so L² + R² = centre² + side² at any pan, however much
            // the side has of the centre's sound.
            if(k->realismOn&&k->realism[size_t(t)].stereo()){
                const auto &r=k->realism[size_t(t)];
                float side=k->sideEQ[size_t(t)].process(sides[t]),centre=amp;
                if(r.ensemble>0){
                    auto &ensemble=k->ensembles[size_t(t)];
                    side+=ensemble.process(equalized)*(r.ensemble*r.ensembleKeep);
                    centre=ensemble.centre(equalized,r.ensembleKeep)*k->smooth[t];
                }
                side*=k->smooth[t];
                left+=centre*k->panLeft[t];right+=centre*k->panRight[t];
                left+=side*k->panRight[t];right-=side*k->panLeft[t];
                continue;
            }
            left+=amp*k->panLeft[t];right+=amp*k->panRight[t];
        }
        if(!k->lanesClassic)k->lanesFrame(left,right,send,delayIn,ramp,audioPeak,f,frames);   // 60 · the strip path
        else if(k->audioCurrent>=0&&k->active&&k->current>=0){
            const auto &a=k->audioSlots[size_t(k->audioCurrent)];
            if(a.count>0){
                const double tick=k->position.load(std::memory_order_relaxed),secondsPerTick=60.0/(k->slots[k->current].bpm*960);
                float lanes[MaxAudioLanes]={};
                for(int i=0;i<a.count;i++){
                    const auto &slot=a.clips[size_t(i)];const auto &c=slot.clip;
                    if(tick<c.startTick||tick>=c.endTick)continue;
                    const double into=(tick-c.startTick)*secondsPerTick,until=(c.endTick-tick)*secondsPerTick;
                    const auto &buffer=*slot.buffer;const double position=(c.offsetSeconds+into)*buffer.rate;
                    const int64_t index=int64_t(position);
                    if(index<0||index+1>=int64_t(buffer.samples.size()))continue;
                    const float fraction=float(position-double(index));
                    const float value=buffer.samples[size_t(index)]+(buffer.samples[size_t(index+1)]-buffer.samples[size_t(index)])*fraction;
                    double envelope=std::min(1.0,std::min(into,until)/0.002);
                    if(c.fadeInSeconds>0)envelope=std::min(envelope,into/c.fadeInSeconds);
                    if(c.fadeOutSeconds>0)envelope=std::min(envelope,until/c.fadeOutSeconds);
                    lanes[c.lane]+=value*slot.gain*float(envelope);
                }
                for(int lane=0;lane<a.laneCount;lane++){
                    k->audioSmooth[size_t(lane)]+=(a.gain[size_t(lane)]-k->audioSmooth[size_t(lane)])*ramp;
                    const float amp=lanes[lane]*k->audioSmooth[size_t(lane)];
                    left+=amp*a.panLeft[size_t(lane)];right+=amp*a.panRight[size_t(lane)];
                    audioPeak[lane]=std::max(audioPeak[lane],std::abs(amp));
                    k->lanePeakL[size_t(lane)]=std::max(k->lanePeakL[size_t(lane)],std::abs(amp*a.panLeft[size_t(lane)]));k->lanePeakR[size_t(lane)]=std::max(k->lanePeakR[size_t(lane)],std::abs(amp*a.panRight[size_t(lane)]));
                }
            }
        }
        // 61 · A: plug-in delay compensation, after the lane strips (internal sources): the internal sum, its room
        // and delay sends and the metronome cue wait D frames, then the hosted strips join.
        if(k->hostedOn)grilla::hosted::mix(k->hosted,left,right,send,delayIn,buses[Master],hostedLeft,hostedRight,hostedSend,int64_t(k->rendered));
        {auto *room=k->space.load(std::memory_order_acquire);
         if(room!=k->spaceSeen){if(room)room->reset();k->spaceSeen=room;}
         if(room){if(room->active(send))room->process(send,left,right);}
         else if(k->reverb.active(send))k->reverb.process(send,left,right);}
        // 60 · the tempo delay the lanes send to, returned ahead of the master FX (untouched until used).
        if(k->sendDelay.active(delayIn))k->sendDelay.process(delayIn,k->current>=0?k->slots[k->current].bpm:120,left,right);
        k->fx.process(left,right);
        left=k->eqChannels[Master].process(left);right=k->eqChannels[Master+1].process(right);
        const float masterInLeft=left,masterInRight=right;   // 61 · M: the classic master's input, for the blend below
        if(k->master2On)grilla::master2::process(k->master2,left,right);   // 61 · M: mastering 2.0 in place of the glue
        else if(k->glueActive||k->glueOn.load(std::memory_order_relaxed))k->glue(left,right);   // 58 · before the cue and the fader
        const float cue=buses[Master]*0.65f*0.7071067812f;left+=cue;right+=cue;
        left*=k->smooth[Master];right*=k->smooth[Master];float masterPeak=std::max(std::abs(left),std::abs(right));
        if(k->layoutFadeRemaining>0){const float weight=float(k->layoutFadeRemaining)/float(k->layoutFadeTotal);left=left*(1-weight)+k->layoutFadeLeft*weight;right=right*(1-weight)+k->layoutFadeRight*weight;--k->layoutFadeRemaining;}
        if(k->master2On){   // 61 · M: the stage ends in its own true-peak ceiling; the classic master runs beside it on a copy, so
            // engaging, letting go and the A/B crossfade with the real classic sound (fully engaged = the stage's samples).
            float classicLeft=masterInLeft,classicRight=masterInRight;
            if(k->glueActive||k->glueOn.load(std::memory_order_relaxed))k->glue(classicLeft,classicRight);
            classicLeft=(classicLeft+cue)*k->smooth[Master];classicRight=(classicRight+cue)*k->smooth[Master];k->limit(classicLeft,classicRight);
            grilla::master2::blend(k->master2,left,right,classicLeft,classicRight);masterPeak=std::max(std::abs(left),std::abs(right));
        }else if(k->limit(left,right))masterPeak=std::max(std::abs(left),std::abs(right));
        peak[Master]=std::max(peak[Master],masterPeak);
        if(k->probe&&(k->probePos>=0||k->probeIndex<k->probe->repeats)){const float probe=k->probeSample();left+=probe;right+=probe;}   // 60 · latency probe
        l[f]=std::clamp(left,-0.98f,0.98f);r[f]=std::clamp(right,-0.98f,0.98f);k->lastLeft=l[f];k->lastRight=r[f];
        {const uint32_t w=k->scopeWrite.load(std::memory_order_relaxed);k->scope[w%LGKernel::ScopeSize]=0.5f*(l[f]+r[f]);k->scopeWrite.store(w+1,std::memory_order_release);}
        if(k->hostedOn)grilla::hosted::subBlock(k->hosted,int64_t(k->rendered));   // 61 · A: the slots render every 128 frames
        k->rendered++;k->performance.advance(k->active);
    }
    k->streamBlockEnd();
    k->laneBlockEnd(frames);
    for(int t=0;t<Buses;t++)k->meters[t].store(std::max(peak[t],k->meters[t].load()*float(std::exp(-double(frames)/(k->sr*0.12)))));
    for(int lane=0;lane<MaxAudioLanes;lane++)k->audioMeters[size_t(lane)].store(std::max(audioPeak[lane],k->audioMeters[size_t(lane)].load()*float(std::exp(-double(frames)/(k->sr*0.12)))));
    {std::array<int,MaxTracks+1> counts{};for(const auto &voice:k->voices)if(voice.on){counts[MaxTracks]++;if(voice.track>=0&&voice.track<MaxTracks)counts[size_t(voice.track)]++;}
     for(int t=0;t<=MaxTracks;t++)k->voiceCounts[size_t(t)].store(counts[size_t(t)],std::memory_order_relaxed);}
    k->performance.publish();k->clock.store(k->rendered);k->playing.store(k->active?1:0);
    k->measureLoad(renderBegin,frames);
}
double lg_tick(LGKernel*k){return k->position.load();}uint64_t lg_clock(LGKernel*k){return k->clock.load();}
int lg_playing(LGKernel*k){return k->playing.load();}int lg_revision(LGKernel*k){return k->applied.load();}
float lg_meter(LGKernel*k,int t){return t>=0&&t<Buses?k->meters[t].load():0;}
uint32_t lg_pad_hits(LGKernel*k,int pad){return k&&pad>=0&&pad<16?k->padHits[size_t(pad)].load(std::memory_order_relaxed):0;}
int lg_scope_read(LGKernel*k,float*out,int count){
    if(!k||!out||count<=0)return 0;
    const int n=std::min<int>(count,int(LGKernel::ScopeSize));
    const uint32_t end=k->scopeWrite.load(std::memory_order_acquire);
    for(int i=0;i<n;i++)out[i]=k->scope[(end-uint32_t(n)+uint32_t(i))%LGKernel::ScopeSize];
    return n;
}
int lg_overflows(LGKernel*k){return k->overflow.load();}
void lg_render(LGKernel*k,float*l,float*r,int frames){lg_render_midi(k,nullptr,0,0,l,r,frames);}

}

// 54 · Audio tracks (control thread).
LGAudioBuffer *lg_audio_create(const float *mono,int32_t frames,int32_t rate){
    if(!mono||frames<2||frames>48000*600||rate<8000||rate>192000)return nullptr;
    for(int32_t i=0;i<frames;i++)if(!std::isfinite(mono[i]))return nullptr;
    auto *buffer=new(std::nothrow) LGAudioBuffer();if(!buffer)return nullptr;
    try{buffer->samples.assign(mono,mono+frames);}catch(...){delete buffer;return nullptr;}
    buffer->rate=rate;return buffer;
}
void lg_audio_release(LGAudioBuffer *buffer){if(buffer&&buffer->references.fetch_sub(1,std::memory_order_acq_rel)==1)delete buffer;}
// 60 · One publication path for both entry points: validate everything, then fill a free slot.
namespace {
bool clipValid(const LGAudioClip2 &c,int32_t laneCount){
    return c.lane>=0&&c.lane<laneCount&&std::isfinite(c.startTick)&&std::isfinite(c.endTick)&&c.startTick>=0&&c.endTick>c.startTick&&c.endTick<=SongTickLimit
        &&std::isfinite(c.offsetSeconds)&&c.offsetSeconds>=0&&std::isfinite(c.gainDB)&&c.gainDB>=-60&&c.gainDB<=12
        &&std::isfinite(c.fadeInSeconds)&&std::isfinite(c.fadeOutSeconds)&&c.fadeInSeconds>=0&&c.fadeOutSeconds>=0
        &&std::isfinite(c.pan)&&c.pan>=-1&&c.pan<=1&&(c.fadeShape==0||c.fadeShape==1)
        &&std::isfinite(c.adtCents)&&c.adtCents>=0&&c.adtCents<=50&&std::isfinite(c.adtDelayMs)&&c.adtDelayMs>=0&&c.adtDelayMs<=60;
}
// ADT: three seeded sines of 0.3...1.2 Hz; the wander's slope never exceeds the requested detune.
void designADT(AudioClipSlot &s,const LGAudioClip2 &c){
    if(!(c.adtCents>0)&&!(c.adtDelayMs>0))return;
    s.adt=true;
    constexpr double slopes[3]={1,0.3,0.15};double excursion=0,bound=0;
    for(int i=0;i<3;i++){
        const double frequency=0.3+0.45*(spread(c.seed,11+uint64_t(i))+1),phase=Pi*(spread(c.seed,21+uint64_t(i))+1);
        s.adtFrequency[size_t(i)]=frequency;s.adtPhase[size_t(i)]=phase;s.adtWeight[size_t(i)]=slopes[i]/(2*Pi*frequency);
        excursion+=s.adtWeight[size_t(i)];bound+=slopes[i];
    }
    // cents = 1200 / ln 2 * |d delay / dt|, and |d delay / dt| <= amount * bound.
    s.adtAmount=double(c.adtCents)*0.69314718055994531/1200/bound;
    const double swing=s.adtAmount*excursion;
    s.adtBase=std::max(double(c.adtDelayMs)/1000,swing+0.001);
    s.adtMaxSeconds=s.adtBase+swing;
}
int publishAudio(LGKernel *k,const LGAudioClip2 *clips,LGAudioBuffer *const *buffers,LGTakeFile *const *takes,int32_t count,const LGAudioLane *lanes,int32_t laneCount){
    if(!k||count<0||count>MaxAudioClips||laneCount<0||laneCount>MaxAudioLanes||(count>0&&!clips)||(laneCount>0&&!lanes))return 0;
    for(int32_t i=0;i<count;i++){
        LGAudioBuffer *buffer=buffers?buffers[i]:nullptr;LGTakeFile *take=takes?takes[i]:nullptr;
        if((buffer==nullptr)==(take==nullptr)||!clipValid(clips[i],laneCount))return 0;
    }
    for(int32_t i=0;i<laneCount;i++)if(!grilla::laneValid(lanes[i]))return 0;
    for(auto &slot:k->audioSlots){
        int expected=0;if(!slot.state.compare_exchange_strong(expected,1)){expected=2;if(!slot.state.compare_exchange_strong(expected,1))continue;}
        slot.release();
        for(int32_t i=0;i<laneCount;i++){
            slot.designs[size_t(i)]=grilla::designStrip(lanes[i],k->sr);
            slot.gain[size_t(i)]=mixGain(lanes[i].gainDB,lanes[i].audible);
            const float angle=(std::clamp(lanes[i].pan,-1.f,1.f)+1)*float(Pi/4);
            slot.panLeft[size_t(i)]=std::cos(angle);slot.panRight[size_t(i)]=std::sin(angle);
        }
        slot.takeCount=0;
        for(int32_t i=0;i<count;i++){
            const auto &c=clips[i];auto &s=slot.clips[size_t(i)];
            s=AudioClipSlot{};
            s.clip={c.lane,c.startTick,c.endTick,c.offsetSeconds,c.gainDB,c.fadeInSeconds,c.fadeOutSeconds};
            s.gain=std::pow(10.f,std::clamp(c.gainDB,-60.f,12.f)/20);
            if(LGAudioBuffer *buffer=buffers?buffers[i]:nullptr){buffer->references.fetch_add(1,std::memory_order_relaxed);s.buffer=buffer;s.rate=buffer->rate;s.frames=int64_t(buffer->samples.size());s.channels=1;}
            else{LGTakeFile *take=takes[i];take->references.fetch_add(1,std::memory_order_relaxed);s.take=take;s.rate=take->info.rate;s.frames=take->info.frames;s.channels=take->info.channels;slot.takeClips[size_t(slot.takeCount++)]=int16_t(i);}
            s.fadeShape=c.fadeShape;
            // A stereo lane places a mono source with the clip's pan (equal power) and balances a stereo one.
            if(s.channels==2){s.panLeft=std::min(1.f,1-c.pan);s.panRight=std::min(1.f,1+c.pan);}
            else{const float angle=(c.pan+1)*float(Pi/4);s.panLeft=std::cos(angle);s.panRight=std::sin(angle);}
            designADT(s,c);
            if(s.take||c.pan!=0||c.fadeShape!=0||s.adt)slot.designs[size_t(c.lane)].modern=true;
        }
        slot.count=count;slot.laneCount=laneCount;
        slot.modern=false;for(int32_t i=0;i<laneCount;i++)if(slot.designs[size_t(i)].modern)slot.modern=true;
        slot.sequence=k->audioSerial.fetch_add(1)+1;
        slot.state.store(2,std::memory_order_release);
        // Layouts the audio thread has given back free their takes here, off the audio thread.
        for(auto &other:k->audioSlots)if(&other!=&slot&&other.state.load(std::memory_order_acquire)==0)other.release();
        return 1;
    }
    return 0;
}
}
int lg_audio_submit(LGKernel *k,const LGAudioClip *clips,LGAudioBuffer *const *buffers,int32_t count,const LGTrackMix *lanes,int32_t laneCount){
    if(!k||count<0||count>MaxAudioClips||laneCount<0||laneCount>MaxAudioLanes||(count>0&&(!clips||!buffers))||(laneCount>0&&!lanes))return 0;
    std::vector<LGAudioClip2> wide;std::vector<LGAudioLane> strips;
    try{wide.resize(size_t(count));strips.resize(size_t(laneCount));}catch(...){return 0;}
    for(int32_t i=0;i<count;i++){const auto &c=clips[i];auto &w=wide[size_t(i)];w.lane=c.lane;w.startTick=c.startTick;w.endTick=c.endTick;w.offsetSeconds=c.offsetSeconds;w.gainDB=c.gainDB;w.fadeInSeconds=c.fadeInSeconds;w.fadeOutSeconds=c.fadeOutSeconds;}
    for(int32_t i=0;i<laneCount;i++){strips[size_t(i)].gainDB=lanes[i].gainDB;strips[size_t(i)].pan=lanes[i].pan;strips[size_t(i)].audible=lanes[i].audible;}
    return publishAudio(k,wide.data(),buffers,nullptr,count,strips.data(),laneCount);
}
float lg_audio_meter(LGKernel *k,int lane){return k&&lane>=0&&lane<MaxAudioLanes?k->audioMeters[size_t(lane)].load():0;}
// 58 · Sound realism: per-track feel, the glue compressor and LGS2 banks (control thread).
int lg_track_feel(LGKernel*k,const LGTrackFeel*tracks,int count){
    if(!k||count<0||count>MaxTracks||(count>0&&!tracks))return 0;
    for(int t=0;t<count;t++){
        const auto &f=tracks[t];
        const float values[]={f.releaseSeconds,f.sameNoteFadeMs,f.velocityCurve,f.velocityTone,f.pitchCents,f.gainDB,f.toneSpread,f.loopReleaseSeconds};
        const float limits[]={4,500,4,1,50,6,0.5f,1};
        for(int i=0;i<8;i++)if(!std::isfinite(values[i])||values[i]<0||values[i]>limits[i])return 0;
        if(f.seedOrigin<0)return 0;
    }
    // One serialized writer: odd while the fields change, even once they are complete.
    const uint32_t sequence=k->feelSequence.load(std::memory_order_relaxed);
    k->feelSequence.store(sequence+1,std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_release);
    for(int t=0;t<MaxTracks;t++){
        const LGTrackFeel f=t<count?tracks[t]:LGTrackFeel{};
        const float values[]={f.releaseSeconds,f.sameNoteFadeMs,f.velocityCurve,f.velocityTone,f.pitchCents,f.gainDB,f.toneSpread,f.loopReleaseSeconds};
        for(int i=0;i<8;i++)k->feelValues[size_t(t)][size_t(i)].store(values[i],std::memory_order_relaxed);
        k->feelOrigin[size_t(t)].store(f.seedOrigin,std::memory_order_relaxed);k->feelIdentity[size_t(t)].store(f.identity,std::memory_order_relaxed);
    }
    k->feelSequence.store(sequence+2,std::memory_order_release);
    return 1;
}
int lg_voices(LGKernel*k,int track){
    if(!k||track< -1||track>=MaxTracks)return 0;
    return k->voiceCounts[size_t(track<0?MaxTracks:track)].load(std::memory_order_relaxed);
}
int lg_glue(LGKernel*k,int enabled){
    if(!k||enabled<0||enabled>1)return 0;
    k->glueOn.store(enabled,std::memory_order_relaxed);return 1;
}
LGSampleBank *lg_sample_create_v2(int32_t rate,const LGSampleZone2 *zones,int32_t count,const int16_t *pcm,int32_t frames,int32_t flags){
    if(rate<8000||rate>48000||count<1||count>V2MaxZones||frames<32||frames>V2MaxFrames||!zones||!pcm||(flags&~1))return nullptr;
    const bool ringsOut=(flags&1)!=0;
    std::array<int32_t,V2MaxLayers> tops{};int layers=0;
    for(int i=0;i<count;i++){
        const auto &z=zones[i];
        if(z.pitch<0||z.pitch>127||z.velocityTop<1||z.velocityTop>127||z.variant<0||z.variant>=V2MaxVariants||
           (ringsOut&&z.loopStart!=0)||z.offset<0||z.frames<32||z.frames>rate*8||z.frames>frames||z.offset>frames-z.frames||z.loopStart<0||
           (z.loopStart&&(z.frames<1025||z.loopStart>z.frames-1024)))return nullptr;
        // Strictly increasing (pitch, velocityTop, variant), the variants of a group 0, 1, 2…
        if(i==0){if(z.variant!=0)return nullptr;}
        else{
            const auto &p=zones[i-1];
            if(z.pitch<p.pitch||(z.pitch==p.pitch&&z.velocityTop<p.velocityTop))return nullptr;
            const bool sameGroup=z.pitch==p.pitch&&z.velocityTop==p.velocityTop;
            if(z.variant!=(sameGroup?p.variant+1:0))return nullptr;
        }
        // The layer tops, kept in ascending order.
        int at=0;while(at<layers&&tops[size_t(at)]<z.velocityTop)at++;
        if(at<layers&&tops[size_t(at)]==z.velocityTop)continue;
        if(layers==V2MaxLayers)return nullptr;
        for(int l=layers;l>at;l--)tops[size_t(l)]=tops[size_t(l-1)];
        tops[size_t(at)]=z.velocityTop;layers++;
    }
    if(tops[size_t(layers-1)]!=127)return nullptr;
    try{
        auto pcmCopy=std::vector<int16_t>(pcm,pcm+frames);
        std::vector<LGSampleZone> table(static_cast<size_t>(count));std::vector<uint8_t> variants(static_cast<size_t>(count));
        for(int i=0;i<count;i++)table[size_t(i)]={zones[i].pitch,zones[i].offset,zones[i].frames,zones[i].loopStart};
        for(int i=0;i<count;){int n=1;while(i+n<count&&zones[i+n].variant!=0)n++;for(int j=0;j<n;j++)variants[size_t(i+j)]=uint8_t(n);i+=n;}
        auto *bank=new LGSampleBank;
        bank->rate=rate;bank->ringsOut=ringsOut;bank->pcm=std::move(pcmCopy);
        bank->v2Layers=layers;bank->v2Top=tops;
        for(int l=0;l<layers;l++){
            // The variant-0 zones of this layer, in pitch order; the nearest one per key (ties low).
            std::array<int16_t,128> groups{};int n=0;
            for(int i=0;i<count;i++)if(zones[i].velocityTop==tops[size_t(l)]&&zones[i].variant==0)groups[size_t(n++)]=int16_t(i);
            int nearest=0;
            for(int pitch=0;pitch<128;pitch++){
                while(nearest+1<n&&std::abs(zones[groups[size_t(nearest+1)]].pitch-pitch)<std::abs(zones[groups[size_t(nearest)]].pitch-pitch))nearest++;
                bank->v2Nearest[size_t(l)][size_t(pitch)]=groups[size_t(nearest)];
            }
        }
        // 59 · A layer with no zone within 3 semitones of a key borrows the zone of the nearest
        // layer that has one (the closer pitch at equal layer distance, ties the softer layer)
        // instead of stretching a far zone. Banks whose layers cover the same pitches (every 58
        // bank) are unchanged.
        const auto own=bank->v2Nearest;
        for(int l=0;l<layers;l++)for(int pitch=0;pitch<128;pitch++){
            const auto away=[&](int layer){return std::abs(zones[own[size_t(layer)][size_t(pitch)]].pitch-pitch);};
            if(away(l)<=3)continue;
            for(int d=1;d<layers;d++){
                int best=-1;
                for(const int c:{l-d,l+d})if(c>=0&&c<layers&&away(c)<=3&&(best<0||away(c)<away(best)))best=c;
                if(best>=0){bank->v2Nearest[size_t(l)][size_t(pitch)]=own[size_t(best)][size_t(pitch)];break;}
            }
        }
        // The LGS1 table points at the top layer's first variants, for any path that reads it.
        for(int pitch=0;pitch<128;pitch++)bank->nearest[size_t(pitch)]=table[size_t(bank->v2Nearest[size_t(layers-1)][size_t(pitch)])];
        bank->v2Zones=std::move(table);bank->v2Variants=std::move(variants);
        return bank;
    }catch(...){return nullptr;}
}
// 59 · LGS3 banks: allocated by the kernel, filled in place, sealed before use (control thread).
namespace grilla {
bool checkZones3(int32_t rate,const LGSampleZone3 *zones,int32_t count,int32_t residentFrames,int32_t flags){
    constexpr int32_t known=LG_V3_RINGS_OUT|LG_V3_HERMITE|LG_V3_KIT|LG_V3_STREAMED|LG_V3_STEREO;
    if(rate<8000||rate>96000||!zones||count<1||count>V3MaxZones||residentFrames<1||residentFrames>V3MaxResident||(flags&~known))return false;
    const bool ringsOut=(flags&LG_V3_RINGS_OUT)!=0,kit=(flags&LG_V3_KIT)!=0,streamed=(flags&LG_V3_STREAMED)!=0;
    std::array<const LGSampleZone3*,2> previous{};std::array<std::array<int32_t,V3MaxLayers>,2> tops{};std::array<int,2> layers{};
    for(int32_t i=0;i<count;i++){
        const auto &z=zones[i];
        if((z.kind!=LG_ZONE_NOTE&&z.kind!=LG_ZONE_RELEASE)||z.pitch<0||z.pitch>(kit?15:127)||z.velocityTop<1||z.velocityTop>127||z.variant<0||z.variant>=V3MaxVariants)return false;
        if(z.frames<32||int64_t(z.frames)>int64_t(rate)*V3MaxSeconds||z.residentFrames<1||z.residentFrames>z.frames||z.offset<0||int64_t(z.offset)+z.residentFrames>residentFrames)return false;
        // Only a streamed bank has zones longer than their resident head; such a zone never loops.
        if(z.residentFrames<z.frames&&(!streamed||z.loopStart!=0||z.fileOffset<0||z.residentFrames<64))return false;
        if(!std::isfinite(z.tuneCents)||std::abs(z.tuneCents)>2400||!std::isfinite(z.gainDB)||std::abs(z.gainDB)>12||z.loopStart<0||z.loopEnd<0)return false;
        if(z.loopStart>0){
            const int32_t end=z.loopEnd>0?z.loopEnd:z.frames;
            if(ringsOut||end>z.frames||end<1025||z.loopStart>end-1024)return false;
        }else if(z.loopEnd!=0)return false;
        // Strictly increasing (pitch, velocityTop, variant) within a kind, the variants 0, 1, 2…
        const auto *p=previous[size_t(z.kind)];
        if(!p){if(z.variant!=0)return false;}
        else{
            if(z.pitch<p->pitch||(z.pitch==p->pitch&&z.velocityTop<p->velocityTop))return false;
            const bool sameGroup=z.pitch==p->pitch&&z.velocityTop==p->velocityTop;
            if(z.variant!=(sameGroup?p->variant+1:0))return false;
        }
        previous[size_t(z.kind)]=&z;
        auto &t=tops[size_t(z.kind)];int &n=layers[size_t(z.kind)];
        int at=0;while(at<n&&t[size_t(at)]<z.velocityTop)at++;
        if(at<n&&t[size_t(at)]==z.velocityTop)continue;
        if(n==V3MaxLayers)return false;
        for(int l=n;l>at;l--)t[size_t(l)]=t[size_t(l-1)];
        t[size_t(at)]=z.velocityTop;n++;
    }
    // Every velocity finds a layer: the hardest note layer (and release layer, if any) tops at 127.
    if(layers[0]==0||tops[0][size_t(layers[0]-1)]!=127)return false;
    return layers[1]==0||tops[1][size_t(layers[1]-1)]==127;
}
}
LGSampleBank *lg_sample_alloc_v3(int32_t rate,const LGSampleZone3 *zones,int32_t count,int32_t residentFrames,int32_t flags,int16_t **pcm){
    if(pcm)*pcm=nullptr;
    if(!pcm||!grilla::checkZones3(rate,zones,count,residentFrames,flags))return nullptr;
    try{
        auto bank=std::make_unique<LGSampleBank>();
        bank->rate=rate;bank->ringsOut=(flags&LG_V3_RINGS_OUT)!=0;bank->sealed=false;bank->v3=true;
        bank->hermite=(flags&LG_V3_HERMITE)!=0;bank->kit=(flags&LG_V3_KIT)!=0;bank->streamed=(flags&LG_V3_STREAMED)!=0;
        bank->channels=(flags&LG_V3_STEREO)?2:1;bank->residentFrames=residentFrames;
        bank->pcm.assign(size_t(residentFrames)*size_t(bank->channels),0);
        bank->zones3.reserve(size_t(count));
        // Note zones first, then release zones: each kind stays in its own (sorted) order.
        for(int kind=LG_ZONE_NOTE;kind<=LG_ZONE_RELEASE;kind++)for(int32_t i=0;i<count;i++)if(zones[i].kind==kind){
            const auto &z=zones[i];
            bank->zones3.push_back({z.pitch,z.velocityTop,z.variant,z.kind,z.offset,z.frames,z.residentFrames,z.loopStart,z.loopEnd,
                                    std::exp2(double(z.tuneCents)/1200),float(std::pow(10.0,double(z.gainDB)/20)),z.fileOffset,1});
        }
        *pcm=bank->pcm.data();
        return bank.release();
    }catch(...){return nullptr;}
}
int lg_sample_seal(LGSampleBank *bank){
    if(!bank)return 0;
    if(bank->sealed)return 1;
    if(!bank->v3)return 0;
    auto &zones=bank->zones3;
    // A streamed zone needs the attached cache to hold all of its frames.
    for(const auto &z:zones)if(z.resident<z.frames){
        if(!bank->stream||z.fileOffset+int64_t(z.frames)*bank->channels*int64_t(sizeof(int16_t))>bank->stream->bytes)return 0;
    }
    const int count=int(zones.size());
    for(int i=0;i<count;){int n=1;while(i+n<count&&zones[size_t(i+n)].variant!=0)n++;for(int j=0;j<n;j++)zones[size_t(i+j)].variants=n;i+=n;}
    // 65 · Each zone's level (RMS of its first resident 250 ms, with its gain) and brightness (RMS
    // frequency of the same frames, sqrt(mean d² / mean x²) of the mono sum): a borrowed take
    // (lg_track_realism borrow) plays at the level of the note's own zone and only if it sounds as bright.
    // A stereo zone also keeps the energy of its side (L − R)/2 and the side's correlation with its
    // mid (L + R)/2 over the same frames, each as a share of the mid's: the recorded side
    // (lg_track_realism width) plays at the voice's own loudness.
    for(auto &z:zones){
        const int64_t frames=std::min<int64_t>(z.resident,int64_t(bank->rate)/4),channels=bank->channels;
        double sum=0,change=0,previous=0,side=0,cross=0;
        for(int64_t f=0;f<frames;f++){
            const int16_t *frame=bank->pcm.data()+size_t((int64_t(z.offset)+f)*channels);
            double x=0;for(int64_t c=0;c<channels;c++)x+=frame[c];
            x/=double(channels);sum+=x*x;if(f>0)change+=(x-previous)*(x-previous);previous=x;
            if(channels==2){const double d=0.5*(double(frame[0])-double(frame[1]));side+=d*d;cross+=d*x;}
        }
        z.level=frames>0?float(std::sqrt(sum/double(frames))*double(z.gain)):0.f;
        z.bright=sum>0?float(std::sqrt(change/sum)):0.f;
        z.sideShare=sum>0?float(side/sum):0.f;z.sideCross=sum>0?float(cross/sum):0.f;
    }
    for(int kind=LG_ZONE_NOTE;kind<=LG_ZONE_RELEASE;kind++){
        auto &table=bank->tables3[size_t(kind)];table=LGSampleBank::Table3{};
        for(const auto &z:zones)if(z.kind==kind){
            int at=0;while(at<table.layers&&table.top[size_t(at)]<z.top)at++;
            if(at<table.layers&&table.top[size_t(at)]==z.top)continue;
            for(int l=table.layers;l>at;l--)table.top[size_t(l)]=table.top[size_t(l-1)];
            table.top[size_t(at)]=z.top;table.layers++;
        }
        const int layers=table.layers;
        for(int l=0;l<layers;l++){
            auto &nearest=table.nearest[size_t(l)];nearest.fill(-1);
            // The variant-0 zones of this layer in pitch order (each pitch at most once).
            std::array<int16_t,128> groups{};int n=0;
            for(int i=0;i<count;i++){const auto &z=zones[size_t(i)];if(z.kind==kind&&z.top==table.top[size_t(l)]&&z.variant==0)groups[size_t(n++)]=int16_t(i);}
            if(bank->kit){for(int g=0;g<n;g++)nearest[size_t(zones[size_t(groups[size_t(g)])].pitch)]=groups[size_t(g)];continue;}
            int near=0;
            for(int pitch=0;pitch<128;pitch++){
                while(near+1<n&&std::abs(zones[size_t(groups[size_t(near+1)])].pitch-pitch)<std::abs(zones[size_t(groups[size_t(near)])].pitch-pitch))near++;
                nearest[size_t(pitch)]=groups[size_t(near)];
            }
        }
        const auto own=table.nearest;
        for(int l=0;l<layers;l++)for(int key=0;key<128;key++){
            if(bank->kit){
                // A kit pad missing from a layer plays the nearest layer of the same pad (the softer
                // one at equal distance); a pad no layer has stays silent, never a neighbour's pad.
                if(own[size_t(l)][size_t(key)]>=0)continue;
                for(int d=1;d<layers;d++){
                    int found=-1;
                    for(const int c:{l-d,l+d})if(found<0&&c>=0&&c<layers&&own[size_t(c)][size_t(key)]>=0)found=c;
                    if(found>=0){table.nearest[size_t(l)][size_t(key)]=own[size_t(found)][size_t(key)];break;}
                }
                continue;
            }
            // The LGS2 rule (58 far-zone fix): a layer with no zone within 3 semitones borrows the
            // nearest layer's zone that has one (the closer pitch at equal distance, ties softer).
            const auto away=[&](int layer){return std::abs(zones[size_t(own[size_t(layer)][size_t(key)])].pitch-key);};
            if(away(l)<=3)continue;
            for(int d=1;d<layers;d++){
                int best=-1;
                for(const int c:{l-d,l+d})if(c>=0&&c<layers&&away(c)<=3&&(best<0||away(c)<away(best)))best=c;
                if(best>=0){table.nearest[size_t(l)][size_t(key)]=own[size_t(best)][size_t(key)];break;}
            }
        }
    }
    bank->sealed=true;
    return 1;
}
int64_t lg_sample_bytes(const LGSampleBank *bank){
    if(!bank)return 0;
    return int64_t(bank->pcm.size()*sizeof(int16_t)+bank->v2Zones.size()*sizeof(LGSampleZone)+bank->v2Variants.size()+
                   bank->zones3.size()*sizeof(LGSampleBank::Zone3)+sizeof(LGSampleBank));
}
int lg_sample_attach_stream(LGSampleBank *bank,LGStreamFile *file){
    if(!bank||!file||bank->sealed||!bank->v3||!bank->streamed)return 0;
    file->references.fetch_add(1,std::memory_order_relaxed);
    if(bank->stream)lg_stream_close(bank->stream);
    bank->stream=file;
    return 1;
}
// 59 · Streams (GrillaStream.h): the engine is created and published once, before rendering.
int lg_stream_config(LGKernel *k,int maxStreams,int ringFrames,int chunkFrames){
    if(!k)return 0;
    // 60: an engine lg_take_stream_config created takes its instrument slots only before it starts.
    if(k->streamOwner)return (k->streamOwner->slotCount==0&&k->streamOwner->started())?0:k->streamOwner->configure(maxStreams,ringFrames,chunkFrames)?1:0;
    std::unique_ptr<grilla::StreamEngine> engine;
    try{engine=std::make_unique<grilla::StreamEngine>();}catch(...){return 0;}
    if(!engine->configure(maxStreams,ringFrames,chunkFrames))return 0;
    k->streamOwner=std::move(engine);
    k->streams.store(k->streamOwner.get(),std::memory_order_release);
    return 1;
}
int lg_stream_start(LGKernel *k,int threaded){
    if(!k||!k->streamOwner||(threaded!=0&&threaded!=1))return 0;
    return k->streamOwner->start(threaded==1)?1:0;
}
int lg_stream_stats(LGKernel *k,LGStreamStats *stats){
    if(!k||!stats)return 0;
    *stats=LGStreamStats{};
    const auto *e=k->streams.load(std::memory_order_acquire);
    if(!e)return 1;
    stats->underruns=e->underruns.load(std::memory_order_relaxed);stats->requests=e->requests.load(std::memory_order_relaxed);
    stats->bytesRead=e->bytesRead.load(std::memory_order_relaxed);stats->active=e->active.load(std::memory_order_relaxed);
    stats->peak=e->peak.load(std::memory_order_relaxed);
    const float worst=e->worstMarginMs.load(std::memory_order_relaxed);
    stats->worstMarginMs=std::isfinite(worst)?worst:0;
    return 1;
}
int lg_stream_debug(LGKernel *k,int readDelayMicroseconds,int failReads){
    if(!k||!k->streamOwner||readDelayMicroseconds<0||readDelayMicroseconds>10000000||(failReads!=0&&failReads!=1))return 0;
    k->streamOwner->debugDelayMicroseconds.store(readDelayMicroseconds,std::memory_order_relaxed);
    k->streamOwner->debugFailReads.store(failReads,std::memory_order_relaxed);
    return 1;
}
// 59 · Per-track expression, published under a sequence lock (one control writer).
int lg_track_expression(LGKernel *k,const LGTrackExpression *tracks,int count){
    if(!k||count<0||count>MaxTracks||(count>0&&!tracks))return 0;
    for(int t=0;t<count;t++){
        const auto &e=tracks[t];
        const float values[]={e.vibratoRateHz,e.vibratoCents,e.vibratoDelaySeconds,e.tremoloDB,e.legatoSeconds,e.attackSkipSeconds,e.portamentoSeconds,e.releaseGainDB,e.chokeFadeMs};
        const float low[]={0,0,0,0,0,0,0,-60,0},high[]={12,200,4,6,0.2f,0.2f,2,12,500};
        for(int i=0;i<9;i++)if(!std::isfinite(values[i])||values[i]<low[i]||values[i]>high[i])return 0;
        if(e.mono!=0&&e.mono!=1)return 0;
    }
    const uint32_t sequence=k->expressionSequence.load(std::memory_order_relaxed);
    k->expressionSequence.store(sequence+1,std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_release);
    for(int t=0;t<MaxTracks;t++){
        const LGTrackExpression e=t<count?tracks[t]:LGTrackExpression{};
        const float values[]={e.vibratoRateHz,e.vibratoCents,e.vibratoDelaySeconds,e.tremoloDB,e.legatoSeconds,e.attackSkipSeconds,e.portamentoSeconds,e.releaseGainDB,e.chokeFadeMs};
        for(int i=0;i<9;i++)k->expressionValues[size_t(t)][size_t(i)].store(values[i],std::memory_order_relaxed);
        k->expressionMono[size_t(t)].store(e.mono,std::memory_order_relaxed);
    }
    k->expressionSequence.store(sequence+2,std::memory_order_release);
    return 1;
}
// 65 · Per-track realism (lg_track_realism), published like the expression.
int lg_track_realism(LGKernel *k,const LGTrackRealism *tracks,int count){
    if(!k||count<0||count>MaxTracks||(count>0&&!tracks))return 0;
    for(int t=0;t<count;t++){
        const auto &r=tracks[t];
        const float values[]={r.width,r.keySpread,r.ensemble,r.borrow,r.damp},low[]={0,-1,0,0,0},high[]={1,1,1,4,2};
        for(int i=0;i<5;i++)if(!std::isfinite(values[i])||values[i]<low[i]||values[i]>high[i])return 0;
    }
    const uint32_t sequence=k->realismSequence.load(std::memory_order_relaxed);
    k->realismSequence.store(sequence+1,std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_release);
    for(int t=0;t<MaxTracks;t++){
        const LGTrackRealism r=t<count?tracks[t]:LGTrackRealism{};
        const float values[]={r.width,r.keySpread,r.ensemble,r.borrow,r.damp};
        for(int i=0;i<5;i++)k->realismValues[size_t(t)][size_t(i)].store(values[i],std::memory_order_relaxed);
    }
    k->realismSequence.store(sequence+2,std::memory_order_release);
    return 1;
}
// 59 · Per-note curves, staged for the music snapshot `revision` (one control writer).
int lg_note_curves(LGKernel *k,const LGNoteCurve *curves,int count,const LGCurvePoint *points,int pointCount,int revision){
    if(!k||count<0||count>LGKernel::MaxCurves||pointCount<0||pointCount>LGKernel::MaxCurvePoints||(count>0&&!curves)||(pointCount>0&&!points)||revision<0)return 0;
    for(int i=0;i<pointCount;i++){
        const auto &p=points[i];
        if(!std::isfinite(p.seconds)||p.seconds<0||p.seconds>3600||!std::isfinite(p.cents)||std::abs(p.cents)>2400||!std::isfinite(p.gainDB)||p.gainDB< -60||p.gainDB>12)return 0;
    }
    for(int i=0;i<count;i++){
        const auto &c=curves[i];
        if(c.track<0||c.track>=MaxTracks||c.tick<0||c.tick>SongTickLimit||c.pitch<0||c.pitch>127||c.first<0||c.count<0||c.first>pointCount-c.count)return 0;
        if(!std::isfinite(c.vibratoRateHz)||c.vibratoRateHz<0||c.vibratoRateHz>12||!std::isfinite(c.vibratoCents)||c.vibratoCents<0||c.vibratoCents>200||
           !std::isfinite(c.vibratoDelaySeconds)||c.vibratoDelaySeconds<0||c.vibratoDelaySeconds>4)return 0;
        for(int j=1;j<c.count;j++)if(points[c.first+j].seconds<points[c.first+j-1].seconds)return 0;
        if(i>0){const auto &p=curves[i-1];if(std::make_tuple(c.track,c.tick,c.pitch)<=std::make_tuple(p.track,p.tick,p.pitch))return 0;}
    }
    auto *store=k->curveStore.load(std::memory_order_acquire);
    if(!store){
        if(count==0)return 1;   // nothing was ever staged: nothing to clear
        try{k->curveOwner=std::make_unique<LGKernel::CurveStore>();}catch(...){return 0;}
        store=k->curveOwner.get();
        k->curveStore.store(store,std::memory_order_release);
    }
    // A free slot, else the waiting slot of the oldest revision (it can no longer be adopted).
    for(int attempt=0;attempt<8;attempt++){
        LGKernel::CurveSlot *chosen=nullptr;
        for(auto &slot:store->slots){int expected=0;if(slot.state.compare_exchange_strong(expected,1,std::memory_order_acq_rel)){chosen=&slot;break;}}
        if(!chosen){
            LGKernel::CurveSlot *oldest=nullptr;
            for(auto &slot:store->slots)if(slot.state.load(std::memory_order_acquire)==2&&(!oldest||slot.revision<oldest->revision))oldest=&slot;
            int expected=2;
            if(oldest&&oldest->state.compare_exchange_strong(expected,1,std::memory_order_acq_rel))chosen=oldest;
        }
        if(!chosen)continue;
        std::copy(curves,curves+count,chosen->curves.begin());
        std::copy(points,points+pointCount,chosen->points.begin());
        chosen->count=count;chosen->revision=revision;chosen->serial=k->curveSerial.fetch_add(1,std::memory_order_relaxed)+1;
        chosen->state.store(2,std::memory_order_release);
        return 1;
    }
    return 0;
}

// 60 · Audio tracks 2.0, take streams, monitor ring, live tune and vocoder slots, latency lab (group K).
int lg_audio_submit2(LGKernel *k,const LGAudioClip2 *clips,LGAudioBuffer *const *buffers,LGTakeFile *const *takes,int32_t count,const LGAudioLane *lanes,int32_t laneCount){
    return publishAudio(k,clips,buffers,takes,count,lanes,laneCount);
}
int lg_send_delay(LGKernel *k,int division,float feedback,float highCutHz){
    if(!k||(division!=0&&division!=1)||!std::isfinite(feedback)||feedback<0||feedback>0.7f||!std::isfinite(highCutHz)||highCutHz<200||highCutHz>20000)return 0;
    k->delayDivision.store(division,std::memory_order_relaxed);k->delayFeedback.store(feedback,std::memory_order_relaxed);k->delayHighCut.store(highCutHz,std::memory_order_relaxed);
    k->delaySerial.fetch_add(1,std::memory_order_release);
    return 1;
}
int lg_audio_lane_meter(LGKernel *k,int lane,LGLaneMeter *out){
    if(!out)return 0;
    *out={};
    if(!k||lane<0||lane>=MaxAudioLanes)return 0;
    const auto &m=k->laneMeters[size_t(lane)];
    out->peakL=m.peakL.load(std::memory_order_relaxed);out->peakR=m.peakR.load(std::memory_order_relaxed);
    out->compGainDB=m.comp.load(std::memory_order_relaxed);out->deessGainDB=m.deess.load(std::memory_order_relaxed);
    return 1;
}
int lg_monitor_config(LGKernel *k,int channels,int ringFrames){
    if(!k||(channels!=1&&channels!=2)||ringFrames<1024||ringFrames>65536||(ringFrames&(ringFrames-1))!=0)return 0;
    if(auto *ring=k->monitorRing.load(std::memory_order_acquire);ring&&ring->channels==channels&&int(ring->frames)==ringFrames)return 1;
    std::unique_ptr<MonitorRing> ring;
    try{
        ring=std::make_unique<MonitorRing>();
        ring->data.reset(new float[size_t(ringFrames)*size_t(channels)]());
        k->monitorRetired.reserve(k->monitorRetired.size()+1);
    }catch(...){return 0;}
    ring->channels=channels;ring->frames=uint32_t(ringFrames);ring->mask=uint32_t(ringFrames-1);
    // An older ring stays alive until the kernel goes (a render may still be reading it).
    if(k->monitorOwner)k->monitorRetired.push_back(std::move(k->monitorOwner));
    k->monitorOwner=std::move(ring);
    k->monitorRing.store(k->monitorOwner.get(),std::memory_order_release);
    return 1;
}
uint32_t lg_monitor_push(LGKernel *k,const float *const *channels,uint32_t channelCount,uint32_t frames,uint64_t hostTime){
    if(!k||!channels||channelCount==0||channelCount>32||frames==0||frames>65536)return 0;
    auto *ring=k->monitorRing.load(std::memory_order_acquire);
    if(!ring)return 0;
    const uint32_t used=std::min<uint32_t>(channelCount,2);
    for(uint32_t c=0;c<used;c++)if(!channels[c])return 0;
    const uint32_t count=std::min(frames,ring->frames),skip=frames-count;
    const uint64_t written=ring->written.load(std::memory_order_relaxed);
    float *data=ring->data.get();const int stride=ring->channels;
    for(uint32_t i=0;i<count;i++){
        float *out=data+size_t((written+i)&ring->mask)*size_t(stride);
        for(int c=0;c<stride;c++){const float value=channels[std::min<uint32_t>(uint32_t(c),used-1)][skip+i];out[c]=std::isfinite(value)?value:0.f;}
    }
    const uint32_t sequence=ring->pushSequence.load(std::memory_order_relaxed);
    ring->pushSequence.store(sequence+1,std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_release);
    ring->pushHost.store(hostTime,std::memory_order_relaxed);ring->pushFrame.store(written-skip,std::memory_order_relaxed);
    ring->pushSequence.store(sequence+2,std::memory_order_release);
    ring->written.store(written+count,std::memory_order_release);
    return count;
}
int lg_monitor_route(LGKernel *k,const LGMonitorRoute *route){
    if(!k)return 0;
    LGMonitorRoute value{};
    if(route){
        value=*route;
        if((value.enabled!=0&&value.enabled!=1)||value.lane<0||value.lane>=MaxAudioLanes||!std::isfinite(value.gainDB)||value.gainDB<-60||value.gainDB>12
           ||value.punchIn<-1||value.punchIn>SongTickLimit||value.punchOut<-1||value.punchOut>SongTickLimit||(value.punchIn>=0&&value.punchOut>=0&&value.punchOut<=value.punchIn)
           ||!std::isfinite(value.crossfadeMs)||value.crossfadeMs<0.5f||value.crossfadeMs>100||(value.hearLane!=0&&value.hearLane!=1))return 0;
        if(value.punchIn<0)value.punchOut=-1;
    }else{value.punchIn=value.punchOut=-1;value.crossfadeMs=10;}
    int index=-1;auto *slot=k->routeStaged.begin(index);
    if(!slot)return 0;
    *slot=value;k->routeStaged.publish(index);
    return 1;
}
int lg_monitor_stats(LGKernel *k,LGMonitorStats *out){
    if(!out)return 0;
    *out={};
    if(!k)return 0;
    out->cushionFrames=k->monitorCushionOut.load(std::memory_order_relaxed);out->underruns=k->monitorUnderruns.load(std::memory_order_relaxed);
    out->overruns=k->monitorOverruns.load(std::memory_order_relaxed);out->latencyMs=k->monitorLatency.load(std::memory_order_relaxed);
    return 1;
}
int lg_audio_tune(LGKernel *k,int lane,const LGLiveTune *tune){
    if(!k||lane<0||lane>=MaxAudioLanes)return 0;
    LGLiveTune value{};
    if(tune){
        value=*tune;
        const auto finite=[](float v){return std::isfinite(v);};
        if((value.enabled!=0&&value.enabled!=1)||(value.applyOnPlayback!=0&&value.applyOnPlayback!=1)||(value.applyOnMonitor!=0&&value.applyOnMonitor!=1)
           ||value.pitchClassMask<0||value.pitchClassMask>4095||(value.followChords!=0&&value.followChords!=1))return 0;
        // The ranges of LiveTune.hpp: retune 0...2000 ms (< 1 robot), minHz 0 (100) or 50...400, maxHz 0
        // (1000) or above minHz up to 1600, referenceHz 0 (440) or 400...480.
        if(value.enabled&&(!finite(value.retuneMs)||value.retuneMs<0||value.retuneMs>2000||!finite(value.keepVibrato)||value.keepVibrato<0||value.keepVibrato>1
           ||!finite(value.minHz)||(value.minHz!=0&&(value.minHz<50||value.minHz>400))||!finite(value.maxHz)||(value.maxHz!=0&&(value.maxHz<=value.minHz||value.maxHz>1600))
           ||!finite(value.formantSemitones)||value.formantSemitones<-12||value.formantSemitones>12||!finite(value.mix)||value.mix<0||value.mix>1
           ||!finite(value.referenceHz)||(value.referenceHz!=0&&(value.referenceHz<400||value.referenceHz>480))))return 0;
#if GRILLA_LIVE_TUNE
        if(value.enabled&&!k->tuneOwners[size_t(lane)]){
            // The insert's memory (about 0.45 MB) is allocated here, once per lane, never on the audio thread.
            std::unique_ptr<lgtune::LiveTune> insert;
            try{insert=std::make_unique<lgtune::LiveTune>();}catch(...){return 0;}
            if(!insert->init(k->sr,2))return 0;
            k->tuneOwners[size_t(lane)]=std::move(insert);
            k->tuneInserts[size_t(lane)].store(k->tuneOwners[size_t(lane)].get(),std::memory_order_release);
        }
#else
        if(value.enabled)return 0;
#endif
    }
    int index=-1;auto *slot=k->tuneStaged[size_t(lane)].begin(index);
    if(!slot)return 0;
    *slot=value;k->tuneStaged[size_t(lane)].publish(index);
    k->tuneControl[size_t(lane)]=value;
    return 1;
}
int lg_tune_chords(LGKernel *k,const LGTuneChord *chords,int count,int revision){
    if(!k||count<0||count>MaxTuneChords||(count>0&&!chords)||revision<0)return 0;
    for(int i=0;i<count;i++){
        const auto &c=chords[i];
        if(c.tick<0||c.tick>SongTickLimit||c.duration<=0||c.pitchClassMask<0||c.pitchClassMask>4095||(i>0&&c.tick<chords[i-1].tick))return 0;
    }
    for(int attempt=0;attempt<8;attempt++){
        TuneChordSlot *chosen=nullptr;
        for(auto &slot:k->chordSlots){int expected=0;if(slot.state.compare_exchange_strong(expected,1,std::memory_order_acq_rel)){chosen=&slot;break;}}
        if(!chosen){
            TuneChordSlot *oldest=nullptr;
            for(auto &slot:k->chordSlots)if(slot.state.load(std::memory_order_acquire)==2&&(!oldest||slot.revision<oldest->revision))oldest=&slot;
            int expected=2;
            if(oldest&&oldest->state.compare_exchange_strong(expected,1,std::memory_order_acq_rel))chosen=oldest;
        }
        if(!chosen)continue;
        std::copy(chords,chords+count,chosen->chords.begin());
        chosen->count=count;chosen->revision=revision;chosen->serial=k->chordSerial.fetch_add(1,std::memory_order_relaxed)+1;
        chosen->state.store(2,std::memory_order_release);
        return 1;
    }
    return 0;
}
int lg_tune_latency(LGKernel *k,int lane){
    if(!k||lane<0||lane>=MaxAudioLanes||!k->tuneControl[size_t(lane)].enabled)return 0;
#if GRILLA_LIVE_TUNE
    return lgtune::latencyFrames(k->sr,k->tuneControl[size_t(lane)].minHz);
#else
    return 0;
#endif
}
int lg_audio_vocoder(LGKernel *k,int lane,const LGVocoder *vocoder){
    if(!k||lane<0||lane>=MaxAudioLanes||(vocoder&&!grilla::vocoderValid(*vocoder)))return 0;
    int index=-1;auto *slot=k->vocoderStaged[size_t(lane)].begin(index);
    if(!slot)return 0;
    LGVocoder off{};
    grilla::vocoderDesign(vocoder?*vocoder:off,k->sr,*slot);
    k->vocoderStaged[size_t(lane)].publish(index);
    return 1;
}
namespace {
// The probe is defined once in LatencyProbe.hpp (group L) so the analysis matches exactly what plays.
int probeLength(int kind,double rate){return grilla::latency::probeLength(kind,rate);}
void probeWrite(int kind,double rate,float *out,int frames){for(int i=0;i<frames;i++)out[i]=float(grilla::latency::probeValue(kind,double(i)/rate,rate));}
}
int lg_probe_signal(int kind,double rate,float *out,int capacity){
    if((kind!=LG_PROBE_CHIRP&&kind!=LG_PROBE_CLICK)||!std::isfinite(rate))return 0;
    return grilla::latency::probeSignal(kind,rate,out,capacity);
}
int lg_latency_probe(LGKernel *k,int kind,float levelDB,int repeats,int intervalFrames){
    if(!k||(kind!=LG_PROBE_CHIRP&&kind!=LG_PROBE_CLICK)||!std::isfinite(levelDB)||levelDB<-60||levelDB>0||repeats<0||repeats>32)return 0;
    const int frames=probeLength(kind,k->sr);
    if(frames>ProbeMaxFrames||(repeats>0&&(intervalFrames<frames||intervalFrames>int(k->sr*10))))return 0;
    int index=-1;auto *slot=k->probeStaged.begin(index);
    if(!slot)return 0;
    slot->kind=kind;slot->repeats=repeats;slot->interval=intervalFrames;slot->length=frames;slot->level=std::pow(10.f,levelDB/20);
    probeWrite(kind,k->sr,slot->signal.data(),frames);
    k->probeCount.store(repeats,std::memory_order_relaxed);k->probeDone.store(0,std::memory_order_relaxed);
    k->probeStaged.publish(index);
    return 1;
}
int lg_latency_probe_read(LGKernel *k,LGProbeStamps *out){
    if(!out)return 0;
    *out={};
    if(!k)return 0;
    out->count=k->probeCount.load(std::memory_order_relaxed);
    const int done=std::min(32,k->probeDone.load(std::memory_order_acquire));
    out->done=done;
    for(int i=0;i<done;i++){out->frame[i]=k->probeFrameStamps[size_t(i)].load(std::memory_order_relaxed);out->hostTime[i]=k->probeHostStamps[size_t(i)].load(std::memory_order_relaxed);}
    return 1;
}
int lg_pad_at(LGKernel *k,int pad,int velocity,uint64_t touchHostTime){
    if(!k||pad<0||pad>15)return 0;
    Input input{pad,std::clamp(velocity,1,127),1,1,false};input.touch=touchHostTime;
    return enqueue(k,input);
}
int lg_touch_stamps(LGKernel *k,LGTouchStamp *out,int capacity){
    if(!k||!out||capacity<=0)return 0;
    const uint32_t written=k->touchWrite.load(std::memory_order_acquire);
    const int count=int(std::min<uint32_t>(std::min<uint32_t>(written,64),uint32_t(capacity)));
    for(int i=0;i<count;i++){
        const size_t at=(written-1-uint32_t(i))%64;
        out[i]={k->touchTouch[at].load(std::memory_order_relaxed),k->touchTrigger[at].load(std::memory_order_relaxed),k->touchFrame[at].load(std::memory_order_relaxed),k->touchPad[at].load(std::memory_order_relaxed)};
    }
    return count;
}
int lg_render_load(LGKernel *k,LGRenderLoad *out,int reset){
    if(!out)return 0;
    *out={};
    if(!k||(reset!=0&&reset!=1))return 0;
    out->blocks=k->loadBlocks.load(std::memory_order_relaxed);out->overBudget=k->loadOver.load(std::memory_order_relaxed);out->nearMiss=k->loadNear.load(std::memory_order_relaxed);
    out->worstRatio=k->loadWorst.load(std::memory_order_relaxed);out->meanRatio=k->loadMean.load(std::memory_order_relaxed);out->lastFrames=k->loadFrames.load(std::memory_order_relaxed);
    if(reset){
        k->loadReset.store(1,std::memory_order_release);
        k->loadBlocks.store(0,std::memory_order_relaxed);k->loadOver.store(0,std::memory_order_relaxed);k->loadNear.store(0,std::memory_order_relaxed);
        k->loadWorst.store(0,std::memory_order_relaxed);k->loadMean.store(0,std::memory_order_relaxed);
    }
    return 1;
}
int lg_low_latency(LGKernel *k,int enabled){
    if(!k||(enabled!=0&&enabled!=1))return 0;
    k->lowLatency.store(enabled,std::memory_order_relaxed);
    if(auto *e=k->streams.load(std::memory_order_acquire))e->fastPoll.store(enabled,std::memory_order_relaxed);
    return 1;
}
// Take streams in the stream engine (created here when lg_stream_config was not called).
int lg_take_stream_config(LGKernel *k,int slots,int ringFrames,int chunkFrames){
    if(!k)return 0;
    if(!k->streamOwner){
        std::unique_ptr<grilla::StreamEngine> engine;
        try{engine=std::make_unique<grilla::StreamEngine>();}catch(...){return 0;}
        if(!engine->configureTakes(slots,ringFrames,chunkFrames))return 0;
        engine->fastPoll.store(k->lowLatency.load(std::memory_order_relaxed),std::memory_order_relaxed);
        k->streamOwner=std::move(engine);
        k->streams.store(k->streamOwner.get(),std::memory_order_release);
        return 1;
    }
    return k->streamOwner->configureTakes(slots,ringFrames,chunkFrames)?1:0;
}
int lg_take_stream_stats(LGKernel *k,LGTakeStreamStats *stats){
    if(!k||!stats)return 0;
    *stats=LGTakeStreamStats{};
    const auto *e=k->streams.load(std::memory_order_acquire);
    if(!e)return 1;
    stats->underruns=e->takeUnderruns.load(std::memory_order_relaxed);stats->requests=e->takeRequests.load(std::memory_order_relaxed);
    stats->bytesRead=e->takeBytes.load(std::memory_order_relaxed);stats->primeWaits=e->primeWaits.load(std::memory_order_relaxed);
    stats->primeLate=e->primeLate.load(std::memory_order_relaxed);stats->active=e->takeActive.load(std::memory_order_relaxed);stats->peak=e->takePeak.load(std::memory_order_relaxed);
    return 1;
}

// MARK: - 61 · Hosted instruments, the tempo trim and the transport sample (GrillaHosted.h; group A)

int lg_hosted_attach(LGKernel *k,int32_t slot,uint64_t identity,int32_t latencyFrames,int32_t tailFrames,LGHostedRender render,void *context){
    if(!k||slot<0||slot>=LG_HOSTED_SLOTS||identity==0||!render||latencyFrames<0||latencyFrames>LG_HOSTED_MAX_LATENCY||tailFrames<0)return 0;
    return k->hosted?grilla::hosted::attach(k->hosted,slot,identity,latencyFrames,tailFrames,render,context):0;
}
int lg_hosted_detach(LGKernel *k,int32_t slot){return k&&k->hosted&&slot>=0&&slot<LG_HOSTED_SLOTS?grilla::hosted::detach(k->hosted,slot):0;}
int lg_hosted_released(LGKernel *k,int32_t slot){
    if(!k||slot<0||slot>=LG_HOSTED_SLOTS)return 0;
    return k->hosted?grilla::hosted::released(k->hosted,slot):1;
}
int lg_hosted_compensation(LGKernel *k){return k&&k->hosted?grilla::hosted::compensation(k->hosted):0;}
int lg_hosted_stats(LGKernel *k,int32_t slot,LGHostedStats *stats){
    if(!stats)return 0;
    *stats=LGHostedStats{};
    return k&&k->hosted&&slot>=0&&slot<LG_HOSTED_SLOTS?grilla::hosted::stats(k->hosted,slot,stats):0;
}
int lg_hosted_tracks(LGKernel *k,const uint64_t *identities,int32_t count){
    if(!k||count<0||count>MaxTracks||(count>0&&!identities))return 0;
    return k->hosted?grilla::hosted::tracks(k->hosted,identities,count):0;
}
// Exactly 1 is the classic tempo (ticksPerFrame × 1); 0.998…1.002 is adopted at the next block with a re-base.
int lg_tempo_trim(LGKernel *k,double ratio){
    if(!k||!(ratio==1.0||(ratio>=0.998&&ratio<=1.002)))return 0;
    k->tempoTrimTarget.store(ratio,std::memory_order_relaxed);return 1;
}
int lg_transport_sample(LGKernel *k,LGTransportSample *sample){
    if(!k||!sample)return 0;
    for(int attempt=0;attempt<64;attempt++){
        const uint32_t before=k->transportSequence.load(std::memory_order_acquire);
        if(before&1u)continue;
        LGTransportSample value{k->transportHost.load(std::memory_order_relaxed),k->transportTick.load(std::memory_order_relaxed),k->transportPlaying.load(std::memory_order_relaxed)};
        std::atomic_thread_fence(std::memory_order_acquire);
        if(k->transportSequence.load(std::memory_order_relaxed)==before){*sample=value;return 1;}
    }
    return 0;
}

// MARK: - 61 · Mastering 2.0 (GrillaMaster2.h; group M owns the stage in Master2.cpp)

int lg_master2(LGKernel *k,const LGMaster2 *settings){return lg_master2_at(k,settings,0);}
int lg_master2_at(LGKernel *k,const LGMaster2 *settings,int32_t revision){
    if(!k||!settings||revision<0)return 0;
    if(!k->master2)return settings->enabled==0?1:0;   // nothing to turn off
    return grilla::master2::set(k->master2,settings,revision);
}
int lg_master2_bypass(LGKernel *k,int bypass,float matchGainDB){
    if(!k||(bypass!=0&&bypass!=1)||!std::isfinite(matchGainDB))return 0;
    return k->master2?grilla::master2::bypass(k->master2,bypass,matchGainDB):0;
}
int lg_master2_mono(LGKernel *k,int mono){return k&&k->master2?grilla::master2::mono(k->master2,mono):0;}
// While mastering is enabled its true-peak stage replaces the limiter on the output (the limiter only runs on the classic copy).
int lg_master_latency(LGKernel *k){if(!k)return 0;const int stage=k->master2?grilla::master2::latency(k->master2):0;return stage>0?stage:lg_limiter_latency(k);}
int lg_master2_meter(LGKernel *k,LGMaster2Meter *meter){
    if(!k||!meter)return 0;
    if(!k->master2){*meter=LGMaster2Meter{};return 1;}
    return grilla::master2::meter(k->master2,meter);
}
