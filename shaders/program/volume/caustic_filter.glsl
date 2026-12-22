#include "/lib/water/caustic.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const ivec3 workGroups=ivec3(16,16,8);
void main() {
    ivec3 p = ivec3(gl_GlobalInvocationID);
    // The projected source broadens with travel. A compact isotropic
    // footprint also rejects phase aliasing from the finite packet grid.
    float r = 0.045+0.017*float(p.z);
    float neighbor = 0.0;
    for (int i = 0; i<4; i++) {
        ivec2 d = (i<2 ? ivec2(1, 0) : ivec2(0, 1))*((i&1)*2-1);
        neighbor += float(packets[focusIndex(ivec3(p.xy+d, p.z))]);
    }
    float energy = (1.0-4.0*r)*float(packets[focusIndex(p)])+r*neighbor;
    storeFocus(focusIndex(p), energy/(4.0*FOCUS_SCALE));
}
