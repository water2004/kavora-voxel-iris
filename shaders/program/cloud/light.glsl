#include "/lib/cloud/cloud_material.glsl"
layout(rg8) uniform writeonly image3D opticalOut;

// Store sqrt(optical depth / 48), not radiance. Directional scattering
// can then use the same long paths in the view, reflections and at night.

// The eye stays within four material cells of the snapped origin.
// Trilinear optical filtering can reach two more cells along each axis.
bool opticalSupport(ivec2 local, int level) {
    vec2 center_distance = abs(vec2(local) - 127.0);
    vec2 nearBox = max(vec2(0.0), center_distance - 6.0625);
    vec2 farBox = center_distance + 6.0625;
    float invPitch = cloudResidual[level].w;
    float outer = CLOUD_END[level] * invPitch;
    float inner = vec4(0.0, CLOUD_JOIN.xyz)[level] * invPitch;
    return dot(nearBox, nearBox) <= outer * outer && dot(farBox, farBox) >= inner * inner;
}

bool opticalDue(ivec2 local, int level, int batch) {
    bool reuse = batch != 0 && cloudRelight == 0;
    if (reuse && !cloudDirty(level)) return false;
    if (!opticalSupport(local, level)) return false;
    // Refill newly reachable columns on this frame, including those
    // entering through the inner boundary of an outer cascade.
    return !reuse || cloudNew(local, level) || !opticalSupport(local + cloudWindow[level].zw, level);
}

float opticalOpacity(int level, vec2 horizontal_position, int upper_layer) {
    float layer_thickness = cloudHeight(float(2 * upper_layer + 2)) - cloudHeight(float(2 * upper_layer));
    float mass = bulkWater(fetchMaterial(level, horizontal_position, float(2 * upper_layer + 1)));
    return mass * cloud_extinction() * layer_thickness;
}

// Optical centres are at odd material coordinates. Both members of
// the vertical pair, including all trilinear taps, lie inside one brick.
vec2 pairOpacity(int level, vec2 horizontal_position, int upper_layer, float gap) {
    if (gap > 0.5 / 255.0) return vec2(0.0);
    return vec2(opticalOpacity(level, horizontal_position, upper_layer),
                opticalOpacity(level, horizontal_position, upper_layer - 1));
}

vec2 pairSky(vec2 opacity, inout float upper) {
    vec2 sky;
    sky.x = upper + 0.5 * opacity.x;
    upper += opacity.x;
    sky.y = upper + 0.5 * opacity.y;
    upper += opacity.y;
    return sky;
}

// Adjacent optical heights share all horizontalScratch ray coordinates. Keep
// independent termination and sample the same material at each height.
vec2 opticalSun(int level, vec2 horizontal_position, int upper_layer, vec3 light) {
    vec2 pair_heights = vec2(cloudHeight(float(2 * upper_layer + 1)), cloudHeight(float(2 * upper_layer - 1)));
    vec2 optical_depth = vec2(0.0);
    float interval_start = CLOUD_NEAR_SUN;
    float stepLength = 18.0 + cloudResidual[level].z * 0.38;
    for (int step_index = 0; step_index < 13; step_index++) {
        float sample_distance = interval_start + 0.45 * stepLength;
        vec2 sample_heights = pair_heights + sample_distance * light.y;
        bool high = sample_heights.x > CLOUD_BASE && sample_heights.x < CLOUD_BASE + CLOUD_EXTENT
                    && optical_depth.x <= 32.0;
        bool low = sample_heights.y > CLOUD_BASE && sample_heights.y < CLOUD_BASE + CLOUD_EXTENT
                   && optical_depth.y <= 32.0;
        if (!high && !low) break;
        vec2 sample_xz = horizontal_position + sample_distance * light.xz;
        float horizontal_distance = length(sample_xz);
        if (horizontal_distance <= CLOUD_RANGE) {
            int sample_level = cloudLevel(horizontal_distance);
            float weight = stepLength * cloud_extinction();
            if (high)
                optical_depth.x += bulkWater(materialAt(sample_level, sample_xz, heightCell(sample_heights.x),
                                                        horizontal_distance))
                                   * weight;
            if (low)
                optical_depth.y += bulkWater(materialAt(sample_level, sample_xz, heightCell(sample_heights.y),
                                                        horizontal_distance))
                                   * weight;
        }
        interval_start += stepLength;
        stepLength *= 1.46;
    }
    return optical_depth;
}

