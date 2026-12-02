// 59 · Disk streaming (GrillaStream.h). Owned by group S, which replaces these step-0 stubs: no
// stream can be opened yet, so every bank stays resident and the output is unchanged.
#include "GrillaStream.h"

LGStreamFile *lg_stream_open(const char*){return nullptr;}
void lg_stream_close(LGStreamFile*){}
int lg_sample_attach_stream(LGSampleBank*,LGStreamFile*){return 0;}
int lg_stream_config(LGKernel*,int,int,int){return 0;}
int lg_stream_start(LGKernel*,int){return 0;}
int lg_stream_stats(LGKernel *k,LGStreamStats *stats){
    if(!k||!stats)return 0;
    *stats=LGStreamStats{};
    return 1;
}
