in vec2 texture_uv;
in vec4 vertex_tint;
in vec4 vertex_illumination;

uniform float alphaTestRef;

// Untextured forward-lit geometry (basic lines, hitboxes, block selection outlines).
/* RENDERTARGETS: 8 */
layout(location = 0) out vec4 forward_layer_out;

void main() {
    vec4 color = vertex_tint;
    if (color.a < max(0.001, alphaTestRef)) discard;
    forward_layer_out = vec4(color.rgb * color.rgb * vertex_illumination.rgb, color.a * vertex_illumination.a);
}
