#ifdef IRIS_INLINE_GLINT
#include "/lib/surface/glint.glsl"
/* RENDERTARGETS: 4,5,8 */
layout(location = 2) out vec4 enchant_glint_out;
void write_glint() {
    enchant_glint_out = vec4(inline_glint(), 0.0);
}
#else
/* RENDERTARGETS: 4,5 */
void write_glint() {
}
#endif
uniform vec4 entityColor;
#include "/program/surface/transparent.glsl"

void main() {
    write_transparent_surface(vertex_color, entityColor);
    write_glint();
}
