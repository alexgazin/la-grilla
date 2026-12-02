// 59 · Pack install: compressed pack → .lgs3 cache (GrillaPack.h). Owned by group S, which
// replaces these step-0 stubs; until then nothing installs and no cache opens.
#include "GrillaPack.h"

int lg_pack_decode(const char*,const char*,const char*,int,char pcmSha256Hex[65]){
    if(pcmSha256Hex)pcmSha256Hex[0]=0;
    return 0;
}
LGPackWriter *lg_pack_write_begin(const char*,int32_t,int32_t,int32_t,int32_t,int32_t){return nullptr;}
int lg_pack_write_zone(LGPackWriter*,const LGSampleZone3*,const int16_t*,int32_t,int32_t){return 0;}
int lg_pack_write_end(LGPackWriter*,char pcmSha256Hex[65]){
    if(pcmSha256Hex)pcmSha256Hex[0]=0;
    return 0;
}
void lg_pack_write_cancel(LGPackWriter*){}
int lg_pack_check(const char*,LGPackInfo *info){
    if(info)*info=LGPackInfo{};
    return 0;
}
LGSampleBank *lg_pack_load(const char*,int32_t){return nullptr;}
