#ifndef KV_DAYLIGHT
#define KV_DAYLIGHT
#include "/lib/core/cell.glsl"
#include "/lib/surface/finish.glsl"
#include "/lib/sky/sky_air.glsl"
#include "/lib/sky/climate.glsl"
#include "/lib/light/field.glsl"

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
vec3 shadowAt(vec3 camera_relative_position, vec3 face_normal, int sample_count) {
    return vec3(1.0);
}
#endif
#endif
