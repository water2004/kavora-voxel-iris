#ifdef IRIS_INLINE_GLINT
#include "/lib/surface/glint.glsl"
/* RENDERTARGETS: 4,5,8 */
layout(location = 2) out vec4 enchant_glint_out;
#else
/* RENDERTARGETS: 4,5 */
#endif
uniform vec4 entityColor;
#include "/program/surface/transparent.glsl"

void main() {
    write_transparent_surface(vertex_color, entityColor);
#ifdef IRIS_INLINE_GLINT
    enchant_glint_out = vec4(inline_glint(), 0.0);
#endif
}
