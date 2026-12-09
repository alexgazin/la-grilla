#ifndef GRILLA_INPUT_H
#define GRILLA_INPUT_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef struct LGInput LGInput;
typedef struct LGInputState {
    uint64_t frames;
    uint64_t firstHostTime;
    uint64_t lastHostTime;
    uint32_t queuedFrames;
    uint32_t overflow;
    uint32_t invalidInput;
    uint32_t finished;
    float peak;
} LGInputState;
/* Allocation happens only here. One producer/tap, one consumer/worker. */
LGInput *lg_input_create(double sampleRate,uint32_t capacity,uint64_t startHostTime,double hostTicksPerSecond,uint64_t frameLimit);
/* 60 · Stereo and long takes (group K): channels 1 or 2 and frameLimit up to rate x 600.25 s;
   capacity counts frames. Channels 1 is exactly lg_input_create (a push downmixes every channel).
   Channels 2 keeps both channels with no downmix: a push of one channel fills both, of two or more
   keeps the first two; lg_input_pop then fills L R pairs, its capacity counts frames (the destination
   holds 2 x capacity floats) and it returns frames. peak is the louder channel's. */
LGInput *lg_input_create2(double sampleRate,uint32_t channels,uint32_t capacity,uint64_t startHostTime,double hostTicksPerSecond,uint64_t frameLimit);
void lg_input_destroy(LGInput *input);
/* Arm a prepared tap once (create with startHostTime UINT64_MAX). */
int lg_input_arm(LGInput *input,uint64_t startHostTime);
/* Same one-time arm, with an actual capture limit <= the prepared maximum. */
int lg_input_arm_limit(LGInput *input,uint64_t startHostTime,uint64_t frameLimit);
/* Callback-safe: bounded copies/downmix, atomics; no allocation, lock or file I/O. */
uint32_t lg_input_push(LGInput *input,const void *channelPointers,uint32_t channelCount,uint32_t frames,int interleaved,uint64_t hostTime);
uint32_t lg_input_pop(LGInput *input,float *destination,uint32_t capacity);
void lg_input_close(LGInput *input);
LGInputState lg_input_state(const LGInput *input);
#ifdef __cplusplus
}
#endif
#endif
