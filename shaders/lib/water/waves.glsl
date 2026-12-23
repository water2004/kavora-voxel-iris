#include "/lib/water/wave_strength.glsl"
#include "/lib/water/ripple.glsl"
// Project the pixel onto the horizontal wave field. Filter more strongly
// along the long direction, retaining cross-wave detail at grazing angles.
vec4 filteredBand(sampler2D field, vec2 coord, vec2 axis, vec2 footprint, float period, float peak,
                  out float retained) {
    vec2 uv = coord / period;
    vec4 center = textureLod(field, fract(uv), 0.0);
    float filterWidth = footprint.x / peak;
    retained = exp(-1.3 * filterWidth * filterWidth - 4.0 * pow(footprint.y / peak, 2.0));
    if (footprint.x * 128.0 > period && retained > 0.002) {
        vec2 offset = axis * (0.31 * min(footprint.x, peak * 0.71) / period);
        vec4 sides = textureLod(field, fract(uv + offset), 0.0) + textureLod(field, fract(uv - offset), 0.0);
        center += (sides - 2.0 * center) * (0.28 * smoothstep(1.0, 3.0, footprint.x * 128.0 / period));
    }
    return center * retained;
}

vec3 waveNormal(vec3 pos, vec3 ray, float dist, float open, vec3 geometry, out float sigma) {
    vec2 world_xz = cameraPosition.xz + pos.xz;
    float minor = length(gbufferProjectionInverse[1].xyz) * 2.0 * dist / renderSize().y;
    vec2 footprint = vec2(minor / max(0.012, abs(dot(geometry, ray))), minor);
    vec2 axis = normalize(ray.xz + vec2(0.000001));
    float longBand, shortBand;
    vec4 swell_sample = filteredBand(swellTex, world_xz, axis, footprint, 64.0, 9.0, longBand);
    vec4 chop_sample = filteredBand(chopTex, world_xz, axis, footprint, 16.0, 2.2, shortBand);
    float wind = waveStrength(world_xz) * mix(0.22, 1.0, open);
    vec4 wave = (KV_SWELL * swell_sample + KV_CHOP * chop_sample) * wind;
    vec2 slope = wave.zw;
    if (geometry.y > 0.92) slope += rainPatch(eyePoint() + pos, footprint.x, false)[2].xz * open;
    vec3 wave_normal = normalize(geometry - vec3(slope.x, 0.0, slope.y));
    sigma = 0.004
            + wind * 0.031
                  * sqrt(max(0.0, KV_SWELL * KV_SWELL * (1.0 - longBand * longBand)
                                      + KV_CHOP * KV_CHOP * (1.0 - shortBand * shortBand)));
    return wave_normal;
}
