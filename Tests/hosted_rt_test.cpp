// 61 · Hosted slots on the render thread (BUILD61_ARCHITECT §A3.2, §B1; group A): the operator new hook of
// render_stress_test proves 0 allocations with 4 slots; detach while playing, then released. Placeholder
// until group A lands the slots.
#include <cstdio>
int main() { std::printf("hosted_rt: placeholder (group A)\n"); }
