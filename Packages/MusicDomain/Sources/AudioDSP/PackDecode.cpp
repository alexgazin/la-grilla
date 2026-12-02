// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
// 59 · Full packs on disk (GrillaPack.h, architect A4): FLAC + zone JSON → page-aligned Int16
// .lgs3 cache, the PCM writer for PCM decoded elsewhere (AAC on the iPhone), the launch check and
// the loader that opens a cache as a streamed LGS3 bank. Control or background thread only.
//
// .lgs3 v1, little-endian:
//   header (64 bytes): "LGS3", u32 version 1, rate, channels, zoneCount, headFrames, flags,
//     tableOffset (64), u64 pcmFrames (Σ zone frames), residentFrames (Σ resident), fileBytes,
//     u32 FNV-1a of the header's first 56 bytes and the table, u32 reserved;
//   zone table at 64, 64 bytes per zone: i32 pitch, velocityTop, variant, kind, offset (resident
//     frames before it), frames, residentFrames, loopStart, loopEnd, f32 tuneCents, gainDB,
//     i64 fileOffset (4 KiB aligned), 12 reserved bytes;
//   Int16 PCM, interleaved L R when stereo, every zone starting on a 4 KiB boundary.
#include "GrillaPack.h"
#include "GrillaStream.h"
#include "StreamEngine.hpp"
#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <limits>
#include <new>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <utility>
#include <vector>

#if defined(__clang__)
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Weverything"
#elif defined(__GNUC__)
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wall"
#pragma GCC diagnostic ignored "-Wextra"
#endif
#define DR_FLAC_IMPLEMENTATION
#define DR_FLAC_NO_OGG
#define DR_FLAC_NO_WCHAR
#include "ThirdParty/dr_flac.h"
#if defined(__clang__)
#pragma clang diagnostic pop
#elif defined(__GNUC__)
#pragma GCC diagnostic pop
#endif

