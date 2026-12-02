// 59 · Disk streaming (GrillaStream.h, architect A4). The kernel side (voice ↔ slot, the
// lg_stream_* entry points that need the kernel) lives in GrillaKernel.cpp.
#include "StreamEngine.hpp"
#include <algorithm>
#include <cerrno>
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
    if(slotCount<=0)return false;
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
        drain();
        std::this_thread::sleep_for(std::chrono::milliseconds(busy?2:10));
    }
    drain();
}
}
