#include <metal_stdlib>
using namespace metal;

// Both structs must match ParallaxRenderer.swift field for field.
// float3 takes 16 bytes, like SIMD3<Float>; packed_float3 would scramble the mesh.
struct GridVertex {
    float3 position;
    float3 normal;
    float2 uv;
};

struct GridParams {
    uint2 gridSize;
    float2 planeSize;
    float depthScale;
};

// Turns a flat grid into the surface described by a depth map.
kernel void displaceGrid(device GridVertex *vertices [[buffer(0)]],
                         constant GridParams &p [[buffer(1)]],
                         texture2d<float> depth [[texture(0)]],
                         uint2 id [[thread_position_in_grid]]) {
    if (id.x >= p.gridSize.x || id.y >= p.gridSize.y) return;

    // Texel centres sit half a texel in, so the grid's edges line up with DepthMap.sample.
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float2 size = float2(depth.get_width(), depth.get_height());
    auto depthAt = [&](float2 uv) { return depth.sample(s, (uv * (size - 1.0) + 0.5) / size).r; };

    float2 t = 1.0 / float2(p.gridSize - 1);
    float2 uv = float2(id) * t;
    float2 lo = max(uv - t, 0.0);
    float2 hi = min(uv + t, 1.0);

    // Slope in metres per metre. At the edges only one neighbour exists, so the step is shorter.
    float dx = (depthAt(float2(hi.x, uv.y)) - depthAt(float2(lo.x, uv.y))) * p.depthScale / ((hi.x - lo.x) * p.planeSize.x);
    float dy = (depthAt(float2(uv.x, hi.y)) - depthAt(float2(uv.x, lo.y))) * p.depthScale / ((hi.y - lo.y) * p.planeSize.y);

    device GridVertex &v = vertices[id.y * p.gridSize.x + id.x];
    v.position = float3((uv.x - 0.5) * p.planeSize.x, (0.5 - uv.y) * p.planeSize.y, depthAt(uv) * p.depthScale);
    // Image rows run down while y runs up, which flips the sign of dy.
    v.normal = normalize(float3(-dx, dy, 1.0));
    // Image rows start at the top, RealityKit texture coordinates at the bottom.
    v.uv = float2(uv.x, 1.0 - uv.y);
}
