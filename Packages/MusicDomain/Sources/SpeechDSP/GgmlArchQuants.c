// 60 · Voice 2.0 (group G): ggml's CPU backend keeps one quantized-kernel file per architecture and its CMake
// compiles one of them. SwiftPM compiles every file, so the arch folder is excluded in Package.swift and this
// unit includes the file for the target (other architectures use the generic kernels, arch-fallback.h).
#if defined(__aarch64__) || defined(_M_ARM64)
#include "ThirdParty/ggml/src/ggml-cpu/arch/arm/quants.c"
#elif defined(__x86_64__) || defined(_M_X64)
#include "ThirdParty/ggml/src/ggml-cpu/arch/x86/quants.c"
#else
typedef int lg_ggml_generic_quants;
#endif
