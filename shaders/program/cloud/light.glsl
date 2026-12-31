#include "/lib/cloud/cloud_material.glsl"
#include "/lib/cloud/ice_field.glsl"
layout(rg8) uniform writeonly image3D opticalOut;

// Each optical texel spans two material cells on each axis. Its center
// lies one material cell beyond the lower corner passed to inside_optical_coverage.
const int optical_layers = cloud_layers_per_level / cloud_optical_stride;
const int optical_center_offset = cloud_optical_stride / 2;

vec2 optical_offset_from_center(ivec2 local) {
    return vec2(local) - float(cloud_window_width / 2 - optical_center_offset);
}

float optical_layer_center(int layer) {
    return float(cloud_optical_stride * layer + optical_center_offset);
}

// The eye stays within four material cells of the snapped origin.
// Trilinear optical filtering can reach two more cells along each axis.
bool inside_optical_coverage(ivec2 local, int level) {
    vec2 center_distance = abs(optical_offset_from_center(local));
    const float support_margin = 0.5 * float(cloud_scroll_step) + float(cloud_optical_stride) + 0.0625;
    vec2 near_box = max(vec2(0.0), center_distance - support_margin);
    vec2 far_box = center_distance + support_margin;
    float inverse_pitch = cloud_grid_offsets[level].w;
    float outer = CLOUD_END[level] * inverse_pitch;
    float inner = vec4(0.0, CLOUD_JOIN.xyz)[level] * inverse_pitch;
    return dot(near_box, near_box) <= outer * outer && dot(far_box, far_box) >= inner * inner;
}

bool optical_update_due(ivec2 local, int level, int batch) {
    bool reuse = batch != 0 && refresh_optical_depth == 0;
    if (reuse && !cloud_window_moved(level)) return false;
    if (!inside_optical_coverage(local, level)) return false;
    // Refill newly reachable columns on this frame, including those
    // entering through the inner boundary of an outer cascade.
    return !reuse || is_new_cloud_column(local, level) || !inside_optical_coverage(local + cloud_windows[level].zw, level);
}

float layer_optical_depth(int level, vec2 horizontal_position, int layer) {
    int bottom = cloud_optical_stride * layer;
    float layer_thickness = cloud_altitude(float(bottom + cloud_optical_stride)) - cloud_altitude(float(bottom));
    float mass = bulk_water_density(fetch_cloud_material(level, horizontal_position, optical_layer_center(layer)));
    return mass * cloud_extinction() * layer_thickness;
}

// Each four-cell brick contains one optical pair. The first pair's
// upper and lower centers are material heights 3 and 1 respectively.
int upper_optical_layer(int brick_height) {
    return 2 * brick_height + 1;
}

vec2 pair_optical_depth(int level, vec2 horizontal_position, int upper_layer, float gap) {
    if (gap > 0.5 / 255.0) return vec2(0.0);
    return vec2(layer_optical_depth(level, horizontal_position, upper_layer),
                layer_optical_depth(level, horizontal_position, upper_layer - 1));
}

vec2 integrate_sky_pair(vec2 opacity, inout float upper) {
    vec2 sky;
    sky.x = upper + 0.5 * opacity.x;
    upper += opacity.x;
    sky.y = upper + 0.5 * opacity.y;
    upper += opacity.y;
    return sky;
}

// Adjacent optical heights share all horizontal ray coordinates. Keep
// independent termination and sample the same material at each height.
vec2 integrate_sun_pair(int level, vec2 horizontal_position, int upper_layer, vec3 light) {
    vec2 pair_heights = vec2(cloud_altitude(optical_layer_center(upper_layer)),
                             cloud_altitude(optical_layer_center(upper_layer - 1)));
    vec2 optical_depth = vec2(0.0);
    float interval_start = CLOUD_NEAR_SUN;
    float step_length = 18.0 + cloud_grid_offsets[level].z * 0.38;
    for (int step_index = 0; step_index < 13; step_index++) {
        float sample_distance = interval_start + 0.45 * step_length;
        vec2 sample_heights = pair_heights + sample_distance * light.y;
        bool high = sample_heights.x > CLOUD_BASE && sample_heights.x < CLOUD_BASE + CLOUD_EXTENT
                    && optical_depth.x <= 32.0;
        bool low = sample_heights.y > CLOUD_BASE && sample_heights.y < CLOUD_BASE + CLOUD_EXTENT
                   && optical_depth.y <= 32.0;
        if (!high && !low) break;
        vec2 sample_xz = horizontal_position + sample_distance * light.xz;
        float horizontal_distance = length(sample_xz);
        if (horizontal_distance <= CLOUD_RANGE) {
            int sample_level = cloud_cascade(horizontal_distance);
            float weight = step_length * cloud_extinction();
            if (high) {
                float layer = cloud_height_cell(sample_heights.x);
                vec4 material = sample_cloud_material(sample_level, sample_xz, layer, horizontal_distance);
                optical_depth.x += bulk_water_density(material) * weight;
            }
            if (low) {
                float layer = cloud_height_cell(sample_heights.y);
                vec4 material = sample_cloud_material(sample_level, sample_xz, layer, horizontal_distance);
                optical_depth.y += bulk_water_density(material) * weight;
            }
        }
        interval_start += step_length;
        step_length *= 1.46;
    }
    // The solar footprint at ice height is wider than an optical pair.
    // Encode its depth once, without applying the liquid extinction twice.
    vec3 center = vec3(horizontal_position.x, 0.5 * (pair_heights.x + pair_heights.y), horizontal_position.y);
    return optical_depth + incident_ice_depth(center, light) / LIQUID_BEAM_EXTINCTION;
}

