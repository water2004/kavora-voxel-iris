in vec2 texture_uv;
in vec4 vertex_tint;
in vec4 vertex_illumination; // RGB lighting and the fraction visible through water
uniform float alphaTestRef;

/* RENDERTARGETS: 8 */
layout(location = 0) out vec4 forward_layer_out;

// Test the original sprite coverage before transport through water.
// Particle and glint draws apply their own blend convention after this.
vec4 forward_tint(vec4 texel) {
    vec4 color = vertex_tint * texel;
    if (color.a < max(0.001, alphaTestRef)) discard;
    return color;
}

const vec4 self_illumination = vec4(1.45, 1.45, 1.45, 1.0);

vec4 lit_forward_color(vec4 color, vec4 illumination) {
    return vec4(color.rgb * color.rgb * illumination.rgb, color.a * illumination.a);
}
