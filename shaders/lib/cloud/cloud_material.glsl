#include "/lib/cloud/cloud_grid.glsl"
uniform sampler3D materialTex;
uniform sampler3D clearanceTex;

vec4 fetchMaterial(int level, vec2 horizontal_position, float height_cell) {
    return periodic3D(materialTex, cloud_sample_uvw(level, horizontal_position, height_cell, 1.0));
}

vec4 materialAt(int level, vec2 horizontal_position, float height_cell, float horizontal_distance) {
    vec4 material_sample = fetchMaterial(level, horizontal_position, height_cell);
    float blend = smoothstep(CLOUD_JOIN[level], CLOUD_END[level], horizontal_distance);
    if (level < cloud_level_count - 1 && blend > 0.0)
        material_sample = mix(material_sample, fetchMaterial(level + 1, horizontal_position, height_cell), blend);
    if (level == cloud_level_count - 1) material_sample *= 1.0 - blend;
    return material_sample;
}

// The smooth density is the profile times the parcel's density
// multiplier. Erosion and its nonlinear transfer apply only to detailed
// samples (Schneider, Nubis Cubed, 2023, speaker notes pp. 90, 125).
float bulkWater(vec4 material_sample) {
    return material_sample.g;
}

float macroWater(vec3 sample_position) {
    if (sample_position.y <= CLOUD_BASE || sample_position.y >= CLOUD_BASE + CLOUD_EXTENT) return 0.0;
    float horizontal_distance = length(sample_position.xz);
    if (horizontal_distance > CLOUD_RANGE) return 0.0;
    vec4 material = materialAt(cloudLevel(horizontal_distance), sample_position.xz, heightCell(sample_position.y),
                               horizontal_distance);
    return bulkWater(material) * surviving_cloud_fraction(material);
}

// R8 encodes the chessboard distance in whole bricks. The optical pass
// can test normalized values directly. Ray stepping needs the integer count.
float cloud_clearance(int level, ivec2 brick_xz, int layer) {
    return texelFetch(clearanceTex, cloud_brick_texel(level, brick_xz, layer), 0).r;
}

// Empty distance is measured between 4 x 4 x 4 *bricks*. The distance
// transform gives a cube containing no occupied brick centres. Subtract
// half a brick and the trilinear footprint, then intersect this smaller
// box with the actual ray. Convert Y bounds through the inverse stretch.
float emptyStep(int level, vec2 horizontal_position, float height_cell, vec3 inverse_direction, vec3 direction) {
    vec3 brick_position =
        vec3(cloudGridXZ(level, horizontal_position), height_cell) * (1.0 / float(cloud_brick_edge));
    ivec3 brick = ivec3(floor(brick_position));
    int layer = clamp(brick.z, 0, cloud_brick_layers - 1);
    float distance = round(255.0 * cloud_clearance(level, brick.xy, layer));
    if (distance < 1.0) return 0.0;
    // At distance one a point can already lie within a neighbour's
    // interpolation footprint, even if the ray is heading away from it.
    vec3 delta = fract(brick_position) - 0.5;
    // Leave half a brick, half a material texel and a small rounding margin.
    float half_extent = distance - 0.626;
    if (any(greaterThanEqual(abs(delta), vec3(half_extent)))) return 0.0;
    vec3 face = float(cloud_brick_edge) * (half_extent - delta * direction.xzy);
    vec2 horizontal_distances = face.xy * cloudResidual[level].z * inverse_direction.xz;
    float bound = clamp(height_cell + direction.y * face.z, 0.0, float(cloud_layers_per_level));
    float vertical_distance = abs(cloudHeight(bound) - cloudHeight(height_cell)) * inverse_direction.y;
    if (bound <= 0.0 || bound >= float(cloud_layers_per_level)) vertical_distance = 1e8;
    return max(0.0, min(min(horizontal_distances.x, horizontal_distances.y), vertical_distance));
}
