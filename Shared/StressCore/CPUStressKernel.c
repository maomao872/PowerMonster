#include "CPUStressKernel.h"

#include <stdatomic.h>
#include <string.h>

#if defined(__aarch64__) && defined(__ARM_NEON)
#include <arm_neon.h>
#endif

static _Atomic uint64_t gCPUStressSink = 0;

static uint64_t PMMix64(uint64_t value) {
    value ^= value >> 30;
    value *= UINT64_C(0xBF58476D1CE4E5B9);
    value ^= value >> 27;
    value *= UINT64_C(0x94D049BB133111EB);
    value ^= value >> 31;
    return value;
}

#if defined(__aarch64__) && defined(__ARM_NEON)

static uint64_t PMRunNEONChunk(uint64_t iterations, uint64_t seed) {
    const float seedUnit = 0.25f
        + (float)((seed ^ (seed >> 32)) & UINT64_C(0xFFFF))
            * (1.0f / 65535.0f);
    const float32x4_t laneSeed = {
        seedUnit,
        seedUnit + 0.03125f,
        seedUnit + 0.0625f,
        seedUnit + 0.09375f
    };

    float32x4_t x0 = vaddq_f32(laneSeed, vdupq_n_f32(0.011f));
    float32x4_t x1 = vaddq_f32(laneSeed, vdupq_n_f32(0.023f));
    float32x4_t x2 = vaddq_f32(laneSeed, vdupq_n_f32(0.037f));
    float32x4_t x3 = vaddq_f32(laneSeed, vdupq_n_f32(0.053f));
    float32x4_t x4 = vaddq_f32(laneSeed, vdupq_n_f32(0.071f));
    float32x4_t x5 = vaddq_f32(laneSeed, vdupq_n_f32(0.089f));
    float32x4_t x6 = vaddq_f32(laneSeed, vdupq_n_f32(0.107f));
    float32x4_t x7 = vaddq_f32(laneSeed, vdupq_n_f32(0.127f));
    float32x4_t x8 = vaddq_f32(laneSeed, vdupq_n_f32(0.149f));
    float32x4_t x9 = vaddq_f32(laneSeed, vdupq_n_f32(0.173f));
    float32x4_t x10 = vaddq_f32(laneSeed, vdupq_n_f32(0.197f));
    float32x4_t x11 = vaddq_f32(laneSeed, vdupq_n_f32(0.223f));
    float32x4_t x12 = vaddq_f32(laneSeed, vdupq_n_f32(0.251f));
    float32x4_t x13 = vaddq_f32(laneSeed, vdupq_n_f32(0.281f));
    float32x4_t x14 = vaddq_f32(laneSeed, vdupq_n_f32(0.313f));
    float32x4_t x15 = vaddq_f32(laneSeed, vdupq_n_f32(0.347f));

    const float32x4_t stepA = {
        0.0013f, 0.0017f, 0.0019f, 0.0023f
    };
    const float32x4_t stepB = {
        0.0029f, 0.0031f, 0.0037f, 0.0041f
    };

    // Each pair is a stable, rotation-like update. It keeps the operands
    // changing without converging or overflowing, while eight independent
    // pairs expose enough ready vector work to occupy the floating-point pipes.
    for (uint64_t iteration = 0; iteration < iterations; ++iteration) {
        x0 = vfmaq_f32(x0, x1, stepA);
        x1 = vfmsq_f32(x1, x0, stepA);
        x2 = vfmaq_f32(x2, x3, stepB);
        x3 = vfmsq_f32(x3, x2, stepB);
        x4 = vfmaq_f32(x4, x5, stepA);
        x5 = vfmsq_f32(x5, x4, stepA);
        x6 = vfmaq_f32(x6, x7, stepB);
        x7 = vfmsq_f32(x7, x6, stepB);
        x8 = vfmaq_f32(x8, x9, stepA);
        x9 = vfmsq_f32(x9, x8, stepA);
        x10 = vfmaq_f32(x10, x11, stepB);
        x11 = vfmsq_f32(x11, x10, stepB);
        x12 = vfmaq_f32(x12, x13, stepA);
        x13 = vfmsq_f32(x13, x12, stepA);
        x14 = vfmaq_f32(x14, x15, stepB);
        x15 = vfmsq_f32(x15, x14, stepB);
    }

    const float32x4_t sum0 = vaddq_f32(vaddq_f32(x0, x1), vaddq_f32(x2, x3));
    const float32x4_t sum1 = vaddq_f32(vaddq_f32(x4, x5), vaddq_f32(x6, x7));
    const float32x4_t sum2 = vaddq_f32(vaddq_f32(x8, x9), vaddq_f32(x10, x11));
    const float32x4_t sum3 = vaddq_f32(vaddq_f32(x12, x13), vaddq_f32(x14, x15));
    const uint32x4_t bits = vreinterpretq_u32_f32(
        vaddq_f32(vaddq_f32(sum0, sum1), vaddq_f32(sum2, sum3))
    );

    uint64_t checksum = seed;
    checksum ^= (uint64_t)vgetq_lane_u32(bits, 0);
    checksum ^= (uint64_t)vgetq_lane_u32(bits, 1) << 13;
    checksum ^= (uint64_t)vgetq_lane_u32(bits, 2) << 29;
    checksum ^= (uint64_t)vgetq_lane_u32(bits, 3) << 47;
    return PMMix64(checksum);
}

