#include "/lib/surface/glint.glsl"

in vec2 texture_uv;
in vec4 vertex_tint;
in vec4 vertex_illumination;

uniform sampler2D gtexture;
uniform float alphaTestRef;
uniform vec4 entityColor;

// Translucent entities and block entities with damage-flash tint and inline enchantment glint.
/* RENDERTARGETS: 8 */
layout(location = 0) out vec4 forward_layer_out;

void main() {
    vec4 color = vertex_tint * texture(gtexture, texture_uv);
    if (color.a < max(0.001, alphaTestRef)) discard;
    color.rgb = mix(color.rgb, entityColor.rgb, entityColor.a);
    forward_layer_out = vec4(color.rgb * color.rgb * vertex_illumination.rgb, color.a * vertex_illumination.a);
    forward_layer_out.rgb += inline_glint();
}
