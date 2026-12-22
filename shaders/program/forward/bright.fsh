in vec2 texture_uv;
in vec4 vertex_tint;
in vec4 vertex_illumination;

uniform sampler2D gtexture;
uniform float alphaTestRef;

// Textured self-luminous forward objects (beacon beams, glowing spider eyes) written into colortex8.
/* RENDERTARGETS: 8 */
layout(location = 0) out vec4 forward_layer_out;

void main() {
    vec4 color = vertex_tint * texture(gtexture, texture_uv);
    if (color.a < max(0.001, alphaTestRef)) discard;
    forward_layer_out = vec4(color.rgb * color.rgb * 1.45, color.a);
}
