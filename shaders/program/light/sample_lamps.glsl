// One visible-emitter sample per diffuse direction. Build a short reservoir
// from occupied bricks, then spend a visibility ray only on the chosen cell.
// A brick is proposed uniformly, and a source uniformly within that brick.
uint lamp_seed(ivec2 pixel, uint phase) {
    return uint(pixel.x) * 0x9e3779b9u + uint(pixel.y) * 0x85ebca6bu + phase * 0xc2b2ae35u;
}

float lamp_random(inout uint state) {
    state = state * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return float((word ^ (word >> 22u)) >> 8u) * (1.0 / 16777216.0);
}

ivec3 sample_lamp_cell(uint brick, float rank, out float population) {
    uvec2 mask = pointSources[brick];
    ivec2 counts = bitCount(mask);
    population = float(counts.x + counts.y);
    int ordinal = int(rank * population);
    bool upper = ordinal >= counts.x;
    uint bits = upper ? mask.y : mask.x;
    if (upper) ordinal -= counts.x;
    for (int index = 0; index < ordinal; ++index) bits &= bits - 1u;
    int offset = (upper ? 32 : 0) + findLSB(bits);
    const ivec3 size = extent / 4;
    int index = int(brick);
    ivec3 base = ivec3(index % size.x, index / (size.x * size.z), (index / size.x) % size.z);
    return base * 4 + worldOffset4(offset);
}

// The near solver rolls off to zero at the lamp's reach. Continue with
// the actual luminous surface as the local kernel loses support.
float remote_share(float distance_squared, float level) {
    float reach = lamp_reach(level);
    return smoothstep(0.25, 1.0, distance_squared / (reach * reach));
}

vec3 sample_remote_lamps(vec3 origin, vec3 normal, vec3 face, inout uint sequence) {
    float support = voxel_support(origin);
    if (support <= 0.0 || lit_brick_count == 0u || KV_EMISSION == 0.0) return vec3(0.0);
    vec3 receiver = cellSpace(origin);
    ivec3 selected = ivec3(0);
    float weight_sum = 0.0;
    float selected_importance = 0.0;
    float selected_share = 0.0;
    const int proposals = 4;
    float brick_phase = lamp_random(sequence);
    for (int index = 0; index < proposals; ++index) {
        float stratum = (brick_phase + float(index)) / float(proposals);
        uint brick = lit_bricks[min(uint(stratum * float(lit_brick_count)), lit_brick_count - 1u)];
        float population;
        ivec3 cell = sample_lamp_cell(brick, lamp_random(sequence), population);
        vec3 delta = vec3(cell) + 0.5 - receiver;
        float distance_squared = dot(delta, delta);
        float projected = dot(normal, delta) + 0.5 * dot(abs(normal), vec3(1.0));
        if (projected <= 0.0) continue;
        uint emitter = texelFetch(voxelScene, cell, 0).r;
        float level = cellGlow(emitter);
        float share = remote_share(distance_squared, level);
        if (share <= 0.0) continue;
        float area = emitterRadius(kind_at(cell));
        float power = level * level * area * area * luminance(emitter_tint(emitter));
        float importance = share * power * projected * inversesqrt(distance_squared) / distance_squared;
        float weight = population * importance;
        weight_sum += weight;
        if (lamp_random(sequence) * weight_sum < weight) {
            selected = cell;
            selected_importance = importance;
            selected_share = share;
        }
    }
    if (selected_importance <= 0.0) return vec3(0.0);

    // Choose an entry face of the unit cell in proportion to its projected
    // area. March through that point to resolve the real sub-block geometry,
    // atlas mask, foreground cutouts and coloured transmission.
    vec3 delta = vec3(selected) + 0.5 - receiver;
    vec3 face_weights = max(abs(delta) - 0.5, vec3(0.0));
    float projected_sum = dot(face_weights, vec3(1.0));
    float choice = lamp_random(sequence) * projected_sum;
    int axis = choice < face_weights.x ? 0 : choice < face_weights.x + face_weights.y ? 1 : 2;
    delta[axis] -= 0.5 * sign(delta[axis]);
    delta[(axis + 1) % 3] += lamp_random(sequence) - 0.5;
    delta[(axis + 2) % 3] += lamp_random(sequence) - 0.5;
    float distance_squared = dot(delta, delta);
    float distance_to_face = sqrt(distance_squared);
    vec3 direction = delta / distance_to_face;
    float cosine = dot(normal, direction);
    if (cosine <= 0.0 || dot(face, direction) <= 0.0) return vec3(0.0);
    OpticalHit hit;
    vec3 transmission;
    if (!traceWorld(origin, direction, distance_to_face + sqrt(3.0), hit, transmission)
        || hit.cell_position != selected) return vec3(0.0);
    vec3 emitted = shade_hit(hit, direction, 0.0, DIFFUSE_HIT).emitted;
    float inverse_probability = float(lit_brick_count) * weight_sum / (float(proposals) * selected_importance);
    float solid_angle = projected_sum / (distance_squared * distance_to_face);
    return emitted * transmission * (min(support, voxel_support(hit.point)) * selected_share * inverse_probability
                                     * cosine * solid_angle / 3.14159265);
}
