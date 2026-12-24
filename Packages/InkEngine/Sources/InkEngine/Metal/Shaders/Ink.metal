#include <metal_stdlib>
using namespace metal;

// Layouts mirror InkShaderTypes.swift.
struct InkNodeGPU {            // 32 bytes
    float4 shape;              // x, y, half width, half thickness (page points)
    float4 extra;              // angle, opacity, distance, unused
};

struct CoverageUniforms {      // 64 bytes
    float4 clip;               // atlas pixels: min x, min y, max x, max y
    float4 linear;             // page points to atlas pixels: first column, second column
    float4 place;              // offset x, offset y, atlas side, half-width scale
    float4 pattern;            // period and dash length (0 when solid), tip angle sign and offset
};

struct CompositeInstance {     // 64 bytes
    float4 rect;               // target pixels: min x, min y, max x, max y
    float4 color;              // premultiplied
    float4 map;                // xy: target pixel to atlas pixel
    float4 page;               // points per pixel, page offset x, page offset y, grain on/off
};

struct QuadUniforms {          // 48 bytes
    float4 rect;               // target pixels
    float4 params;             // fill: colour. tile: origin x, origin y, tile pixels per target pixel
    float4 target;             // width, height
};

static float2 quadCorner(uint vertexID) {
    return float2(float(vertexID & 1), float(vertexID >> 1));
}

static float4 clipPosition(float2 pixel, float2 size) {
    return float4(pixel.x / size.x * 2.0 - 1.0, 1.0 - pixel.y / size.y * 2.0, 0.0, 1.0);
}

// MARK: Coverage

struct CoverageVarying {
    float4 position [[position]];
    float4 ends [[flat]];      // a.xy, b.xy in atlas pixels
    float4 radii [[flat]];     // a: long, short; b: long, short (pixels)
    float4 blend [[flat]];     // angle at a, shortest turn to b, opacity at a, opacity at b
    float2 distances [[flat]];
};

vertex CoverageVarying coverageVertex(uint vertexID [[vertex_id]],
                                      uint segment [[instance_id]],
                                      const device InkNodeGPU *nodes [[buffer(0)]],
                                      constant CoverageUniforms &u [[buffer(1)]]) {
    InkNodeGPU a = nodes[segment];
    InkNodeGPU b = nodes[segment + 1];
    float2x2 linear = float2x2(u.linear.xy, u.linear.zw);
    float2 pa = linear * a.shape.xy + u.place.xy;
    float2 pb = linear * b.shape.xy + u.place.xy;
    float4 radii = float4(a.shape.zw, b.shape.zw) * u.place.w;
    float2 angles = float2(a.extra.x, b.extra.x) * u.pattern.z + u.pattern.w;

    float reach = max(max(max(radii.x, radii.y), max(radii.z, radii.w)), 0.5) + 1.0;
    float2 along = pb - pa;
    float span = length(along);
    along = span > 1e-4 ? along / span : float2(1.0, 0.0);
    float2 across = float2(-along.y, along.x);
    float2 corner = quadCorner(vertexID);
    float2 pixel = pa + along * mix(-reach, span + reach, corner.x)
                      + across * mix(-reach, reach, corner.y);

    // A tip looks the same after half a turn.
    float turn = angles.y - angles.x;
    turn -= M_PI_F * rint(turn / M_PI_F);

    CoverageVarying out;
    out.position = clipPosition(pixel, u.place.zz);
    out.ends = float4(pa, pb);
    out.radii = radii;
    out.blend = float4(angles.x, turn, a.extra.y, b.extra.y);
    out.distances = float2(a.extra.z, b.extra.z);
    return out;
}

// Signed distance to a capsule from the origin (radius ra) to e (radius rb), then its unit gradient.
static float3 taperedCapsule(float2 p, float2 e, float ra, float rb) {
    float span = length(e);
    float drop = ra - rb;
    if (span <= abs(drop) + 1e-4) {
        float2 q = ra >= rb ? p : p - e;
        float r = length(q);
        return float3(r - max(ra, rb), q / max(r, 1e-5));
    }
    float2 u = e / span;
    float2 side = float2(u.y, -u.x);
    float x = dot(p, side);
    if (x < 0.0) { x = -x; side = -side; }
    float y = dot(p, u);
    float sine = drop / span;
    float cosine = sqrt(max(0.0, 1.0 - sine * sine));
    float k = cosine * y - sine * x;
    if (k < 0.0) {
        float r = length(p);
        return float3(r - ra, p / max(r, 1e-5));
    }
    if (k > cosine * span) {
        float2 q = p - e;
        float r = length(q);
        return float3(r - rb, q / max(r, 1e-5));
    }
    return float3(cosine * x + sine * y - ra, cosine * side + sine * u);
}

