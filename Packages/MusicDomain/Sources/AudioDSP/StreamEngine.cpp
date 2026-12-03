// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
// 59 · Disk streaming (GrillaStream.h, architect A4). The kernel side (voice ↔ slot, the
// lg_stream_* entry points that need the kernel) lives in GrillaKernel.cpp.
#include "StreamEngine.hpp"
#include <algorithm>
#include <cerrno>
#include <cmath>
#include <chrono>
#include <cstring>
#include <fcntl.h>
#include <new>
#include <sys/stat.h>
#include <unistd.h>
#if defined(__APPLE__)
#include <pthread.h>
#include <sys/qos.h>
#endif

extern "C" {
LGStreamFile *lg_stream_open(const char *path){
    if(!path||!*path)return nullptr;
    int flags=O_RDONLY;
#ifdef O_CLOEXEC
    flags|=O_CLOEXEC;
#endif
    const int descriptor=open(path,flags);
    if(descriptor<0)return nullptr;
    struct stat info{};
    if(fstat(descriptor,&info)!=0||!S_ISREG(info.st_mode)){close(descriptor);return nullptr;}
    auto *file=new(std::nothrow) LGStreamFile;
    if(!file){close(descriptor);return nullptr;}
    file->descriptor=descriptor;file->bytes=int64_t(info.st_size);
    return file;
}
void lg_stream_close(LGStreamFile *file){
    if(file&&file->references.fetch_sub(1,std::memory_order_acq_rel)==1){
        if(file->descriptor>=0)close(file->descriptor);
        delete file;
    }
}
}

