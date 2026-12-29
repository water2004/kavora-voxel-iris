/* RENDERTARGETS: 0,1,2,3 */
#include "/program/surface/opaque.glsl"

void main() {
    // Terrain alpha is vertex occlusion. It must never cut holes in a solid face.
    write_opaque_surface(vec4(vertex_color.rgb, 1.0), vertex_color.a, enable_parallax, vec4(0.0), 0);
}