fragment float4 coverageFragment(CoverageVarying in [[stage_in]],
                                 constant CoverageUniforms &u [[buffer(0)]]) {
    float2 p = in.position.xy;
    if (any(p < u.clip.xy) || any(p > u.clip.zw)) { return float4(0.0); }

    float2 a = in.ends.xy;
    float2 ab = in.ends.zw - a;
    float lengthSquared = dot(ab, ab);
    float from = 0.0;
    float to = 1.0;
    if (u.pattern.x > 0.0) {
        // Keep only the part of this segment inside the nearest dash. Its ends get round caps.
        float sa = in.distances.x;
        float sb = in.distances.y;
        float t = lengthSquared > 1e-6 ? saturate(dot(p - a, ab) / lengthSquared) : 0.0;
        float period = u.pattern.x;
        float dash = u.pattern.y;
        float index = max(0.0, rint((mix(sa, sb, t) - dash * 0.5) / period));
        float lower = max(index * period, sa);
        float upper = min(index * period + dash, sb);
        if (lower > upper) { return float4(0.0); }
        if (sb - sa > 1e-6) {
            from = (lower - sa) / (sb - sa);
            to = (upper - sa) / (sb - sa);
        }
    }

    float2 start = a + ab * from;
    float2 axis = ab * (to - from);
    float2 q = p - start;
    float axisSquared = dot(axis, axis);
    float t = axisSquared > 1e-6 ? saturate(dot(q, axis) / axisSquared) : 0.0;
    float whole = mix(from, to, t);

    float2 rawStart = mix(in.radii.xy, in.radii.zw, from);
    float2 rawEnd = mix(in.radii.xy, in.radii.zw, to);
    float2 raw = mix(rawStart, rawEnd, t);
    // Below one pixel a line keeps its width and fades instead.
    float fade = saturate(2.0 * min(raw.x, raw.y));
    float2 startRadii = max(rawStart, float2(0.5));
    float2 endRadii = max(rawEnd, float2(0.5));
    float2 tip = mix(startRadii, endRadii, t);
    float ratio = tip.y / tip.x;

    float signedDistance;
    if (abs(ratio - 1.0) < 1e-3) {
        signedDistance = taperedCapsule(q, axis, startRadii.x, endRadii.x).x;
    } else {
        // In nib space the tip is a circle. The gradient length converts back to pixels.
        float angle = in.blend.x + in.blend.y * whole;
        float c = cos(angle);
        float s = sin(angle);
        float2 nibPoint = float2(c * q.x + s * q.y, (c * q.y - s * q.x) / ratio);
        float2 nibAxis = float2(c * axis.x + s * axis.y, (c * axis.y - s * axis.x) / ratio);
        float3 d = taperedCapsule(nibPoint, nibAxis, startRadii.x, endRadii.x);
        signedDistance = d.x / max(length(float2(d.y, d.z / ratio)), 1e-3);
    }
    float opacity = saturate(mix(in.blend.z, in.blend.w, whole));
    return float4(saturate(0.5 - signedDistance) * opacity * fade, 0.0, 0.0, 0.0);
}

// MARK: Composite

struct CompositeVarying {
    float4 position [[position]];
    float4 color [[flat]];
    float4 page [[flat]];
    float2 map [[flat]];
};

vertex CompositeVarying compositeVertex(uint vertexID [[vertex_id]],
                                        uint instance [[instance_id]],
                                        const device CompositeInstance *items [[buffer(0)]],
                                        constant float4 &target [[buffer(1)]]) {
    CompositeInstance item = items[instance];
    CompositeVarying out;
    out.position = clipPosition(mix(item.rect.xy, item.rect.zw, quadCorner(vertexID)), target.xy);
    out.color = item.color;
    out.page = item.page;
    out.map = item.map.xy;
    return out;
}

static float lattice(int2 cell) {
    uint h = uint(cell.x) * 0x9E3779B1u ^ uint(cell.y) * 0x85EBCA77u;
    h ^= h >> 15;
    h *= 0x2C1B3C6Du;
    h ^= h >> 13;
    return float(h & 0xFFFFu) / 65535.0;
}

static float valueNoise(float2 p) {
    float2 base = floor(p);
    float2 w = p - base;
    w = w * w * (3.0 - 2.0 * w);
    int2 cell = int2(base);
    float top = mix(lattice(cell), lattice(cell + int2(1, 0)), w.x);
    float bottom = mix(lattice(cell + int2(0, 1)), lattice(cell + int2(1, 1)), w.x);
    return mix(top, bottom, w.y);
}

fragment float4 compositeFragment(CompositeVarying in [[stage_in]],
                                  texture2d<float, access::read> atlas [[texture(0)]]) {
    float coverage = atlas.read(uint2(in.position.xy + in.map)).r;
    if (in.page.w > 0.0) {
        float2 page = (in.position.xy - in.page.yz) * in.page.x;
        float grain = 0.65 * valueNoise(page * 2.2) + 0.35 * valueNoise(page * 5.1);
        coverage *= mix(0.45, 1.0, smoothstep(0.25, 0.7, grain));
    }
    return in.color * coverage;
}

// MARK: Paper and tiles

struct QuadVarying {
    float4 position [[position]];
    float2 texel;
};

vertex QuadVarying quadVertex(uint vertexID [[vertex_id]],
                              constant QuadUniforms &u [[buffer(0)]]) {
    float2 pixel = mix(u.rect.xy, u.rect.zw, quadCorner(vertexID));
    QuadVarying out;
    out.position = clipPosition(pixel, u.target.xy);
    out.texel = (pixel - u.params.xy) * u.params.z + 1.0;
    return out;
}

fragment float4 fillFragment(QuadVarying in [[stage_in]],
                             constant QuadUniforms &u [[buffer(0)]]) {
    return u.params;
}

fragment float4 tileFragment(QuadVarying in [[stage_in]],
                             texture2d<float> tile [[texture(0)]]) {
    constexpr sampler tileSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    return tile.sample(tileSampler, in.texel / 512.0);
}

// Under tiles cover everything. CoreGraphics leaves their alpha undefined.
fragment float4 opaqueTileFragment(QuadVarying in [[stage_in]],
                                   texture2d<float> tile [[texture(0)]]) {
    constexpr sampler tileSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    return float4(tile.sample(tileSampler, in.texel / 512.0).rgb, 1.0);
}