void store_optical_pair(ivec2 optical_column, int level, vec2 horizontal_position, int upper_layer,
                        vec3 light, vec2 sky, bool lit) {
    vec2 sun = lit ? integrate_sun_pair(level, horizontal_position, upper_layer, light) : vec2(0.0);
    ivec3 upper_texel = ivec3(optical_column, level * optical_layers + upper_layer);
    imageStore(opticalOut, upper_texel, vec4(sqrt(vec2(sun.x, sky.x) / cloud_depth_scale), 0.0, 0.0));
    imageStore(opticalOut, upper_texel - ivec3(0, 0, 1),
               vec4(sqrt(vec2(sun.y, sky.y) / cloud_depth_scale), 0.0, 0.0));
}

// Split mode assigns the 32 pairs in each column to eight workgroup
// rows. A full refresh instead walks the entire column on one lane.
const int pairs_per_row = cloud_brick_layers / 8;
shared vec2 slabs[cloud_brick_layers * 8];

void main() {
    ivec3 id = ivec3(gl_GlobalInvocationID);
    int level = id.z;
    int slab_column = id.x & 7;
    int row = id.y & 7;
    bool split = refresh_optical_depth == 0 && !cloud_window_moved(level);
    int batch = split ? 0 : (id.x >> 5) + 4 * (id.y >> 6);
    int slice = (5 * frameCounter + batch) & 7;
    // A compact 2x4 footprint keeps nearby columns in the same wave.
    ivec2 tile = split ? ivec2((id.x >> 3) * 2 + (slab_column & 1), (id.y >> 3) * 4 + (slab_column >> 1))
                       : id.xy & ivec2(31, 63);
    ivec2 local = cloud_optical_stride * (tile * ivec2(4, 2) + ivec2(slice & 3, slice >> 2));
    bool update_due = optical_update_due(local, level, batch);
    vec2 horizontal_position = optical_offset_from_center(local) * cloud_grid_offsets[level].z - cloud_grid_offsets[level].xy;
    ivec2 column = wrapped_cloud_column(cloud_column(level, local));
    ivec2 optical_column = column / cloud_optical_stride;
    ivec2 brick = column / cloud_brick_edge;
    uint sun_mask = 0u;
    if (split && update_due) {
        for (int iteration = 0; iteration < pairs_per_row; iteration++) {
            int top_down_index = row + 8 * iteration;
            int brick_height = cloud_brick_layers - 1 - top_down_index;
            float gap = cloud_clearance(level, brick, brick_height);
            if (gap < 1.75 / 255.0) sun_mask |= 1u << iteration;
            slabs[8 * top_down_index + slab_column] =
                pair_optical_depth(level, horizontal_position, upper_optical_layer(brick_height), gap);
        }
    }
    barrier();
    // One lane per column replays the exact top-down optical sum.
    // No floating-point reassociation, even for very thin layers.
    if (split && update_due && row == 0) {
        float above = 0.0;
        for (int top_down_index = 0; top_down_index < cloud_brick_layers; top_down_index++)
            slabs[8 * top_down_index + slab_column] = integrate_sky_pair(slabs[8 * top_down_index + slab_column], above);
    }
    barrier();
    if (!update_due) return;
    float upper = 0.0;
    vec3 light = cloud_light_direction();
    for (int iteration = 0; iteration < (split ? pairs_per_row : cloud_brick_layers); iteration++) {
        int top_down_index = split ? row + 8 * iteration : iteration;
        int brick_height = cloud_brick_layers - 1 - top_down_index;
        int upper_layer = upper_optical_layer(brick_height);
        vec2 sky;
        bool lit;
        if (split) {
            sky = slabs[8 * top_down_index + slab_column];
            lit = (sun_mask & (1u << iteration)) != 0u;
        } else {
            // Scrolls and cuts need more than one batch. Keep the
            // original column schedule and update every exposed strip.
            float gap = cloud_clearance(level, brick, brick_height);
            sky = integrate_sky_pair(pair_optical_depth(level, horizontal_position, upper_layer, gap), upper);
            lit = gap < 1.75 / 255.0;
        }
        store_optical_pair(optical_column, level, horizontal_position, upper_layer, light, sky, lit);
    }
}
