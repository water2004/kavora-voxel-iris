#include "/lib/light/screen_trace.glsl"
uniform sampler2D shadowRanks;

// Blue-noise sample offsets advance independently of the 8-phase camera.
// Unsigned wraparound keeps precision independent of session length.
vec2 shadowShift(ivec2 pixel) {
    vec2 rank = texelFetch(shadowRanks, pixel % textureSize(shadowRanks, 0), 0).rg;
    vec2 shift = (rank * 255.0 + 0.5) / 256.0;
    uvec2 stepper = uint(frameCounter) * uvec2(0xc13fa9a9u, 0x91e10da5u);
    return temporal_sampling_enabled ? fract(shift + vec2(stepper >> 8) * (1.0 / 16777216.0)) : shift;
}

// One bit per position on the light. Keep the sample set identical across
// packet traversal, transmissive materials and ray queries.
const int LAMP_SAMPLES = 13;
struct LampBeam {
    vec3 origin;
    vec3 delta;
    float radius;
    vec3 phase;
    int samples;
    float budget;
};

vec3 lampRay(LampBeam beam, int sample_index) {
    // Traverse the original (1,3,5) lattice in steps of three modulo 13.
    // Prefixes span all axes and adding a tap never moves its predecessors.
    vec3 unit_sample = fract(beam.phase + float(sample_index) * (vec3(3.0, 9.0, 2.0) / float(LAMP_SAMPLES)));
    return beam.delta + beam.radius * (2.0 * unit_sample - 1.0);
}

float lampWeight(LampBeam beam, int sample_index) {
    return min(1.0, beam.budget - float(sample_index));
}

// Fade only the outer part of each light before crossing a crowded tile.
// Close emitters keep the same receiver-space evaluation at every density.
float crowdCoverage(int tile, vec3 receiver_position, int budget) {
    uint mask = lights[tile + 1];
    if (mask == 0u) return 0.0;
    if (lights[tile] > uint(budget)) return 1.0;
    vec3 tile_offset = fract(receiver_position * 0.125) * 8.0 - 4.0;
    float weight = 0.0;
    while (mask != 0u) {
        int neighbor_index = findLSB(mask);
        mask &= mask - 1u;
        vec3 neighbor_offset = vec3(neighbor_index % 3, (neighbor_index / 9) % 3, (neighbor_index / 3) % 3) - 1.0;
        vec3 distance_to_tile = max(abs(tile_offset - 8.0 * neighbor_offset) - 4.0, vec3(0.0));
        float distance_squared = dot(distance_to_tile, distance_to_tile);
        if (distance_squared >= 25.0) continue;
        int other = lightTile(receiver_position + 8.0 * neighbor_offset);
        float density = smoothstep(0.5 * float(budget), float(budget + 1), float(lights[other]));
        weight = max(weight, density * (1.0 - smoothstep(0.0, 25.0, distance_squared)));
    }
    return weight;
}

// Rays to the four corners of a square emitter. A full cube projects to
// at least the light's width in both transverse axes. Its projected bounds
// therefore clip a rectangle anchored at one or more of those corners.
vec2 projectedOccluder(vec3 receiver_position, vec3 to_light, vec3 block_min, int axis, vec2 corner, float radius) {
    int width_axis = (axis + 1) % 3, height_axis = (axis + 2) % 3;
    vec3 relative_min = block_min - receiver_position;
    vec3 relative_max = relative_min + 1.0;
    float front = max(0.0001, min(relative_min[axis] / to_light[axis], relative_max[axis] / to_light[axis]));
    float back = max(front, max(relative_min[axis] / to_light[axis], relative_max[axis] / to_light[axis]));
    vec2 lower = vec2(relative_min[width_axis], relative_min[height_axis]);
    vec2 upper = vec2(relative_max[width_axis], relative_max[height_axis]);
    vec2 corner_extent = mix(-lower, upper, lessThan(corner, vec2(0.0)));
    vec2 edge = max(corner_extent / front, corner_extent / back)
                + corner * vec2(to_light[width_axis], to_light[height_axis]);
    return clamp(0.5 + 0.5 * edge / radius, 0.0, 1.0);
}

// Exact area of the complement of four corner rectangles. Sweep along U
// between the sorted rectangle edges and subtract the union along V.
float apertureArea(vec4 widths, vec4 heights) {
    vec4 edges = vec4(widths.xy, 1.0 - widths.zw);
    vec4 sorted_pairs = vec4(min(edges.xy, edges.zw), max(edges.xy, edges.zw));
    vec4 sorted_halves = vec4(min(sorted_pairs.xz, sorted_pairs.yw), max(sorted_pairs.xz, sorted_pairs.yw));
    vec4 sorted_edges = vec4(sorted_halves.x, min(sorted_halves.y, sorted_halves.z),
                             max(sorted_halves.y, sorted_halves.z), sorted_halves.w);
    float area = 0.0, strip_start = 0.0;
    for (int strip = 0; strip <= 4; strip++) {
        float strip_end = strip < 4 ? sorted_edges[strip] : 1.0;
        float midpoint = 0.5 * (strip_start + strip_end);
        vec4 blocked_heights =
            heights * vec4(lessThan(vec4(midpoint, midpoint, 1.0 - midpoint, 1.0 - midpoint), widths));
        float from_bottom = max(blocked_heights.x, blocked_heights.z);
        float from_top = max(blocked_heights.y, blocked_heights.w);
        area += max(0.0, 1.0 - from_bottom - from_top) * (strip_end - strip_start);
        strip_start = strip_end;
    }
    return area;
}

