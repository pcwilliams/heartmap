// HeartMap — Metal Shaders
//
// 3D surface pipeline for the heart-rate landscape. Same shape as Spectrum's
// surface mode, but the colour comes from height (BPM) directly rather than
// the X-axis (frequency band) — and there is only one pipeline (no 2D pass).

#include <metal_stdlib>
using namespace metal;

// Must match Swift's SurfaceVertex layout exactly:
// SIMD3<Float> + SIMD3<Float> + SIMD4<Float> = 48 bytes stride.
struct SurfaceVertexIn {
    float3 position;
    float3 normal;
    float4 color;
};

// Must match Swift's SurfaceUniforms layout:
// float4x4 (64) + float4 (16) = 80 bytes.
struct SurfaceUniforms {
    float4x4 mvpMatrix;
    float4 lightDirectionAndAmbient;  // xyz = light dir, w = ambient
};

struct SurfaceVertexOut {
    float4 position [[position]];
    float4 color;
    float3 normal;
};

vertex SurfaceVertexOut surface_vertex(
    const device SurfaceVertexIn* vertices [[buffer(0)]],
    constant SurfaceUniforms& uniforms [[buffer(1)]],
    uint vid [[vertex_id]])
{
    SurfaceVertexOut out;
    out.position = uniforms.mvpMatrix * float4(vertices[vid].position, 1.0);
    out.color = vertices[vid].color;
    out.normal = vertices[vid].normal;
    return out;
}

fragment float4 surface_fragment(
    SurfaceVertexOut in [[stage_in]],
    constant SurfaceUniforms& uniforms [[buffer(1)]])
{
    float3 N = normalize(in.normal);
    float3 L = uniforms.lightDirectionAndAmbient.xyz;
    float ambient = uniforms.lightDirectionAndAmbient.w;
    float NdotL = max(dot(N, L), 0.0);
    float lighting = ambient + (1.0 - ambient) * NdotL;
    return float4(in.color.rgb * lighting, in.color.a);
}
