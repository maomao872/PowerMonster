#ifndef CPUStressKernel_h
#define CPUStressKernel_h

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Performs a runtime-selected chunk of floating-point work and returns a
/// checksum derived from the result. The checksum is also consumed by a
/// process-wide atomic sink so link-time optimization cannot discard the work.
uint64_t PMCPUStressRunChunk(uint64_t iterations, uint64_t seed);

#ifdef __cplusplus
}
#endif

#endif /* CPUStressKernel_h */
