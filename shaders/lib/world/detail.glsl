#include "/lib/world/shape_pool.glsl"

// A single box has at most two distinct vertex coordinates per axis.
bool has_detail(uvec2 voxel) {
    return any(greaterThan(bitCount(unpack_model_axes(voxel.y)), ivec3(2)));
}

bool occupied_inside(uint base, ivec3 position) {
    // X runs fastest. Each word stores two consecutive rows in a Z slice.
    int bit_index = flatten(position, ivec2(16));
    return (directory[base + uint(bit_index >> 5)] & (1u << (bit_index & 31))) != 0u;
}

// Walk only the interval clipped to the parent cell.
// The same interval and tie-breaking apply to light, GI and specular rays.
bool detail_hit(uint handle, vec3 origin, vec3 inverse_direction, float start, float stop,
                inout vec3 hit_normal, inout float hit_distance) {
    uint base = mask_offset(handle);
    vec3 direction = 1.0 / inverse_direction;
    ivec3 step_direction = ivec3(sign(inverse_direction));
    vec3 entry = 16.0 * (origin + direction * start);
    ivec3 position = clamp(ivec3(floor(entry + vec3(step_direction) * 0.0001)), ivec3(0), ivec3(15));
    vec3 boundary = vec3(position + max(step_direction, ivec3(0))) * (1.0 / 16.0);
    vec3 next = (boundary - origin) * inverse_direction;
    vec3 stride = abs(inverse_direction) * (1.0 / 16.0);
    hit_distance = start;
    while (all(lessThan(uvec3(position), uvec3(16)))) {
        if (occupied_inside(base, position)) return true;
        hit_distance = min(next.x, min(next.y, next.z));
        if (hit_distance >= stop) break;
        ivec3 crossed = ivec3(lessThanEqual(next, vec3(hit_distance)));
        next += vec3(crossed) * stride;
        position += crossed * step_direction;
        hit_normal = -vec3(crossed * step_direction);
    }
    return false;
}
