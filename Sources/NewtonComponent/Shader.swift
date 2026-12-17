/// The Metal source, compiled when the first view appears. It's a string rather
/// than a .metal file because `swift build` doesn't compile Metal.
///
/// `Params` must match `NewtonCore.NewtonParams` (checked by `ParamsTests`).
let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Params {
    float2 origin;
    float2 dx;
    float2 dy;
    float4 background;
    float tolerance;
    float rootRadius;
    int count;
    int maxIterations;
    int shading;
    int padding;
};

struct Varyings {
    float4 position [[position]];
};

// One triangle that covers the screen.
vertex Varyings newtonVertex(uint vid [[vertex_id]]) {
    float2 corners[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    Varyings out;
    out.position = float4(corners[vid], 0, 1);
    return out;
}

static float2 reciprocal(float2 a) {
    float n = dot(a, a);
    return float2(a.x, -a.y) / n;
}

fragment float4 newtonFragment(
    Varyings in [[stage_in]],
    constant Params &p [[buffer(0)]],
    constant float2 *roots [[buffer(1)]],
    constant float4 *colors [[buffer(2)]]
) {
    // position is the pixel's center in drawable pixels, origin top left.
    float2 pixel = in.position.xy - 0.5;
    float2 z0 = p.origin + pixel.x * p.dx + pixel.y * p.dy;

    // Each person's dot, drawn over the basins.
    if (p.rootRadius > 0) {
        for (int i = 0; i < p.count; i++) {
            float d = length(z0 - roots[i]);
            if (d < p.rootRadius) {
                return d > 0.6 * p.rootRadius ? float4(0, 0, 0, 1) : float4(1, 1, 1, 1);
            }
        }
    }
    if (p.count == 0) { return p.background; }

    float tol2 = p.tolerance * p.tolerance;
    float2 z = z0;
    float2 zPrevious = z0;
    for (int k = 0; k <= p.maxIterations; k++) {
        // One pass over the roots both checks for convergence and sums
        // s = Σ 1 / (z − zᵢ) for the step z ← z − 1/s.
        float2 s = float2(0);
        for (int i = 0; i < p.count; i++) {
            float2 d = z - roots[i];
            float d2 = dot(d, d);
            if (d2 < tol2) {
                float steps = float(k);
                if (p.shading == 2 && k > 0) {
                    // Newton converges quadratically, so log(distance) about doubles
                    // each step: count the fraction of the last step that was needed.
                    float lt = log(p.tolerance);
                    float ld = log(max(sqrt(d2), 1e-30));
                    float lp = log(max(length(zPrevious - roots[i]), p.tolerance * 1.0001));
                    steps = float(k) - clamp((lt - ld) / max(lp - ld, 1e-6), 0.0, 1.0);
                }
                float shade = p.shading == 0 ? 1.0 : pow(0.92, steps);
                return float4(colors[i].rgb * shade, 1);
            }
            s += float2(d.x, -d.y) / d2;
        }
        if (k == p.maxIterations) { break; }
        if (!(dot(s, s) > 0) || !isfinite(s.x) || !isfinite(s.y)) { break; }
        zPrevious = z;
        z -= reciprocal(s);
    }
    return p.background;
}
"""
