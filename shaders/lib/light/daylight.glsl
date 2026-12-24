#ifndef KV_DAYLIGHT
#define KV_DAYLIGHT
#include "/lib/core/cell.glsl"
#include "/lib/sky/sky_air.glsl"
#include "/lib/sky/climate.glsl"
#include "/lib/light/field.glsl"

// Beam visibility controls sharp highlights. A blocked path through a
// thin crown can still illuminate another leaf diffusely. Coverage marks
// where the shadow projection can actually answer the query.
struct SunShadow {
    vec3 beam;
    float canopy;
    float coverage;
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
    return SunShadow(vec3(1.0), 0.0, 1.0);
}
#endif

// Sky seen through the back of a leaf is absent from the front hemisphere.
vec3 foliage_skylight(vec3 face_normal, float sky_access) {
    if (!is_overworld) return vec3(0.0);
    return (0.28 * KV_LEAF_LIGHT) * ambientSky(-face_normal, sky_access);
}

vec3 shadowAt(vec3 position, vec3 normal, int sample_count) {
    SunShadow shadow = sample_sun_shadow(position, normal, sample_count);
    return mix(vec3(1.0), shadow.beam, shadow.coverage);
}
#endif
