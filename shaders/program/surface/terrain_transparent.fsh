#ifdef IRIS_PARTICLE_PROPERTIES_SUPPORT
/* RENDERTARGETS: 4,5,23 */
// The receiver target stays idle until opaque lighting. Preserve the depth
// of glass and water there for the particle pass that follows terrain.
layout(location = 2) out vec4 interface_depth_out;
#else
/* RENDERTARGETS: 4,5 */
#endif
#include "/program/surface/transparent.glsl"

void main() {
    // Terrain alpha is vertex occlusion. It must never cut holes in a solid face.
    write_transparent_surface(vec4(vertex_color.rgb, 1.0), vec4(0.0));
#ifdef IRIS_PARTICLE_PROPERTIES_SUPPORT
    interface_depth_out = unpackUnorm4x8(floatBitsToUint(gl_FragCoord.z));
#endif
}
