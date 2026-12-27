#include "/lib/water/dye.glsl"

in vec2 texture_uv;
in vec4 vertex_color;
flat in int material_id;

uniform sampler2D gtexture;

// Writes colored shadow transmittance (e.g. stained glass tint, water tint) to shadowcolor0.
/* RENDERTARGETS: 0 */
layout(location = 0) out vec4 shadow_transmittance_out;

void main() {
    vec4 sample_color = texture(gtexture, texture_uv) * vertex_color;
    // Minified cutouts contain fractional coverage. A low translucency
    // cutoff closes every gap in a leaf sprite within the first few mips.
    bool foliage = is_foliage(material_id);
    if (sample_color.a < (foliage ? 0.5 : 0.1)) discard;
    vec3 transmittance;
    if (is_water_material(material_id))
        transmittance = vec3(0.74, 0.9, 0.96) * exp(-dye_absorption(material_id, sample_color.rgb));
    else
        transmittance = mix(vec3(1.0), sample_color.rgb * sample_color.rgb, sample_color.a);
    // RGB filters the direct beam through glass and water. The unused
    // alpha channel identifies vegetation at the first blocker. Clear
    // texels and solid roofs both exclude leaf scattering.
    shadow_transmittance_out = vec4(transmittance, foliage ? 0.0 : 1.0);
}
