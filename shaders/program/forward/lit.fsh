#include "/program/forward/common_fragment.glsl"
uniform sampler2D gtexture;

void main() {
    vec4 color = forward_tint(texture(gtexture, texture_uv));
    forward_layer_out = lit_forward_color(color, vertex_illumination);
}
