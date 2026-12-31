#include "/lib/surface/glint.glsl"
#include "/program/forward/common_fragment.glsl"
uniform sampler2D gtexture;
uniform vec4 entityColor;

void main() {
    vec4 color = forward_tint(texture(gtexture, texture_uv));
    color.rgb = mix(color.rgb, entityColor.rgb, entityColor.a);
    forward_layer_out = lit_forward_color(color, vertex_illumination);
    forward_layer_out.rgb += inline_glint();
}
