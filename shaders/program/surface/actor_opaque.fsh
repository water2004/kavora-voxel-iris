#ifdef IRIS_INLINE_GLINT
#include "/lib/surface/glint.glsl"
/* RENDERTARGETS: 0,1,2,3,8 */
layout(location = 4) out vec4 enchant_glint_out;
#else
/* RENDERTARGETS: 0,1,2,3 */
#endif
uniform vec4 entityColor;
flat in int item_mapping;
#include "/program/surface/opaque.glsl"

void main() {
    write_opaque_surface(vertex_color, 1.0, false, entityColor, item_mapping);
#ifdef IRIS_INLINE_GLINT
    enchant_glint_out = vec4(inline_glint(), 0.0);
#endif
}