namespace {
constexpr uint32_t Version=1,HeaderBytes=64,EntryBytes=64,Page=4096;
constexpr int32_t MaxZones=4096,WriterFlags=LG_V3_RINGS_OUT|LG_V3_HERMITE|LG_V3_KIT|LG_V3_STREAMED|LG_V3_STEREO;

bool littleEndian(){const uint16_t probe=1;unsigned char first;std::memcpy(&first,&probe,1);return first==1;}
int64_t alignUp(int64_t value){return (value+Page-1)/Page*Page;}

// Incremental SHA-256 (FIPS 180-4).
class Sha256 {
public:
    void add(const uint8_t *data,size_t count){
        total+=count;
        while(count>0){
            const size_t take=std::min(count,size_t(64)-used);
            std::memcpy(buffer+used,data,take);used+=take;data+=take;count-=take;
            if(used==64){block(buffer);used=0;}
        }
    }
    void hex(char out[65]){
        const uint64_t bits=total*8;uint8_t pad[72]={0x80};
        const size_t padding=(used<56?56:120)-used;add(pad,padding);
        uint8_t length[8];for(int i=0;i<8;i++)length[i]=uint8_t(bits>>(56-8*i));add(length,8);
        static const char digits[]="0123456789abcdef";
        for(int i=0;i<32;i++){const uint8_t b=uint8_t(state[i/4]>>(24-8*(i%4)));out[2*i]=digits[b>>4];out[2*i+1]=digits[b&15];}
        out[64]=0;
    }
private:
    static uint32_t rotate(uint32_t x,int n){return (x>>n)|(x<<(32-n));}
    void block(const uint8_t *bytes){
        static constexpr uint32_t k[64]={0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
        uint32_t w[64];
        for(int i=0;i<16;i++)w[i]=(uint32_t(bytes[4*i])<<24)|(uint32_t(bytes[4*i+1])<<16)|(uint32_t(bytes[4*i+2])<<8)|bytes[4*i+3];
        for(int i=16;i<64;i++){const uint32_t x=w[i-15],y=w[i-2];w[i]=w[i-16]+(rotate(x,7)^rotate(x,18)^(x>>3))+w[i-7]+(rotate(y,17)^rotate(y,19)^(y>>10));}
        uint32_t a=state[0],b=state[1],c=state[2],d=state[3],e=state[4],f=state[5],g=state[6],h=state[7];
        for(int i=0;i<64;i++){
            const uint32_t first=h+(rotate(e,6)^rotate(e,11)^rotate(e,25))+((e&f)^((~e)&g))+k[i]+w[i];
            const uint32_t second=(rotate(a,2)^rotate(a,13)^rotate(a,22))+((a&b)^(a&c)^(b&c));
            h=g;g=f;f=e;e=d+first;d=c;c=b;b=a;a=first+second;
        }
        state[0]+=a;state[1]+=b;state[2]+=c;state[3]+=d;state[4]+=e;state[5]+=f;state[6]+=g;state[7]+=h;
    }
    uint32_t state[8]={0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
    uint8_t buffer[64]={};size_t used=0;uint64_t total=0;
};

uint32_t fnv(uint32_t hash,const uint8_t *data,size_t count){for(size_t i=0;i<count;i++){hash^=data[i];hash*=16777619u;}return hash;}
void put32(uint8_t *p,uint32_t v){for(int i=0;i<4;i++)p[i]=uint8_t(v>>(8*i));}
void put64(uint8_t *p,uint64_t v){for(int i=0;i<8;i++)p[i]=uint8_t(v>>(8*i));}
uint32_t get32(const uint8_t *p){uint32_t v=0;for(int i=0;i<4;i++)v|=uint32_t(p[i])<<(8*i);return v;}
uint64_t get64(const uint8_t *p){uint64_t v=0;for(int i=0;i<8;i++)v|=uint64_t(p[i])<<(8*i);return v;}
void putFloat(uint8_t *p,float f){uint32_t v;std::memcpy(&v,&f,4);put32(p,v);}
float getFloat(const uint8_t *p){const uint32_t v=get32(p);float f;std::memcpy(&f,&v,4);return f;}

bool writeFully(int descriptor,const void *data,size_t bytes,int64_t offset){
    auto *cursor=static_cast<const unsigned char*>(data);
    while(bytes>0){
        const ssize_t put=pwrite(descriptor,cursor,bytes,off_t(offset));
        if(put<0){if(errno==EINTR)continue;return false;}
        if(put==0)return false;
        cursor+=put;bytes-=size_t(put);offset+=put;
    }
    return true;
}
bool readFully(int descriptor,void *data,size_t bytes,int64_t offset){
    auto *cursor=static_cast<unsigned char*>(data);
    while(bytes>0){
        const ssize_t got=pread(descriptor,cursor,bytes,off_t(offset));
        if(got<0){if(errno==EINTR)continue;return false;}
        if(got==0)return false;
        cursor+=got;bytes-=size_t(got);offset+=got;
    }
    return true;
}

void encodeZone(uint8_t *p,const LGSampleZone3 &z){
    std::memset(p,0,EntryBytes);
    const int32_t ints[9]={z.pitch,z.velocityTop,z.variant,z.kind,z.offset,z.frames,z.residentFrames,z.loopStart,z.loopEnd};
    for(int i=0;i<9;i++)put32(p+4*i,uint32_t(ints[i]));
    putFloat(p+36,z.tuneCents);putFloat(p+40,z.gainDB);put64(p+44,uint64_t(z.fileOffset));
}
LGSampleZone3 decodeZone(const uint8_t *p){
    LGSampleZone3 z{};
    int32_t *ints[9]={&z.pitch,&z.velocityTop,&z.variant,&z.kind,&z.offset,&z.frames,&z.residentFrames,&z.loopStart,&z.loopEnd};
    for(int i=0;i<9;i++)*ints[i]=int32_t(get32(p+4*i));
    z.tuneCents=getFloat(p+36);z.gainDB=getFloat(p+40);z.fileOffset=int64_t(get64(p+44));
    return z;
}
}

// MARK: - Writer

struct LGPackWriter {
    std::string finalPath,tempPath;
    int descriptor=-1;
    int32_t rate=0,channels=1,zoneCount=0,headFrames=0,flags=0;
    std::vector<LGSampleZone3> zones;
    int64_t position=0,zoneWritten=0,residentTotal=0;
    Sha256 hash;
    std::vector<int16_t> swapped;
};

namespace {
void discard(LGPackWriter *w){
    if(!w)return;
    if(w->descriptor>=0)close(w->descriptor);
    if(!w->tempPath.empty())unlink(w->tempPath.c_str());
    delete w;
}
// Field checks of one zone as the writer sees it (the full table is checked by the kernel at end).
bool zoneFields(const LGPackWriter &w,const LGSampleZone3 &z){
    const bool kit=(w.flags&LG_V3_KIT)!=0;
    if(z.pitch<0||z.pitch>(kit?15:127)||z.velocityTop<1||z.velocityTop>127||z.variant<0||z.variant>15||(z.kind!=LG_ZONE_NOTE&&z.kind!=LG_ZONE_RELEASE))return false;
    if(z.frames<32||int64_t(z.frames)>int64_t(w.rate)*60||z.loopStart<0||z.loopEnd<0)return false;
    if(!std::isfinite(z.tuneCents)||std::abs(z.tuneCents)>2400||!std::isfinite(z.gainDB)||std::abs(z.gainDB)>12)return false;
    if(z.loopStart>0){
        if(w.flags&LG_V3_RINGS_OUT)return false;
        const int32_t end=z.loopEnd>0?z.loopEnd:z.frames;
        if(end>z.frames||end<1025||z.loopStart>end-1024)return false;
    }else if(z.loopEnd!=0)return false;
    return true;
}
}

extern "C" {
LGPackWriter *lg_pack_write_begin(const char *outPath,int32_t rate,int32_t channels,int32_t zoneCount,int32_t headMs,int32_t flags){
    if(!outPath||!*outPath||rate<8000||rate>96000||(channels!=1&&channels!=2)||zoneCount<1||zoneCount>MaxZones||headMs<1||headMs>60000||(flags&~WriterFlags))return nullptr;
    auto *w=new(std::nothrow) LGPackWriter;
    if(!w)return nullptr;
    try{
        w->finalPath=outPath;w->tempPath=w->finalPath+".partial-XXXXXX";
        std::vector<char> name(w->tempPath.begin(),w->tempPath.end());name.push_back(0);
        w->descriptor=mkstemp(name.data());
        if(w->descriptor<0){w->tempPath.clear();delete w;return nullptr;}
        w->tempPath=name.data();
        w->zones.reserve(size_t(zoneCount));
    }catch(...){discard(w);return nullptr;}
    w->rate=rate;w->channels=channels;w->zoneCount=zoneCount;
    w->headFrames=std::max<int32_t>(32,int32_t(int64_t(rate)*headMs/1000));
    w->flags=(flags&(LG_V3_RINGS_OUT|LG_V3_HERMITE|LG_V3_KIT))|(channels==2?LG_V3_STEREO:0);
    w->position=alignUp(int64_t(HeaderBytes)+int64_t(EntryBytes)*zoneCount);
    return w;
}

int lg_pack_write_zone(LGPackWriter *w,const LGSampleZone3 *zone,const int16_t *pcm,int32_t frames,int32_t channels){
    if(!w||channels!=w->channels||frames<0||(frames>0&&!pcm))return 0;
    if(zone){
        if(!w->zones.empty()&&w->zoneWritten!=w->zones.back().frames)return 0;   // the previous zone is short
        if(int32_t(w->zones.size())>=w->zoneCount||!zoneFields(*w,*zone))return 0;
        LGSampleZone3 z=*zone;
        const bool resident=int64_t(z.frames)<=int64_t(w->rate)||z.loopStart>0;
        z.residentFrames=resident?z.frames:std::min(z.frames,w->headFrames);
        if(w->residentTotal+z.residentFrames>std::numeric_limits<int32_t>::max())return 0;
        z.offset=int32_t(w->residentTotal);
        w->position=alignUp(w->position);z.fileOffset=w->position;
        w->residentTotal+=z.residentFrames;
        try{w->zones.push_back(z);}catch(...){return 0;}
        w->zoneWritten=0;
    }else if(w->zones.empty())return 0;
    const auto &current=w->zones.back();
    if(w->zoneWritten+frames>current.frames)return 0;
    if(frames==0)return 1;
    const size_t samples=size_t(frames)*size_t(channels),bytes=samples*sizeof(int16_t);
    const int16_t *data=pcm;
    if(!littleEndian()){
        try{w->swapped.assign(pcm,pcm+samples);}catch(...){return 0;}
        for(auto &s:w->swapped){const uint16_t u=uint16_t(s);s=int16_t(uint16_t((u>>8)|(u<<8)));}
        data=w->swapped.data();
    }
    if(!writeFully(w->descriptor,data,bytes,w->position))return 0;
    w->hash.add(reinterpret_cast<const uint8_t*>(data),bytes);
    w->position+=int64_t(bytes);w->zoneWritten+=frames;
    return 1;
}

int lg_pack_write_end(LGPackWriter *w,char pcmSha256Hex[65]){
    if(pcmSha256Hex)pcmSha256Hex[0]=0;
    if(!w)return 0;
    if(!pcmSha256Hex||int32_t(w->zones.size())!=w->zoneCount||w->zoneWritten!=w->zones.back().frames){discard(w);return 0;}
    int32_t flags=w->flags;uint64_t pcmFrames=0;
    for(const auto &z:w->zones){pcmFrames+=uint64_t(z.frames);if(z.residentFrames<z.frames)flags|=LG_V3_STREAMED;}
    // The kernel's own rules (ordering, layers, variants): a cache that is written always loads.
    if(!grilla::checkZones3(w->rate,w->zones.data(),w->zoneCount,int32_t(w->residentTotal),flags)){discard(w);return 0;}
    std::vector<uint8_t> head;
    try{head.assign(size_t(HeaderBytes)+size_t(EntryBytes)*size_t(w->zoneCount),0);}catch(...){discard(w);return 0;}
    std::memcpy(head.data(),"LGS3",4);
    put32(&head[4],Version);put32(&head[8],uint32_t(w->rate));put32(&head[12],uint32_t(w->channels));put32(&head[16],uint32_t(w->zoneCount));
    put32(&head[20],uint32_t(w->headFrames));put32(&head[24],uint32_t(flags));put32(&head[28],HeaderBytes);
    put64(&head[32],pcmFrames);put64(&head[40],uint64_t(w->residentTotal));put64(&head[48],uint64_t(w->position));
    for(int32_t i=0;i<w->zoneCount;i++)encodeZone(&head[size_t(HeaderBytes)+size_t(EntryBytes)*size_t(i)],w->zones[size_t(i)]);
    uint32_t check=fnv(2166136261u,head.data(),56);check=fnv(check,head.data()+HeaderBytes,head.size()-HeaderBytes);put32(&head[56],check);
    const bool ok=ftruncate(w->descriptor,off_t(w->position))==0&&writeFully(w->descriptor,head.data(),head.size(),0)&&fsync(w->descriptor)==0;
    if(!ok){discard(w);return 0;}
    close(w->descriptor);w->descriptor=-1;
    if(rename(w->tempPath.c_str(),w->finalPath.c_str())!=0){discard(w);return 0;}
    w->tempPath.clear();
    w->hash.hex(pcmSha256Hex);
    delete w;
    return 1;
}

void lg_pack_write_cancel(LGPackWriter *w){discard(w);}
}

// MARK: - Check and load

namespace {
struct Cache {LGPackInfo info{};std::vector<LGSampleZone3> zones;int64_t residentFrames=0;};
bool readCache(int descriptor,Cache &cache){
    struct stat st{};
    if(fstat(descriptor,&st)!=0||!S_ISREG(st.st_mode)||st.st_size<int64_t(HeaderBytes))return false;
    uint8_t header[HeaderBytes];
    if(!readFully(descriptor,header,HeaderBytes,0)||std::memcmp(header,"LGS3",4)!=0)return false;
    auto &info=cache.info;
    info.version=int32_t(get32(header+4));info.rate=int32_t(get32(header+8));info.channels=int32_t(get32(header+12));info.zoneCount=int32_t(get32(header+16));
    info.headFrames=int32_t(get32(header+20));info.flags=int32_t(get32(header+24));
    info.pcmFrames=int64_t(get64(header+32));cache.residentFrames=int64_t(get64(header+40));info.fileBytes=int64_t(get64(header+48));
    if(uint32_t(info.version)!=Version||get32(header+28)!=HeaderBytes||info.rate<8000||info.rate>96000||(info.channels!=1&&info.channels!=2)||
       info.zoneCount<1||info.zoneCount>MaxZones||(info.flags&~WriterFlags)||((info.flags&LG_V3_STEREO)!=0)!=(info.channels==2)||
       info.fileBytes!=int64_t(st.st_size)||cache.residentFrames<1||cache.residentFrames>std::numeric_limits<int32_t>::max())return false;
    std::vector<uint8_t> table;
    try{table.resize(size_t(EntryBytes)*size_t(info.zoneCount));cache.zones.resize(size_t(info.zoneCount));}catch(...){return false;}
    if(!readFully(descriptor,table.data(),table.size(),HeaderBytes))return false;
    uint32_t check=fnv(2166136261u,header,56);check=fnv(check,table.data(),table.size());
    if(check!=get32(header+56))return false;
    const int64_t frameBytes=int64_t(info.channels)*2,pcmStart=alignUp(int64_t(HeaderBytes)+int64_t(EntryBytes)*info.zoneCount);
    int64_t frames=0,resident=0;
    for(int32_t i=0;i<info.zoneCount;i++){
        auto &z=cache.zones[size_t(i)];z=decodeZone(&table[size_t(EntryBytes)*size_t(i)]);
        if(z.frames<32||z.residentFrames<1||z.residentFrames>z.frames||z.offset!=resident||z.fileOffset<pcmStart||z.fileOffset%Page!=0||
           z.fileOffset+int64_t(z.frames)*frameBytes>info.fileBytes)return false;
        frames+=z.frames;resident+=z.residentFrames;
    }
    return frames==info.pcmFrames&&resident==cache.residentFrames;
}
}

extern "C" {
int lg_pack_check(const char *path,LGPackInfo *info){
    if(info)*info=LGPackInfo{};
    if(!path||!info)return 0;
    const int descriptor=open(path,O_RDONLY);
    if(descriptor<0)return 0;
    Cache cache;
    const bool ok=readCache(descriptor,cache);
    close(descriptor);
    if(!ok)return 0;
    *info=cache.info;
    return 1;
}

LGSampleBank *lg_pack_load(const char *path,int32_t flags){
    if(!path||(flags&~(LG_V3_HERMITE|LG_V3_KIT)))return nullptr;
    const int descriptor=open(path,O_RDONLY);
    if(descriptor<0)return nullptr;
    Cache cache;
    if(!readCache(descriptor,cache)){close(descriptor);return nullptr;}
    int32_t bankFlags=cache.info.flags|flags;
    bool streamed=false;for(const auto &z:cache.zones)streamed|=z.residentFrames<z.frames;
    if(streamed)bankFlags|=LG_V3_STREAMED;else bankFlags&=~LG_V3_STREAMED;
    int16_t *pcm=nullptr;
    LGSampleBank *bank=lg_sample_alloc_v3(cache.info.rate,cache.zones.data(),cache.info.zoneCount,int32_t(cache.residentFrames),bankFlags,&pcm);
    if(!bank){close(descriptor);return nullptr;}
    const int channels=cache.info.channels;bool ok=true;
    for(const auto &z:cache.zones){
        int16_t *target=pcm+size_t(z.offset)*size_t(channels);
        const size_t samples=size_t(z.residentFrames)*size_t(channels);
        if(!readFully(descriptor,target,samples*sizeof(int16_t),z.fileOffset)){ok=false;break;}
        if(!littleEndian())for(size_t i=0;i<samples;i++){const uint16_t u=uint16_t(target[i]);target[i]=int16_t(uint16_t((u>>8)|(u<<8)));}
    }
    close(descriptor);
    if(ok&&streamed){
        LGStreamFile *file=lg_stream_open(path);
        ok=file&&lg_sample_attach_stream(bank,file);
        lg_stream_close(file);
    }
    if(!ok||!lg_sample_seal(bank)){lg_sample_release(bank);return nullptr;}
    return bank;
}
}

// MARK: - FLAC + zone JSON

namespace {
struct Json {
    enum Kind {Null,Bool,Number,String,Array,Object} kind=Null;
    double number=0;bool boolean=false;std::string text;
    std::vector<Json> items;std::vector<std::pair<std::string,Json>> fields;
    const Json *get(const char *key) const {
        if(kind!=Object)return nullptr;
        for(const auto &f:fields)if(f.first==key)return &f.second;
        return nullptr;
    }
};
class JsonParser {
public:
    JsonParser(const char *begin,const char *end):p(begin),e(end){}
    bool parse(Json &out){space();if(!value(out,0))return false;space();return p==e;}
private:
    const char *p,*e;
    void space(){while(p<e&&(*p==' '||*p=='\n'||*p=='\r'||*p=='\t'))p++;}
    bool literal(const char *word){const size_t n=std::strlen(word);if(size_t(e-p)<n||std::memcmp(p,word,n)!=0)return false;p+=n;return true;}
    bool string(std::string &out){
        if(p>=e||*p!='"')return false;
        p++;
        while(p<e&&*p!='"'){
            char c=*p++;
            if(c=='\\'){
                if(p>=e)return false;
                c=*p++;
                switch(c){
                case '"':case '\\':case '/':out.push_back(c);break;
                case 'b':out.push_back('\b');break;case 'f':out.push_back('\f');break;case 'n':out.push_back('\n');break;
                case 'r':out.push_back('\r');break;case 't':out.push_back('\t');break;
                case 'u':{
                    if(e-p<4)return false;
                    unsigned code=0;
                    for(int i=0;i<4;i++){const char h=*p++;code<<=4;if(h>='0'&&h<='9')code|=unsigned(h-'0');else if(h>='a'&&h<='f')code|=unsigned(h-'a'+10);else if(h>='A'&&h<='F')code|=unsigned(h-'A'+10);else return false;}
                    // Keys and values the decoder reads are ASCII; other code points are kept as UTF-8.
                    if(code<0x80)out.push_back(char(code));
                    else if(code<0x800){out.push_back(char(0xC0|(code>>6)));out.push_back(char(0x80|(code&63)));}
                    else{out.push_back(char(0xE0|(code>>12)));out.push_back(char(0x80|((code>>6)&63)));out.push_back(char(0x80|(code&63)));}
                    break;}
                default:return false;
                }
            }else if(static_cast<unsigned char>(c)<0x20)return false;
            else out.push_back(c);
        }
        if(p>=e)return false;
        p++;return true;
    }
    bool value(Json &out,int depth){
        if(depth>64||p>=e)return false;
        const char c=*p;
        if(c=='{'){
            out.kind=Json::Object;p++;space();
            if(p<e&&*p=='}'){p++;return true;}
            while(true){
                std::string key;space();if(!string(key))return false;
                space();if(p>=e||*p!=':')return false;
                p++;space();
                Json item;if(!value(item,depth+1))return false;
                out.fields.emplace_back(std::move(key),std::move(item));
                space();if(p>=e)return false;
                if(*p==','){p++;continue;}
                if(*p=='}'){p++;return true;}
                return false;
            }
        }
        if(c=='['){
            out.kind=Json::Array;p++;space();
            if(p<e&&*p==']'){p++;return true;}
            while(true){
                space();Json item;if(!value(item,depth+1))return false;
                out.items.push_back(std::move(item));
                space();if(p>=e)return false;
                if(*p==','){p++;continue;}
                if(*p==']'){p++;return true;}
                return false;
            }
        }
        if(c=='"'){out.kind=Json::String;return string(out.text);}
        if(literal("true")){out.kind=Json::Bool;out.boolean=true;return true;}
        if(literal("false")){out.kind=Json::Bool;out.boolean=false;return true;}
        if(literal("null")){out.kind=Json::Null;return true;}
        const char *start=p;
        if(p<e&&(*p=='-'||*p=='+'))p++;
        while(p<e&&((*p>='0'&&*p<='9')||*p=='.'||*p=='e'||*p=='E'||*p=='-'||*p=='+'))p++;
        if(p==start)return false;
        const std::string number(start,p);char *end=nullptr;
        out.number=std::strtod(number.c_str(),&end);
        if(!end||*end!=0||!std::isfinite(out.number))return false;
        out.kind=Json::Number;return true;
    }
};
bool readText(const char *path,std::string &out){
    const int descriptor=open(path,O_RDONLY);
    if(descriptor<0)return false;
    struct stat st{};
    if(fstat(descriptor,&st)!=0||st.st_size<2||st.st_size>(64<<20)){close(descriptor);return false;}
    try{out.resize(size_t(st.st_size));}catch(...){close(descriptor);return false;}
    const bool ok=readFully(descriptor,&out[0],out.size(),0);
    close(descriptor);return ok;
}
// An integer field (whole number within int32), `fallback` when absent.
bool integer(const Json &object,const char *key,int64_t fallback,int64_t &out){
    const Json *v=object.get(key);
    if(!v){out=fallback;return true;}
    if(v->kind!=Json::Number||v->number!=std::floor(v->number)||std::abs(v->number)>9.0e15)return false;
    out=int64_t(v->number);return true;
}
bool decimal(const Json &object,const char *key,double &out){
    const Json *v=object.get(key);
    if(!v){out=0;return true;}
    if(v->kind!=Json::Number)return false;
    out=v->number;return true;
}
bool flag(const Json &root,const char *key){const Json *v=root.get(key);return v&&v->kind==Json::Bool&&v->boolean;}
}

extern "C" int lg_pack_decode(const char *flacPath,const char *zoneJSONPath,const char *outPath,int headMs,char pcmSha256Hex[65]){
    if(pcmSha256Hex)pcmSha256Hex[0]=0;
    if(!flacPath||!zoneJSONPath||!outPath||!pcmSha256Hex)return 0;
    std::string text;Json root;
    try{
        if(!readText(zoneJSONPath,text))return 0;
        JsonParser parser(text.data(),text.data()+text.size());
        if(!parser.parse(root)||root.kind!=Json::Object)return 0;
    }catch(...){return 0;}
    const Json *zones=root.get("zones");
    if(!zones||zones->kind!=Json::Array||zones->items.empty()||zones->items.size()>size_t(MaxZones))return 0;
    int32_t flags=0;
    // The pipeline's tables carry the LG_V3_* bits as "flags" (1 rings out, 2 Hermite, 4 kit, 16
    // stereo); stereo and streaming are decided by the FLAC and the writer.
    if(const Json *bits=root.get("flags");bits){
        if(bits->kind!=Json::Number||bits->number!=std::floor(bits->number)||bits->number<0||bits->number>31)return 0;
        flags|=int32_t(bits->number)&(LG_V3_RINGS_OUT|LG_V3_HERMITE|LG_V3_KIT);
    }
    if(flag(root,"kit"))flags|=LG_V3_KIT;
    if(flag(root,"hermite"))flags|=LG_V3_HERMITE;
    if(flag(root,"ringsOut"))flags|=LG_V3_RINGS_OUT;
    if(const Json *interpolation=root.get("interpolation");interpolation&&interpolation->kind==Json::String&&interpolation->text=="hermite")flags|=LG_V3_HERMITE;
    drflac *flac=drflac_open_file(flacPath,nullptr);
    if(!flac)return 0;
    const int32_t rate=int32_t(flac->sampleRate),channels=int32_t(flac->channels);
    const uint64_t streamFrames=flac->totalPCMFrameCount;
    int64_t declared=0;
    bool ok=(channels==1||channels==2)&&integer(root,"rate",rate,declared)&&declared==rate;
    if(ok){int64_t declaredChannels=0;ok=integer(root,"channels",channels,declaredChannels)&&declaredChannels==channels;}
    LGPackWriter *writer=ok?lg_pack_write_begin(outPath,rate,channels,int32_t(zones->items.size()),headMs,flags):nullptr;
    ok=writer!=nullptr;
    std::vector<int16_t> buffer;
    if(ok){try{buffer.resize(size_t(8192)*size_t(channels));}catch(...){ok=false;}}
    uint64_t position=0;
    for(size_t i=0;ok&&i<zones->items.size();i++){
        const Json &item=zones->items[i];
        if(item.kind!=Json::Object){ok=false;break;}
        int64_t pitch,top,variant,kind=0,start,frames,loopStart,loopEnd;double tune,gain;
        ok=integer(item,"pitch",-1,pitch)&&integer(item,item.get("velocityTop")?"velocityTop":"top",-1,top)&&integer(item,"variant",0,variant)&&
           integer(item,item.get("start")?"start":"offset",-1,start)&&integer(item,"frames",-1,frames)&&integer(item,"loopStart",0,loopStart)&&
           integer(item,"loopEnd",0,loopEnd)&&decimal(item,"tuneCents",tune)&&decimal(item,"gainDB",gain);
        if(ok){
            const Json *k=item.get("kind");
            if(k&&k->kind==Json::String)kind=k->text=="release"?LG_ZONE_RELEASE:k->text=="note"?LG_ZONE_NOTE:-1;
            else ok=integer(item,"kind",0,kind);
        }
        if(!ok||start<0||frames<32||frames>int64_t(rate)*60||(streamFrames>0&&uint64_t(start+frames)>streamFrames)||
           pitch<0||pitch>127||top<1||top>127||variant<0||variant>15||(kind!=0&&kind!=1)||loopStart<0||loopStart>frames||loopEnd<0||loopEnd>frames){ok=false;break;}
        LGSampleZone3 zone{};
        zone.pitch=int32_t(pitch);zone.velocityTop=int32_t(top);zone.variant=int32_t(variant);zone.kind=int32_t(kind);zone.frames=int32_t(frames);
        zone.loopStart=int32_t(loopStart);zone.loopEnd=int32_t(loopEnd);zone.tuneCents=float(tune);zone.gainDB=float(gain);
        if(uint64_t(start)!=position){
            if(!drflac_seek_to_pcm_frame(flac,uint64_t(start))){ok=false;break;}
            position=uint64_t(start);
        }
        int64_t remaining=frames;bool first=true;
        while(ok&&remaining>0){
            const uint64_t count=uint64_t(std::min<int64_t>(8192,remaining));
            if(drflac_read_pcm_frames_s16(flac,count,buffer.data())!=count){ok=false;break;}
            ok=lg_pack_write_zone(writer,first?&zone:nullptr,buffer.data(),int32_t(count),channels)!=0;
            first=false;remaining-=int64_t(count);position+=count;
        }
    }
    drflac_close(flac);
    if(!ok){lg_pack_write_cancel(writer);return 0;}
    return lg_pack_write_end(writer,pcmSha256Hex);
}
