#include "/program/forward/common_fragment.glsl"
uniform sampler2D gtexture;

// The enchantment draw adds light but covers none of the background.
void main() {
    vec4 color = forward_tint(texture(gtexture, texture_uv));
    forward_layer_out = vec4(color.rgb * vertex_tint.a, 0.0);
}