namespace grilla {
namespace {
bool powerOfTwo(int value){return value>0&&(value&(value-1))==0;}
// pread until `bytes` are in or the file ends; false on an error or a short file.
bool readFully(int descriptor,void *target,size_t bytes,int64_t offset){
    auto *cursor=static_cast<unsigned char*>(target);
    while(bytes>0){
        const ssize_t got=pread(descriptor,cursor,bytes,off_t(offset));
        if(got<0){if(errno==EINTR)continue;return false;}
        if(got==0)return false;
        cursor+=got;bytes-=size_t(got);offset+=got;
    }
    return true;
}
bool littleEndian(){const uint16_t probe=1;unsigned char first;std::memcpy(&first,&probe,1);return first==1;}
}

StreamEngine::~StreamEngine(){stop();releaseAll();}

bool StreamEngine::configure(int count,int ring,int chunk){
    if(count<1||count>64||!powerOfTwo(ring)||!powerOfTwo(chunk)||ring<1024||ring>(1<<20)||chunk<256||chunk>ring/2)return false;
    if(slotCount>0)return count==slotCount&&ring==ringFrames&&chunk==chunkFrames;
    try{
        slots=std::make_unique<StreamSlot[]>(size_t(count));
        // Two channels of capacity per slot; left uninitialised (never read before it is filled).
        rings.reset(new int16_t[size_t(count)*size_t(ring)*2]);
    }catch(...){slots.reset();rings.reset();return false;}
    for(int i=0;i<count;i++)slots[size_t(i)].ring=rings.get()+size_t(i)*size_t(ring)*2;
    slotCount=count;ringFrames=ring;chunkFrames=chunk;
    return true;
}

bool StreamEngine::start(bool threaded){
    if(slotCount<=0&&takeSlots()<=0)return false;
    if(threaded){
        if(!running.load(std::memory_order_acquire)){
            running.store(true,std::memory_order_release);
            try{reader=std::thread([this]{run();});}catch(...){running.store(false);return false;}
        }
    }else stop();
    threadedMode.store(threaded,std::memory_order_release);
    isStarted.store(true,std::memory_order_release);
    return true;
}

void StreamEngine::stop(){
    running.store(false,std::memory_order_release);
    if(reader.joinable())reader.join();
    threadedMode.store(false,std::memory_order_release);
}

void StreamEngine::releaseAll(){
    drain();
    for(int i=0;i<slotCount;i++){
        auto &s=slots[size_t(i)];
        if(s.held){lg_sample_release(s.held);s.held=nullptr;}
        s.owner=-1;
    }
    const int count=takeSlots();
    for(int i=0;i<count;i++){
        auto &s=takes[size_t(i)];
        if(s.held){lg_take_close(s.held);s.held=nullptr;}
        s.used=false;
    }
}

uint32_t StreamEngine::post(int index,LGSampleBank *bank,LGStreamFile *file,int64_t fileOffset,int32_t first,int32_t frames,int32_t channels){
    auto &s=slots[size_t(index)];
    const uint32_t sequence=s.sequence.load(std::memory_order_relaxed);
    s.sequence.store(sequence+1,std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_release);
    const uint32_t tag=((sequence+2)>>1)&0xFFFFFFu;
    s.bank.store(bank,std::memory_order_relaxed);s.file.store(file,std::memory_order_relaxed);
    s.fileOffset.store(fileOffset,std::memory_order_relaxed);
    s.first.store(first,std::memory_order_relaxed);s.frames.store(frames,std::memory_order_relaxed);s.channels.store(channels,std::memory_order_relaxed);
    s.consumed.store(streamPack(tag,0),std::memory_order_relaxed);
    s.sequence.store(sequence+2,std::memory_order_release);
    s.tag=tag;s.held=bank;
    requests.fetch_add(1,std::memory_order_relaxed);
    return tag;
}

void StreamEngine::cancel(int index){
    auto &s=slots[size_t(index)];
    const uint32_t sequence=s.sequence.load(std::memory_order_relaxed);
    s.sequence.store(sequence+1,std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_release);
    s.bank.store(nullptr,std::memory_order_relaxed);s.file.store(nullptr,std::memory_order_relaxed);
    s.sequence.store(sequence+2,std::memory_order_release);
    if(s.held){
        // The filler releases the bank; a full queue (a stalled reader) leaks rather than frees here.
        const uint32_t w=releaseWrite.load(std::memory_order_relaxed),r=releaseRead.load(std::memory_order_acquire);
        if(w-r<ReleaseCapacity){releases[w%ReleaseCapacity]=s.held;releaseWrite.store(w+1,std::memory_order_release);}
        else leaked.fetch_add(1,std::memory_order_relaxed);
        s.held=nullptr;
    }
    s.owner=-1;
}

void StreamEngine::drain(){
    uint32_t r=releaseRead.load(std::memory_order_relaxed);
    const uint32_t w=releaseWrite.load(std::memory_order_acquire);
    while(r!=w){lg_sample_release(releases[r%ReleaseCapacity]);r++;}
    releaseRead.store(r,std::memory_order_release);
    uint32_t tr=takeReleaseRead.load(std::memory_order_relaxed);
    const uint32_t tw=takeReleaseWrite.load(std::memory_order_acquire);
    while(tr!=tw){lg_take_close(takeReleases[tr%ReleaseCapacity]);tr++;}
    takeReleaseRead.store(tr,std::memory_order_release);
}

// 60 · Take streams.
bool StreamEngine::configureTakes(int count,int ring,int chunk){
    if(count<1||count>64||!powerOfTwo(ring)||!powerOfTwo(chunk)||ring<1024||ring>(1<<20)||chunk<256||chunk>ring/2)return false;
    const int existing=takeSlots();
    if(existing>0)return count==existing&&ring==takeRingFrames&&chunk==takeChunkFrames;
    try{
        takes=std::make_unique<TakeSlot[]>(size_t(count));
        // Two channels of capacity per slot; left uninitialised (never read before it is filled).
        takeRings.reset(new float[size_t(count)*size_t(ring)*2]);
        takeScratch.reset(new unsigned char[size_t(chunk)*8]);
    }catch(...){takes.reset();takeRings.reset();takeScratch.reset();return false;}
    for(int i=0;i<count;i++)takes[size_t(i)].ring=takeRings.get()+size_t(i)*size_t(ring)*2;
    takeRingFrames=ring;takeChunkFrames=chunk;
    takeCount.store(count,std::memory_order_release);
    return true;
}

uint32_t StreamEngine::postTake(int index,LGTakeFile *file,int64_t first){
    auto &s=takes[size_t(index)];
    const uint32_t sequence=s.sequence.load(std::memory_order_relaxed);
    s.sequence.store(sequence+1,std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_release);
    const uint32_t tag=((sequence+2)>>1)&0xFFFFFFu;
    s.take.store(file,std::memory_order_relaxed);s.first.store(first,std::memory_order_relaxed);
    s.consumed.store(streamPack(tag,0),std::memory_order_relaxed);
    s.sequence.store(sequence+2,std::memory_order_release);
    s.tag=tag;s.held=file;s.start=first;s.avail=0;s.low=0;s.mark=0;s.used=true;
    takeRequests.fetch_add(1,std::memory_order_relaxed);
    return tag;
}

void StreamEngine::cancelTake(int index){
    auto &s=takes[size_t(index)];
    const uint32_t sequence=s.sequence.load(std::memory_order_relaxed);
    s.sequence.store(sequence+1,std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_release);
    s.take.store(nullptr,std::memory_order_relaxed);
    s.sequence.store(sequence+2,std::memory_order_release);
    if(s.held){
        // The filler closes the take; a full queue (a stalled reader) leaks rather than closes here.
        const uint32_t w=takeReleaseWrite.load(std::memory_order_relaxed),r=takeReleaseRead.load(std::memory_order_acquire);
        if(w-r<ReleaseCapacity){takeReleases[w%ReleaseCapacity]=s.held;takeReleaseWrite.store(w+1,std::memory_order_release);}
        else takeLeaked.fetch_add(1,std::memory_order_relaxed);
        s.held=nullptr;
    }
    s.used=false;
}

namespace {
// One sample of a CAF frame into float: Int16, Int24 (packed), Int32 or Float32, either byte order.
inline float takeSample(const unsigned char *p,int bits,bool isFloat,bool big){
    if(isFloat){
        const uint32_t word=big?(uint32_t(p[0])<<24)|(uint32_t(p[1])<<16)|(uint32_t(p[2])<<8)|p[3]:(uint32_t(p[3])<<24)|(uint32_t(p[2])<<16)|(uint32_t(p[1])<<8)|p[0];
        float value;std::memcpy(&value,&word,4);return std::isfinite(value)?value:0.f;
    }
    if(bits==16){const int16_t v=int16_t(big?(p[0]<<8)|p[1]:(p[1]<<8)|p[0]);return float(v)/32768.f;}
    if(bits==24){
        int32_t v=big?(int32_t(p[0])<<16)|(int32_t(p[1])<<8)|p[2]:(int32_t(p[2])<<16)|(int32_t(p[1])<<8)|p[0];
        if(v&0x800000)v-=0x1000000;
        return float(v)/8388608.f;
    }
    const int32_t v=int32_t(big?(uint32_t(p[0])<<24)|(uint32_t(p[1])<<16)|(uint32_t(p[2])<<8)|p[3]:(uint32_t(p[3])<<24)|(uint32_t(p[2])<<16)|(uint32_t(p[1])<<8)|p[0]);
    return float(double(v)/2147483648.0);
}
}

bool StreamEngine::serviceTake(TakeSlot &s){
    const uint32_t sequence=s.sequence.load(std::memory_order_acquire);
    if(sequence&1u)return true;
    auto *file=s.take.load(std::memory_order_relaxed);
    const int64_t first=s.first.load(std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_acquire);
    if(s.sequence.load(std::memory_order_relaxed)!=sequence)return true;
    if(!file)return false;
    const uint32_t tag=(sequence>>1)&0xFFFFFFu;
    if(tag!=s.fillTag){s.fillTag=tag;s.written=0;s.failed=false;}
    const auto &info=file->info;
    if(s.failed||first>=info.frames)return false;
    const uint64_t total=uint64_t(info.frames-first),ring=uint64_t(takeRingFrames),mask=ring-1;
    const int channels=info.channels,bytes=info.bits/8,frameBytes=channels*bytes;
    while(s.written<total){
        const uint64_t consumedValue=s.consumed.load(std::memory_order_acquire);
        const uint64_t consumed=streamTag(consumedValue)==tag?streamFrames(consumedValue):0;
        if(consumed>s.written){   // the audio thread moved past what was read (a stall): skip ahead
            s.written=std::min(consumed,total);
            s.filled.store(streamPack(tag,s.written),std::memory_order_release);
            continue;
        }
        const uint64_t count=std::min<uint64_t>(uint64_t(takeChunkFrames),total-s.written);
        if(ring-(s.written-consumed)<count)break;
        bool ok=debugFailReads.load(std::memory_order_relaxed)==0;
        if(ok)ok=readFully(file->descriptor,takeScratch.get(),size_t(count)*size_t(frameBytes),info.dataOffset+(first+int64_t(s.written))*frameBytes);
        if(ok){
            const unsigned char *p=takeScratch.get();
            for(uint64_t i=0;i<count;i++){
                float *out=s.ring+((s.written+i)&mask)*uint64_t(channels);
                for(int c=0;c<channels;c++,p+=bytes)out[c]=takeSample(p,info.bits,info.isFloat!=0,info.bigEndian!=0);
            }
        }
        // A request replaced during the read: discard what was read.
        if(s.sequence.load(std::memory_order_acquire)!=sequence)return true;
        if(!ok){s.failed=true;return false;}
        s.written+=count;
        s.filled.store(streamPack(tag,s.written),std::memory_order_release);
        takeBytes.fetch_add(count*uint64_t(frameBytes),std::memory_order_relaxed);
    }
    return s.written<total;
}

bool StreamEngine::service(StreamSlot &s){
    const uint32_t sequence=s.sequence.load(std::memory_order_acquire);
    if(sequence&1u)return true;
    auto *bank=s.bank.load(std::memory_order_relaxed);auto *file=s.file.load(std::memory_order_relaxed);
    const int64_t offset=s.fileOffset.load(std::memory_order_relaxed);
    const int32_t first=s.first.load(std::memory_order_relaxed),frames=s.frames.load(std::memory_order_relaxed),channels=s.channels.load(std::memory_order_relaxed);
    std::atomic_thread_fence(std::memory_order_acquire);
    if(s.sequence.load(std::memory_order_relaxed)!=sequence)return true;
    if(!bank||!file)return false;
    const uint32_t tag=(sequence>>1)&0xFFFFFFu;
    if(tag!=s.fillTag){s.fillTag=tag;s.written=0;s.failed=false;}
    if(s.failed||frames<=first)return false;
    const uint64_t total=uint64_t(frames-first),ring=uint64_t(ringFrames);
    const size_t frameBytes=size_t(channels)*sizeof(int16_t);
    while(s.written<total){
        const uint64_t consumedValue=s.consumed.load(std::memory_order_acquire);
        const uint64_t consumed=streamTag(consumedValue)==tag?std::min(streamFrames(consumedValue),s.written):0;
        const uint64_t count=std::min<uint64_t>(uint64_t(chunkFrames),total-s.written);
        if(ring-(s.written-consumed)<count)break;
        const uint64_t at=s.written&(ring-1);
        bool ok=debugFailReads.load(std::memory_order_relaxed)==0;
        if(ok)ok=readFully(file->descriptor,s.ring+at*uint64_t(channels),size_t(count)*frameBytes,offset+int64_t(uint64_t(first)+s.written)*int64_t(frameBytes));
        if(ok&&!littleEndian()){
            auto *p=reinterpret_cast<uint16_t*>(s.ring+at*uint64_t(channels));
            for(uint64_t i=0;i<count*uint64_t(channels);i++)p[i]=uint16_t((p[i]>>8)|(p[i]<<8));
        }
        // A request replaced during the read: discard what was read.
        if(s.sequence.load(std::memory_order_acquire)!=sequence)return true;
        if(!ok){s.failed=true;return false;}
        s.written+=count;
        s.filled.store(streamPack(tag,s.written),std::memory_order_release);
        bytesRead.fetch_add(count*frameBytes,std::memory_order_relaxed);
    }
    return s.written<total;
}

void StreamEngine::fillNow(int index,uint32_t tag,uint64_t consumed){
    consume(index,tag,consumed);
    service(slots[size_t(index)]);
}

void StreamEngine::run(){
#if defined(__APPLE__)
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE,0);
#endif
    while(running.load(std::memory_order_acquire)){
        const int delay=debugDelayMicroseconds.load(std::memory_order_relaxed);
        if(delay>0)std::this_thread::sleep_for(std::chrono::microseconds(delay));
        bool busy=false;
        for(int i=0;i<slotCount;i++)busy|=service(slots[size_t(i)]);
        const int takeCountNow=takeSlots();
        for(int i=0;i<takeCountNow;i++)busy|=serviceTake(takes[size_t(i)]);
        drain();
        std::this_thread::sleep_for(std::chrono::microseconds(busy?(fastPoll.load(std::memory_order_relaxed)?1000:2000):10000));
    }
    drain();
}
}
