// 60 · Voice 2.0 (group G): the architecture's repacked matrix kernels (see GgmlArchQuants.c).
#if defined(__aarch64__) || defined(_M_ARM64)
#include "ThirdParty/ggml/src/ggml-cpu/arch/arm/repack.cpp"
#elif defined(__x86_64__) || defined(_M_X64)
#include "ThirdParty/ggml/src/ggml-cpu/arch/x86/repack.cpp"
#endif
