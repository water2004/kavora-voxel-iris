#include "/lib/light/scene.glsl"
// The shadow mesh contains the surface of the water. Interior blocks have
// no faces, so search all three axes for the exit instead of testing air.
float beamLength(vec3 p, vec3 d, float reach, out vec3 tint) {
    tint = vec3(1.0);
    ivec3 c = ivec3(floor(p)), stepDir = ivec3(sign(d));
    vec3 inv = 1.0/max(abs(d), vec3(0.000001));
    vec3 next = mix(fract(p), 1.0-fract(p), greaterThanEqual(d, vec3(0.0)))*inv;
    while (worldContains(c)) {
        float b = min(next.x, min(next.y, next.z));
        uvec2 data = worldLoad(c);
        uint kind = worldKind(data);
        if (kind == KV_SOLID) return -1.0;
        if (kind == KV_WATER) return b;
        if (kind == KV_LEAVES || kind == KV_GLASS) tint *= transmission(data.x);
        if (b >= reach) break;
        ivec3 crossed = ivec3(lessThanEqual(next, vec3(b)));
        c += stepDir*crossed;
        next += vec3(crossed)*inv;
    }
    return -1.0;
}
