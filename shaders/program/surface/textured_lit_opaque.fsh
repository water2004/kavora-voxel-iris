/* RENDERTARGETS: 0,1,2,3 */
#include "/program/surface/opaque.glsl"

void main() {
    write_opaque_surface(vertex_color, 1.0, false, vec4(0.0), 0);
}
