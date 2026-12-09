// 60 · Signalsmith Stretch (MIT, header-only) built as part of AudioDSP: this translation unit
// instantiates the float stretcher once so the library is compiled, warning-checked and linked with
// the kernel. Group T uses it from TuneRender.cpp (note start and end edits, unvoiced and polyphonic
// material). The portable signalsmith-linear code is used (no platform back end), so results are the
// same on every platform. Pinned commits and licences: README.md next to this file.
#include "signalsmith-stretch.h"

template struct signalsmith::stretch::SignalsmithStretch<float>;
