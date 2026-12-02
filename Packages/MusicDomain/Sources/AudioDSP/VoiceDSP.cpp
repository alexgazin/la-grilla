// 59 · Voice → MIDI v2 DSP (GrillaVoice.h). Owned by group E, which replaces these step-0 stubs;
// until then no analyzer is created and the app keeps the build-58 VoiceAnalyzer.
#include "GrillaVoice.h"

LGVoiceAnalyzer *lg_voice_create(double,int,int){return nullptr;}
int lg_voice_push(LGVoiceAnalyzer*,const float*,int){return 0;}
int lg_voice_finish(LGVoiceAnalyzer*){return 0;}
int lg_voice_frames(LGVoiceAnalyzer*,LGVoiceFrame*,int){return 0;}
int lg_voice_onsets(LGVoiceAnalyzer*,float*,float*,int){return 0;}
int lg_voice_chroma(LGVoiceAnalyzer*,float*,int){return 0;}
void lg_voice_destroy(LGVoiceAnalyzer*){}
LGVoiceFollower *lg_voice_follow_create(double){return nullptr;}
int lg_voice_follow_push(LGVoiceFollower*,const float*,int,LGVoiceEvent*,int){return 0;}
void lg_voice_follow_destroy(LGVoiceFollower*){}
