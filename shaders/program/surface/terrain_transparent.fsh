/* RENDERTARGETS: 4,5 */
#include "/program/surface/transparent.glsl"

void main() {
    // Terrain alpha is vertex occlusion. It must never cut holes in a solid face.
    write_transparent_surface(vec4(vertex_color.rgb, 1.0), vec4(0.0));
}