void storePair(ivec3 output_cell, int level, vec2 horizontal_position, int upper_layer, vec3 light, vec2 sky,
               bool lit) {
    vec2 optical_depth = lit ? opticalSun(level, horizontal_position, upper_layer, light) : vec2(0.0);
    imageStore(opticalOut, output_cell, vec4(sqrt(vec2(optical_depth.x, sky.x) / vec2(48.0, 192.0)), 0.0, 0.0));
    imageStore(opticalOut, output_cell - ivec3(0, 0, 1),
               vec4(sqrt(vec2(optical_depth.y, sky.y) / vec2(48.0, 192.0)), 0.0, 0.0));
}

// 8x8 workgroup, eight columns, 32 vertical pairs per column. Each
// invocation owns four pairs. Neighbouring rows read neighbouring pairs.
shared vec2 slabs[32 * 8];

void main() {
    ivec3 id = ivec3(gl_GlobalInvocationID);
    int level = id.z;
    int slab_column = id.x & 7;
    int row = id.y & 7;
    bool split = cloudRelight == 0 && !cloudDirty(level);
    int batch = split ? 0 : (id.x >> 5) + 4 * (id.y >> 6);
    int slice = (5 * frameCounter + batch) & 7;
    // A compact 2x4 footprint keeps nearby columns in the same wave.
    ivec2 tile = split ? ivec2((id.x >> 3) * 2 + (slab_column & 1), (id.y >> 3) * 4 + (slab_column >> 1))
                       : id.xy & ivec2(31, 63);
    ivec2 local = 2 * (tile * ivec2(4, 2) + ivec2(slice & 3, slice >> 2));
    bool update_due = opticalDue(local, level, batch);
    ivec2 cell = cloudWindow[level].xy + local - 128;
    vec2 horizontal_position = (vec2(local) - 127.0) * cloudResidual[level].z - cloudResidual[level].xy;
    ivec2 brick = (cell >> 2) & 63;
    uint sunMask = 0u;
    if (split && update_due) {
        for (int iteration = 0; iteration < 4; iteration++) {
            int top_down_index = row + 8 * iteration;
            int brick_height = 31 - top_down_index;
            float gap = texelFetch(clearanceTex, ivec3(brick, brick_height + level * 32), 0).r;
            if (gap < 1.75 / 255.0) sunMask |= 1u << iteration;
            slabs[8 * top_down_index + slab_column] =
                pairOpacity(level, horizontal_position, 2 * brick_height + 1, gap);
        }
    }
    barrier();
    // One lane per column replays the exact top-down optical sum.
    // No floating-point reassociation, even for very thin layers.
    if (split && update_due && row == 0) {
        float above = 0.0;
        for (int top_down_index = 0; top_down_index < 32; top_down_index++)
            slabs[8 * top_down_index + slab_column] = pairSky(slabs[8 * top_down_index + slab_column], above);
    }
    barrier();
    if (!update_due) return;
    float upper = 0.0;
    vec3 light = cloudLight();
    for (int iteration = 0; iteration < (split ? 4 : 32); iteration++) {
        int top_down_index = split ? row + 8 * iteration : iteration;
        int brick_height = 31 - top_down_index;
        int upper_layer = 2 * brick_height + 1;
        vec2 sky;
        bool lit;
        if (split) {
            sky = slabs[8 * top_down_index + slab_column];
            lit = (sunMask & (1u << iteration)) != 0u;
        } else {
            // Scrolls and cuts need more than one batch. Keep the
            // original column schedule and update every exposed strip.
            float gap = texelFetch(clearanceTex, ivec3(brick, brick_height + level * 32), 0).r;
            sky = pairSky(pairOpacity(level, horizontal_position, upper_layer, gap), upper);
            lit = gap < 1.75 / 255.0;
        }
        storePair(ivec3((cell >> 1) & 127, upper_layer + level * 64), level, horizontal_position, upper_layer,
                  light, sky, lit);
    }
}