#else

static uint32_t PMFloatBits(float value) {
    uint32_t bits;
    memcpy(&bits, &value, sizeof(bits));
    return bits;
}

static uint64_t PMRunScalarChunk(uint64_t iterations, uint64_t seed) {
    const float seedUnit = 0.25f
        + (float)((seed ^ (seed >> 32)) & UINT64_C(0xFFFF))
            * (1.0f / 65535.0f);

    float x0 = seedUnit + 0.011f;
    float x1 = seedUnit + 0.023f;
    float x2 = seedUnit + 0.037f;
    float x3 = seedUnit + 0.053f;
    float x4 = seedUnit + 0.071f;
    float x5 = seedUnit + 0.089f;
    float x6 = seedUnit + 0.107f;
    float x7 = seedUnit + 0.127f;
    float x8 = seedUnit + 0.149f;
    float x9 = seedUnit + 0.173f;
    float x10 = seedUnit + 0.197f;
    float x11 = seedUnit + 0.223f;
    float x12 = seedUnit + 0.251f;
    float x13 = seedUnit + 0.281f;
    float x14 = seedUnit + 0.313f;
    float x15 = seedUnit + 0.347f;

    for (uint64_t iteration = 0; iteration < iterations; ++iteration) {
        x0 += x1 * 0.0013f;
        x1 -= x0 * 0.0013f;
        x2 += x3 * 0.0029f;
        x3 -= x2 * 0.0029f;
        x4 += x5 * 0.0017f;
        x5 -= x4 * 0.0017f;
        x6 += x7 * 0.0031f;
        x7 -= x6 * 0.0031f;
        x8 += x9 * 0.0019f;
        x9 -= x8 * 0.0019f;
        x10 += x11 * 0.0037f;
        x11 -= x10 * 0.0037f;
        x12 += x13 * 0.0023f;
        x13 -= x12 * 0.0023f;
        x14 += x15 * 0.0041f;
        x15 -= x14 * 0.0041f;
    }

    const float sum0 = x0 + x4 + x8 + x12;
    const float sum1 = x1 + x5 + x9 + x13;
    const float sum2 = x2 + x6 + x10 + x14;
    const float sum3 = x3 + x7 + x11 + x15;

    uint64_t checksum = seed;
    checksum ^= (uint64_t)PMFloatBits(sum0);
    checksum ^= (uint64_t)PMFloatBits(sum1) << 13;
    checksum ^= (uint64_t)PMFloatBits(sum2) << 29;
    checksum ^= (uint64_t)PMFloatBits(sum3) << 47;
    return PMMix64(checksum);
}

#endif

#if defined(__clang__) || defined(__GNUC__)
__attribute__((noinline))
#endif
uint64_t PMCPUStressRunChunk(uint64_t iterations, uint64_t seed) {
#if defined(__aarch64__) && defined(__ARM_NEON)
    const uint64_t checksum = PMRunNEONChunk(iterations, seed);
#else
    const uint64_t checksum = PMRunScalarChunk(iterations, seed);
#endif

    atomic_fetch_xor_explicit(&gCPUStressSink, checksum, memory_order_relaxed);
    return checksum;
}
