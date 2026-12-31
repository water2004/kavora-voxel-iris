#include "/program/forward/common_fragment.glsl"

void main() {
    vec4 color = forward_tint(vec4(1.0));
    forward_layer_out = lit_forward_color(color, vertex_illumination);
}
