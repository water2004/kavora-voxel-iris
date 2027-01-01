#ifndef KV_DAYLIGHT
#define KV_DAYLIGHT
#include "/lib/sky/sky_air.glsl"
#include "/lib/sky/climate.glsl"

// Effective angular radius after weighting the outer solar disc.
const float penumbra_slope = 0.45 * SUN_RADIUS;

// Beam visibility controls sharp highlights. A blocked path through a
// thin crown can still illuminate another leaf diffusely. Coverage marks
// where the shadow projection can actually answer the query.
struct SunShadow {
    vec3 beam;
    float canopy;
    float coverage;
    float texel_span; // world-space width of the local shadow texel
};

// Each dimension defines the same lighting queries. Shading code can
// ask for the beam and sky without knowing how that sky was generated.
#ifdef KV_OVERWORLD
#include "/lib/environment/overworld.glsl"
#include "/lib/light/shadow_map.glsl"
#else
#ifdef KV_END
#include "/lib/environment/end.glsl"
#else
#include "/lib/environment/nether.glsl"
#endif
// Neither dimension renders the Overworld sun shadow map.
SunShadow sample_sun_shadow(vec3 position, vec3 normal, int sample_count) {
    return SunShadow(vec3(1.0), 0.0, 1.0, 0.0);
}
#endif

// Sky seen through the back of a leaf is absent from the front hemisphere.
vec3 foliage_skylight(vec3 face_normal, float sky_access) {
    if (!is_overworld) return vec3(0.0);
    return (0.28 * KV_LEAF_LIGHT) * ambient_sky(-face_normal, sky_access);
}

// Skylight measures the opening above a block. A low sun can reach under
// that opening from the side. Only estimate visibility from skylight where
// the shadow map or the resident terrain can no longer answer the query.
vec3 solar_visibility(SunShadow shadow, vec3 position, float sky_access) {
    if (!is_overworld) return shadow.beam;
    float fallback = smoothstep(0.58, 1.0, sky_access);
    float terrain_edge = smoothstep(0.58 * far, far, length(position.xz));
    // A known blocker stays dark even if the terrain behind it is missing.
    vec3 mapped = shadow.beam * mix(1.0, fallback, terrain_edge);
    return mix(vec3(fallback), mapped, shadow.coverage);
}

vec3 solar_visibility(vec3 position, vec3 normal, float sky_access) {
    return solar_visibility(sample_sun_shadow(position, normal, 1), position, sky_access);
}
#endif
