// Bit-identical arithmetic on every platform (Linux tests, macOS, iPhone): no fused multiply-add contraction,
// which arm64 clang otherwise applies (audio_lanes and basic_pitch differed on Apple silicon).
#if defined(__clang__)
#pragma clang fp contract(off)
#endif
#include "GrillaKernel.h"
#include "GrillaTake.h"
#include <new>
#include <cstdint>
#include <cstring>
#include <algorithm>

namespace {
constexpr uint32_t constants[64]={0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2};
uint32_t rotate(uint32_t x,int n){return (x>>n)|(x<<(32-n));}
void block(const uint8_t *bytes,uint32_t *state){
    uint32_t w[64];for(int i=0;i<16;i++){w[i]=(uint32_t(bytes[4*i])<<24)|(uint32_t(bytes[4*i+1])<<16)|(uint32_t(bytes[4*i+2])<<8)|bytes[4*i+3];}
    for(int i=16;i<64;i++){uint32_t x=w[i-15],y=w[i-2];w[i]=w[i-16]+(rotate(x,7)^rotate(x,18)^(x>>3))+w[i-7]+(rotate(y,17)^rotate(y,19)^(y>>10));}
    uint32_t a=state[0],b=state[1],c=state[2],d=state[3],e=state[4],f=state[5],g=state[6],h=state[7];
    for(int i=0;i<64;i++){uint32_t first=h+(rotate(e,6)^rotate(e,11)^rotate(e,25))+((e&f)^((~e)&g))+constants[i]+w[i];uint32_t second=(rotate(a,2)^rotate(a,13)^rotate(a,22))+((a&b)^(a&c)^(b&c));h=g;g=f;f=e;e=d+first;d=c;c=b;b=a;a=first+second;}
    state[0]+=a;state[1]+=b;state[2]+=c;state[3]+=d;state[4]+=e;state[5]+=f;state[6]+=g;state[7]+=h;
}
}
extern "C" int lg_sha256(const uint8_t *data,int32_t count,char *hex){
    if(count<0||(!data&&count>0)||!hex)return 0;
    uint32_t state[8]={0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19};
    const int full=count/64;for(int i=0;i<full;i++)block(data+i*64,state);
    uint8_t last[128]={};const int remaining=count%64;if(remaining>0)std::memcpy(last,data+full*64,remaining);last[remaining]=0x80;
    const int bytes=remaining<56?64:128;uint64_t bits=uint64_t(count)*8;for(int i=0;i<8;i++){last[bytes-1-i]=uint8_t(bits>>(8*i));}
    block(last,state);if(bytes==128)block(last+64,state);
    constexpr char digits[]="0123456789abcdef";for(int i=0;i<32;i++){uint8_t b=uint8_t(state[i/4]>>(24-8*(i%4)));hex[2*i]=digits[b>>4];hex[2*i+1]=digits[b&15];}hex[64]=0;return 1;
}
// 60 · Streaming SHA-256 (GrillaTake.h): the same digest as lg_sha256 over all the bytes passed to
// update, for take files too large to read at once. Control and worker threads.
struct LGSha256 { uint32_t state[8]={0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19}; uint8_t pending[64]={}; int pendingCount=0; uint64_t total=0; };
extern "C" LGSha256 *lg_sha256_begin(void){return new(std::nothrow) LGSha256();}
extern "C" int lg_sha256_update(LGSha256 *s,const uint8_t *data,int32_t count){
    if(!s||count<0||(!data&&count>0))return 0;
    s->total+=uint64_t(count);
    int32_t at=0;
    if(s->pendingCount>0){
        const int take=std::min<int>(64-s->pendingCount,count);
        std::memcpy(s->pending+s->pendingCount,data,size_t(take));s->pendingCount+=take;at=take;
        if(s->pendingCount<64)return 1;
        block(s->pending,s->state);s->pendingCount=0;
    }
    for(;count-at>=64;at+=64)block(data+at,s->state);
    if(count>at){std::memcpy(s->pending,data+at,size_t(count-at));s->pendingCount=count-at;}
    return 1;
}
extern "C" int lg_sha256_end(LGSha256 *s,char hex[65]){
    if(!s)return 0;
    if(!hex){delete s;return 0;}
    uint8_t last[128]={};std::memcpy(last,s->pending,size_t(s->pendingCount));last[s->pendingCount]=0x80;
    const int bytes=s->pendingCount<56?64:128;const uint64_t bits=s->total*8;for(int i=0;i<8;i++){last[bytes-1-i]=uint8_t(bits>>(8*i));}
    block(last,s->state);if(bytes==128)block(last+64,s->state);
    constexpr char digits[]="0123456789abcdef";for(int i=0;i<32;i++){uint8_t b=uint8_t(s->state[i/4]>>(24-8*(i%4)));hex[2*i]=digits[b>>4];hex[2*i+1]=digits[b&15];}hex[64]=0;
    delete s;return 1;
}