// A fully classified hull has no cutouts, water or partial geometry.
// Find the first whole occluder without carrying general hit state.
bool cubeRay(vec3 ray_origin, vec3 ray_direction, ivec3 target, out vec3 box) {
    ivec3 cell = ivec3(floor(ray_origin));
    ivec3 cell_step = 2 * ivec3(greaterThanEqual(ray_direction, vec3(0.0))) - 1;
    vec3 inverse_direction = vec3(cell_step) / max(abs(ray_direction), vec3(1e-20));
    ivec3 exit_face = max(cell_step, ivec3(0));
    // A 14 m light radius plus subcell offsets crosses at most 26 planes.
    for (int crossing = 0; crossing < 27; crossing++) {
        if (cell == target) break;
        if (worldKind(worldLoad(cell)) == KV_SOLID) {
            box = vec3(cell);
            return true;
        }
        precise vec3 face_distances = (vec3(cell + exit_face) - ray_origin) * inverse_direction;
        float nearest_face_distance = min(face_distances.x, min(face_distances.y, face_distances.z));
        cell += ivec3(lessThanEqual(face_distances, vec3(nearest_face_distance))) * cell_step;
    }
    return false;
}

// The corner-rectangle proof applies only to solid cubes. Sample the
// interior of the source for arbitrary silhouettes, including gaps entirely
// surrounded by opaque edges. Shift the lattice with the same blue noise
// as the solar disk, so the sample boundaries cannot project as stripes.
vec3 apertureLight(vec3 receiver_position, vec3 to_light, ivec3 cell, float radius, float contribution) {
    vec2 shift = shadowShift(ivec2(gl_FragCoord.xy));
    // Spend the full budget on strong local lights, highlights, and frames
    // without temporal integration. Never use the first few hits to decide.
    float budget = float(LAMP_SAMPLES);
    if (temporal_sampling_enabled && frameCounter > 1)
        budget = mix(5.0, budget, smoothstep(0.0, 1.0, contribution));
    LampBeam beam = LampBeam(receiver_position, to_light, radius, vec3(shift, fract(shift.x + shift.y)),
                             int(ceil(budget)), budget);
    vec3 sum = vec3(0.0);
    for (int sample_index = 0; sample_index < beam.samples; sample_index++)
        sum += lampWeight(beam, sample_index) * lampSegment(beam.origin, lampRay(beam, sample_index), cell);
    return sum / budget;
}

vec3 lampVisibility(vec3 receiver_position, vec3 to_light, vec3 light_direction, ivec3 cell, uint type,
                    bool only_cubes, float contribution) {
    float radius = emitterRadius(type);
    if (!only_cubes) return apertureLight(receiver_position, to_light, cell, radius, contribution);
    vec3 absolute_direction = abs(light_direction);
    int axis = absolute_direction.x > max(absolute_direction.y, absolute_direction.z) ? 0
               : absolute_direction.y > absolute_direction.z                          ? 1
                                                                                      : 2;
    vec4 width = vec4(0.0), height = vec4(0.0);
    for (int corner_index = 0; corner_index < 4; corner_index++) {
        vec2 corner = 2.0 * vec2(corner_index >> 1, corner_index & 1) - 1.0;
        vec3 corner_ray = to_light;
        corner_ray[(axis + 1) % 3] += radius * corner.x;
        corner_ray[(axis + 2) % 3] += radius * corner.y;
        corner_ray = normalize(corner_ray);
        vec3 box;
        if (cubeRay(receiver_position, corner_ray, cell, box)) {
            vec2 size = projectedOccluder(receiver_position, to_light, box, axis, corner, radius);
            width[corner_index] = size.x;
            height[corner_index] = size.y;
        }
    }
    return vec3(apertureArea(width, height));
}

// The sparse list and dense brick mask describe the same world lights.
// Walk the latter lazily so a dense group never truncates the source set.
struct LampCursor {
    int index;
    uvec2 bricks;
    ivec3 brick;
    uvec2 points;
};

