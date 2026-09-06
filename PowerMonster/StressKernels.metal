#include <metal_stdlib>
using namespace metal;

struct PowerMonsterStressParameters {
    uint iterations;
    uint seed;
    uint elementCount;
    uint padding;
};

/// A runtime-bounded, dependency-heavy floating-point workload.
///
/// `fract` keeps every lane finite during long runs, while the changing seed
/// and final device-memory write prevent the loop from becoming dead work.
kernel void powerMonsterStressKernel(
    device float4 *output [[buffer(0)]],
    constant PowerMonsterStressParameters& parameters [[buffer(1)]],
    uint gid [[thread_position_in_grid]])
{
    if (gid >= parameters.elementCount) {
        return;
    }

    uint hash = gid * 747796405u + parameters.seed * 2891336453u + 277803737u;
    float base = float(hash & 0x00ffffffu) * (1.0f / 16777216.0f);

    float4 a = fract(base + float4(0.1031f, 0.11369f, 0.13787f, 0.09987f));
    float4 b = fract(base * 1.6180339f + float4(0.2695f, 0.1833f, 0.2467f, 0.2179f));
    float4 c = fract(base * 0.7548777f + float4(0.4191f, 0.3719f, 0.3017f, 0.3371f));

    for (uint iteration = 0; iteration < parameters.iterations; ++iteration) {
        float perturbation = float((hash ^ iteration) & 0xffu) * (1.0f / 1024.0f);

        a = fract(fma(a, b.wxyz + 0.731f, c.zwxy + perturbation));
        b = fract(fma(b, c.yzwx + 0.827f, a.wxyz + 0.113f));
        c = fract(fma(c, a.zwxy + 0.913f, b.yzwx + 0.197f));

        a = fract(fma(a.zwxy, c.wxyz + 0.619f, b * 0.381f));
        b = fract(fma(b.wxyz, a.yzwx + 0.707f, c * 0.293f));
        c = fract(fma(c.yzwx, b.zwxy + 0.577f, a * 0.423f));
    }

    output[gid] = a + b + c;
}
