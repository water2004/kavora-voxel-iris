#include "/lib/world/shape_pool.glsl"
#include "/lib/world/item_capture.glsl"
#include "/lib/light/lamp_cache.glsl"
#include "/lib/world/face_material.glsl"
#include "/lib/surface/vegetation.glsl"
#include "/lib/surface/lab_pbr.glsl"
layout(local_size_x = 64) in;
const ivec3 workGroups = ivec3(16384, 1, 1);
uniform sampler2D blockSpecular;
uniform sampler2D blockAtlas;
shared vec4 emitted_light[gl_WorkGroupSize.x];
shared vec4 spatial_moments[gl_WorkGroupSize.x];
shared vec2 mask_range[gl_WorkGroupSize.x];

// The previous frame's terrain and shadow streams identify the atlas tile.
// Inspect a tile once on discovery. A single emissive texel makes its entire
// mask authoritative, including intentionally unlit pixels and cutouts.
void inspect_emission_mask(uint index) {
    uint lane = gl_LocalInvocationIndex;
    uvec4 entry = emission_masks[index];
    if (entry.x == 0u || entry.y == 0u || entry.z != 0u) return;
    vec4 flux = vec4(0.0);
    vec4 moments = vec4(0.0);
    vec2 limits = vec2(1.0);
    ivec2 atlas_size = textureSize(blockSpecular, 0);
    vec2 lower, upper;
    sprite_texel_bounds(unpack_sprite(entry.xy), vec2(atlas_size), lower, upper);
    ivec2 first_pixel = clamp(ivec2(lower), ivec2(0), atlas_size);
    ivec2 end_pixel = clamp(ivec2(upper), first_pixel, atlas_size);
    ivec2 sprite_size = end_pixel - first_pixel;
    int pixel_count = sprite_size.x * sprite_size.y;
    for (int texel_index = int(lane); texel_index < pixel_count; texel_index += int(gl_WorkGroupSize.x)) {
        ivec2 atlas_pixel = first_pixel + ivec2(texel_index % sprite_size.x, texel_index / sprite_size.x);
        float specular_alpha = texelFetch(blockSpecular, atlas_pixel, 0).a;
        float mask = emission_mask(specular_alpha);
        limits = min(limits, vec2(mask, -mask));
        if (mask <= 0.0) continue;
        vec2 uv = (vec2(atlas_pixel) + 0.5) / atlas_size;
        vec4 paint = textureLod(blockAtlas, uv, 0.0);
        float weight = paint.a * mask * lab_pbr_emission_scale;
        vec3 radiance = paint.rgb * paint.rgb * weight;
        flux += vec4(radiance, weight);
        vec2 local_uv = (vec2(atlas_pixel - first_pixel) + 0.5) / sprite_size;
        // Each texel has finite area even for a one-pixel filament.
        vec2 second = local_uv * local_uv + (1.0 / 12.0) / (vec2(sprite_size) * sprite_size);
        moments += luminance(radiance) * vec4(local_uv, second);
    }
    emitted_light[lane] = flux;
    spatial_moments[lane] = moments;
    mask_range[lane] = limits;
    for (uint stride = gl_WorkGroupSize.x / 2u; stride > 0u; stride >>= 1u) {
        barrier();
        if (lane < stride) {
            emitted_light[lane] += emitted_light[lane + stride];
            spatial_moments[lane] += spatial_moments[lane + stride];
            mask_range[lane] = min(mask_range[lane], mask_range[lane + stride]);
        }
    }
    if (lane == 0u) {
        vec4 total = emitted_light[0];
        float coverage = total.a / max(1.0, float(pixel_count));
        vec3 paint = sqrt(total.rgb / max(total.a, 1e-10));
        vec4 mean = spatial_moments[0] / max(luminance(total.rgb), 1e-10);
        // A uniform strip of width w has variance w²/12.
        vec2 width = sqrt(max(vec2(0.0), 12.0 * (mean.zw - mean.xy * mean.xy)));
        emission_apertures[index] = packUnorm4x8(vec4(mean.xy, width));
        bool varying_mask = mask_range[0].x < -mask_range[0].y;
        emission_masks[index].zw = pack_emission_profile(paint, coverage, varying_mask);
    }
}

void main() {
    if (gl_WorkGroupID.x < emission_mask_capacity) inspect_emission_mask(gl_WorkGroupID.x);
    uint invocation_index = gl_GlobalInvocationID.x;
    if (invocation_index == 0u) {
        wind_basis[current_frame_slot()] = current_wind_basis();
        item_corner_count = 0u;
    }
    if (KV_ITEM_LIGHTS > 0.0) lamp_data[item_light_base + invocation_index].x = 0u;
    if (invocation_index < uint(local_brick_count)) {
        item_vertex_heads[invocation_index] = 0u;
        item_brick_heads[invocation_index] = 0u;
    }
    if (detailed_block_shadows) {
        if (invocation_index == 0u) {
            corner_count = 0u;
            shape_mask_count = 0u;
            panel_count = 0u;
        }
        directory[cell_geometry_base + invocation_index] = 0u;
    }
    if (invocation_index < uint(column_surfaces.length())) {
        column_surfaces[invocation_index] = uvec2(0u);
        weather_roofs[invocation_index] = 0u;
        if (is_overworld && KV_WET > 0.0) {
            // A wrapped slot belongs to a new world column on the entering edge.
            ivec2 column = ivec2(invocation_index % uint(voxel_extent.x), invocation_index / uint(voxel_extent.x));
            ivec2 previous = column + voxel_origin().xz - cell_origin_at(previousCameraPositionInt).xz;
            if (frameCounter <= 1 || wetness * KV_WET < 0.5 / 255.0
                || any(greaterThanEqual(uvec2(previous), uvec2(voxel_extent.xz))))
                rain_exposure[rain_exposure_index(column)] = unobserved_column;
        }
    }
    if (invocation_index < lamp_slot_count) {
        directory[invocation_index] = 0u;
        directory[lamp_model_base + invocation_index] = 0u;
    }
    if (invocation_index < uint(vanilla_lamp_bricks.length()))
        vanilla_lamp_bricks[invocation_index] = glow_lamp_bricks[invocation_index] = uvec2(0u);
    if (invocation_index < sprite_slot_count) {
        uint slot = sprite_address(invocation_index);
        directory[slot] = directory[slot + 1u] = 0u;
    }
    for (uint face = 0u; face < 6u; face++)
        directory[face_table_base + invocation_index + uint(voxel_count) * face] = 0u;
    uint slot = regional_brick_address(int(invocation_index));
    directory[slot] = directory[slot + 1u] = directory[slot + 2u] = 0u;
}
