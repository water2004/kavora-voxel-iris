// Each strand is a polyline made by subdividing the distance along
// its parent. Both sides of a fork evaluate the same parent vertex.
// Seed and positions stay fixed for the entire leader and re-strike.
struct Strand {
    vec3 root;
    vec3 tip;
    vec3 sideways;
    vec3 across;
    float span;
    uint id;
};

vec3 arc_noise(uint key) {
    uvec3 bits = key ^ uvec3(0x95627c45u, 0xc33a3d31u, 0x48637abbu);
    bits = (bits ^ (bits >> 16u)) * 0x7feb352du;
    bits = (bits ^ (bits >> 15u)) * 0x846ca68bu;
    return vec3(bits ^ (bits >> 16u)) * exp2(-32.0) - 0.5;
}

Strand strand_between(vec3 root, vec3 tip, uint id) {
    vec3 axis = safeUnit(tip - root);
    vec3 up = abs(axis.y) > 0.8 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
    vec3 sideways = safeUnit(cross(axis, up));
    return Strand(root, tip, sideways, cross(sideways, axis), length(tip - root), id);
}

vec3 channel_point(Strand strand, float fraction, int levels) {
    vec3 point = mix(strand.root, strand.tip, fraction);
    uint key = floatBitsToUint(flashTiming.x) ^ (strand.id * 0x9e3779b9u);
    float displacement = strand.span * 0.35;
    float interval = fraction;
    for (int level = 0; level < levels; ++level) {
        float weight = 1.0 - abs(2.0 * fract(interval) - 1.0);
        if (weight == 0.0) break;
        if (level == 0 && strand.id == 0u) {
            point += weight * (flash_knee() - mix(strand.root, strand.tip, 0.5));
        } else {
            vec3 offset = arc_noise(key ^ (uint(level) * 0x85ebca6bu + uint(interval)));
            vec3 bend = offset.x * strand.sideways + offset.y * strand.across;
            point += (displacement * weight) * bend;
        }
        interval *= 2.0;
        displacement *= 0.52;
    }
    return point;
}

// Concentrate vertices near the foot of a ground strike. The same
// parameterization is used to attach the primary forks without gaps.
const int trunk_levels = 12;
const uint fork_count = 12u;
float trunk_fraction(uint index) {
    float fraction = float(index) / 1024.0;
    return flashTiming.y > 0.5 ? fraction * fraction : fraction;
}
Strand first_fork(Strand trunk, uint number) {
    vec3 variation = arc_noise(floatBitsToUint(flashTiming.x) + number * 193u);
    // Distribute attachments down the entire channel, including the
    // foreshortened stretch just above a nearby impact.
    float branch_height = (float(number) + 0.75 * variation.x - 0.35) / float(fork_count);
    float along = trunk_fraction(uint(round(branch_height * 1024.0)));
    vec3 root = channel_point(trunk, along, trunk_levels);
    float angle = variation.y * 6.2831853;
    vec3 spread = cos(angle) * trunk.sideways + sin(angle) * trunk.across;
    vec3 direction = safeUnit(trunk.root - trunk.tip) + spread * (1.13 + variation.z);
    float length_scale = min(along * 0.82, 0.155 + 0.19 * variation.x);
    vec3 tip = root + direction * (trunk.span * length_scale);
    if (flashTiming.y > 0.5) tip.y = max(tip.y, trunk.root.y + 0.09 * (root.y - trunk.root.y));
    return strand_between(root, tip, number);
}

Strand tributary(Strand branch, uint number) {
    vec3 variation = arc_noise(floatBitsToUint(flashTiming.x) ^ (number * 277u));
    float along = round((0.55 + 0.70 * variation.x) * 64.0) / 64.0;
    vec3 root = channel_point(branch, along, 6);
    vec3 spread = variation.y * branch.sideways + variation.z * branch.across;
    vec3 tip = root + 0.23 * (branch.tip - branch.root) + 0.58 * branch.span * spread;
    if (flashTiming.y > 0.5) tip.y = max(tip.y, flashEnd.y + 0.5);
    return strand_between(root, tip, number);
}
