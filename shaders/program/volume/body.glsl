#include "/lib/water/body.glsl"
layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
const ivec3 workGroups=ivec3(24,24,24);
// Periodic integer lattice, used only during procedural field generation.
uint lattice(ivec3 cell, int count, uint salt) {
    ivec3 wrapped = (cell + count) % count;
    uvec3 c = uvec3(wrapped);
    uint n = c.x*0x8da6b343u ^ c.y*0xd8163841u ^ c.z*0xcb1ab31fu ^ salt;
    n = (n^(n>>16))*0x7feb352du;
    n = (n^(n>>15))*0x846ca68bu;
    return n^(n>>16);
}

vec3 randomVector(uint n) {
    return vec3(uvec3(n, n>>10, n>>20)&1023u)*(1.0/1024.0)+0.5/1024.0;
}
float swirl(vec3 p, int count, uint salt) {
    vec3 u = p*float(count);
    ivec3 cell = ivec3(floor(u));
    vec3 f = fract(u);
    vec3 w = f*f*f*(10.0+f*(6.0*f-15.0));
    float sum = 0.0;
    for (int i = 0; i<8; ++i) {
        ivec3 k = ivec3(i, i>>1, i>>2)&1;
        vec3 weight = mix(1.0-w, w, vec3(k));
        vec3 v = randomVector(lattice(cell+k, count, salt))-0.5;
        sum += dot(v, f-vec3(k))*weight.x*weight.y*weight.z;
    }
    return sum;
}

// Soft union of cell centres on a distorted periodic lattice. Keep independent
// bands so a ray can discard frequencies below its projected resolution.
float billows(vec3 p, int count, uint salt) {
    vec3 u = p*float(count);
    ivec3 cell = ivec3(floor(u));
    vec3 f = fract(u);
    float d2 = 4.0;
    for (int x = -1; x <= 1; ++x) for (int y = -1; y <= 1; ++y) for (int z = -1; z <= 1; ++z) {
        ivec3 k = ivec3(x, y, z);
        vec3 center = 0.05+0.90*randomVector(lattice(cell+k, count, salt));
        vec3 delta = f-vec3(k)-center;
        float q = dot(delta, delta);
        float overlap = max(0.10-abs(d2-q), 0.0);
        d2 = min(d2, q)-2.5*overlap*overlap;
    }
    return clamp(1.0-sqrt(max(0.0, d2)), 0.0, 1.0);
}

void main() {
    ivec3 p = ivec3(gl_GlobalInvocationID);
    ivec3 res = ivec3(96);
    if (any(greaterThanEqual(p, res))) return;
    vec3 u = (vec3(p)+0.5)/vec3(res);
    vec3 warp = vec3(swirl(u, 4, 371u), swirl(u, 5, 504u), swirl(u, 4, 791u));
    vec3 v = u+0.089*warp;
    vec4 field = vec4(billows(v, 4, 521u), billows(v, 8, 1932u),
                      billows(v, 16, 827u), billows(v, 32, 672u));
    samples3D[bodyIndex(p)] = uvec2(packHalf2x16(field.xy), packHalf2x16(field.zw));
}