bool nextLamp(inout LampCursor cursor, int tile, int count, vec3 receiver_position, out ivec3 cell, out uint bit) {
    if (count <= DETAIL_LIMIT) {
        if (cursor.index == count) return false;
        bit = 1u << cursor.index;
        cell = emitterCell(tile, cursor.index++);
        return true;
    }
    bit = 0u;
    while ((cursor.points.x | cursor.points.y) == 0u) {
        if ((cursor.bricks.x | cursor.bricks.y) == 0u) return false;
        ivec3 base = ivec3(floor(receiver_position)) & ~7;
        cursor.brick = base + 4 * (worldOffset4(worldTakeBit(cursor.bricks)) - 1);
        vec3 distance_to_brick = max(abs(vec3(cursor.brick) + 2.0 - receiver_position) - 2.0, vec3(0.0));
        if (dot(distance_to_brick, distance_to_brick) >= NEAR_LAMP_RADIUS * NEAR_LAMP_RADIUS) continue;
        cursor.points = worldPointMask(cursor.brick);
    }
    cell = worldTakePoint(cursor.points, cursor.brick);
    return true;
}

vec3 localRadiance(vec3 receiver_position, ivec3 owner, vec3 surface_normal, vec3 distant, Highlight specular_lobe,
                   vec3 diffuse, float background, bool secondary, out vec3 specular) {
    specular = vec3(0.0);
    int tile = lightTile(receiver_position);
    int count = int(lights[tile]);
    if (count == 0) return distant;
    ivec3 receiver = ivec3(floor(receiver_position));
    bool dense = count > DETAIL_LIMIT;
    float detail = secondary || dense ? 0.0 : 1.0 - crowdCoverage(tile, receiver_position, DETAIL_LIMIT);
    vec3 sum = distant * (1.0 - detail);
    LampCursor cursor = LampCursor(0, uvec2(0), ivec3(0), uvec2(0));
    if (dense) cursor.bricks = uvec2(lights[tile + 2], lights[tile + 3]);
    uvec2 status = uvec2(0u);
    uint cube_only_mask = 0u;
    ivec3 probe_cell = receiver - gridBase();
    if (!dense && inGrid(probe_cell)) {
        int first_lobe = 3 * gridIndex(probe_cell);
        status = filteredLobe(first_lobe) >> 24;
        cube_only_mask = filteredLobe(first_lobe + 1).x >> 24;
    }
    for (;;) {
        ivec3 cell;
        uint lamp_bit;
        if (!nextLamp(cursor, tile, count, receiver_position, cell, lamp_bit)) break;
        if ((status.y & lamp_bit) != 0u || cell == owner) continue;
        uvec2 emitter = worldLoad(cell);
        vec3 to_light = lampCenter(cell, worldKind(emitter)) - receiver_position;
        float distance_squared = dot(to_light, to_light);
        float weight = mix(nearLampWeight(distance_squared), 1.0, detail);
        float intensity =
            weight * lampIntensity(worldEmission(emitter), distance_squared, worldKind(emitter) == KV_SOLID);
        if (intensity <= 0.0) continue;
        vec3 light_direction = to_light * inversesqrt(max(0.0001, distance_squared));
        float light_cosine = dot(surface_normal, light_direction);
        if (light_cosine <= 0.001) continue;
        vec3 highlight = vec3(0.0);
        if (specular_lobe.alpha2 > 0.0) {
            float emitter_radius = emitterRadius(worldKind(emitter));
            float angular_radius_squared =
                emitter_radius * emitter_radius / (distance_squared + emitter_radius * emitter_radius);
            highlight = max(0.0, dot(specular_lobe.normal, light_direction))
                        * ggx(specular_lobe, light_direction, angular_radius_squared);
        }
        vec3 source = worldTint(emitter) * intensity;
        vec3 transmittance = vec3(1.0);
        if ((status.x & lamp_bit) == 0u && cell != receiver) {
            if (secondary) {
                transmittance = unpackUnorm4x8(distantLight(lampIndex(receiver)).x).rgb;
            } else {
                // Estimate the shadow's contrast before tracing. A bright
                // specular response can dominate even on a dark conductor.
                vec3 lit = (light_cosine * diffuse + highlight) * source * KV_LAMPS;
                float peak_radiance = max(lit.x, max(lit.y, lit.z));
                float contribution = peak_radiance / (peak_radiance + background);
                bool only_cubes = (cube_only_mask & lamp_bit) != 0u;
                transmittance = lampVisibility(receiver_position, to_light, light_direction, cell,
                                               worldKind(emitter), only_cubes, contribution);
            }
        }
        if (!secondary && cell != receiver && distance_squared < 100.0 && peak(transmittance) > 0.01) {
            uint kind = worldKind(emitter);
            float halfExtent = kind == KV_SOLID ? 0.5 : max(emitterRadius(kind), 0.2);
            float halfSpan =
                halfExtent / max(abs(light_direction.x), max(abs(light_direction.y), abs(light_direction.z)));
            float contact_range = min(sqrt(distance_squared) - halfSpan - 0.08, 1.25);
            transmittance *=
                screenContactShadow(receiver_position - eyePoint(), surface_normal, light_direction, contact_range);
        }
        source *= transmittance;
        sum += source * light_cosine;
        specular += source * highlight;
    }
    return sum;
}
