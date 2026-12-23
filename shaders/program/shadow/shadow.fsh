#include "/lib/core/materials.glsl"

in vec2 texture_uv;
in vec4 vertex_color;
flat in int material_id;

uniform sampler2D gtexture;

// Writes colored shadow transmittance (e.g. stained glass tint, water tint) to shadowcolor0.
/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 shadow_transmittance_out;

void main() {
    vec4 sample_color = texture(gtexture, texture_uv) * vertex_color;
    if (sample_color.a < 0.1) discard;
    vec3 transmittance = material_id == MAT_WATER
                             ? vec3(0.74, 0.9, 0.96)
                             : mix(vec3(1.0), sample_color.rgb * sample_color.rgb, sample_color.a);
    shadow_transmittance_out = vec4(transmittance, 1.0);
}
