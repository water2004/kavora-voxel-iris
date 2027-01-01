#ifndef KV_WET_SURFACE
#define KV_WET_SURFACE
#include "/lib/core/view.glsl"

// The terrain draw precedes weather capture. Its height samples only
// describe potential basins. The actual film is decided at the receiver.
float potential_film(float sky_access, float face_up) {
    if (!is_overworld) return 0.0;
    return wetness * KV_WET * smoothstep(0.8, 0.99, sky_access) * max(0.0, face_up);
}

// Coverage goes to colortex2.a (UNORM8). Below half a step even a filled
// depression cannot affect the reflection. The damp substrate still darkens.
bool can_pool(int material, float face_up, float film) {
    return film >= 0.5 / 255.0 && face_up > 0.9 && material != MAT_HAND && material != MAT_ENTITY
           && !is_foliage(material);
}
#endif
