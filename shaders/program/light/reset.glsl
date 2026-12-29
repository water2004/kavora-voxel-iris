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
shared float emissive_area[gl_WorkGroupSize.x];

// The previous frame's terrain and shadow streams identify the atlas tile.
// Inspect a tile once on discovery. A single emissive texel makes its entire
// mask authoritative, including intentionally unlit pixels and cutouts.
void inspect_emission_mask(uint index) {
    uint lane = gl_LocalInvocationIndex;
    uvec4 entry = emission_masks[index];
    if (entry.x == 0u || entry.y == 0u || entry.z != 0u) return;
    float lane_area = 0.0;
    ivec2 atlas_size = textureSize(blockSpecular, 0);
    vec2 lower, upper;
    sprite_texel_bounds(entry.xy, vec2(atlas_size), lower, upper);
    ivec2 first_pixel = clamp(ivec2(lower), ivec2(0), atlas_size);
    ivec2 end_pixel = clamp(ivec2(upper), first_pixel, atlas_size);
    ivec2 sprite_size = end_pixel - first_pixel;
    int pixel_count = sprite_size.x * sprite_size.y;
    for (int texel_index = int(lane); texel_index < pixel_count; texel_index += int(gl_WorkGroupSize.x)) {
        ivec2 atlas_pixel = first_pixel + ivec2(texel_index % sprite_size.x, texel_index / sprite_size.x);
        float specular_alpha = texelFetch(blockSpecular, atlas_pixel, 0).a;
        if (specular_alpha > 0.0 && specular_alpha < 1.0) {
            vec2 uv = (vec2(atlas_pixel) + 0.5) / atlas_size;
            lane_area += specular_alpha * lab_pbr_emission_scale * textureLod(blockAtlas, uv, 0.0).a;
        }
    }
    emissive_area[lane] = lane_area;
    for (uint stride = gl_WorkGroupSize.x / 2u; stride > 0u; stride >>= 1u) {
        barrier();
        if (lane < stride) emissive_area[lane] += emissive_area[lane + stride];
    }
    if (lane == 0u) {
        float coverage = emissive_area[0] / max(1.0, float(pixel_count));
        emission_masks[index].zw = uvec2(1u, floatBitsToUint(coverage));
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
    if (invocation_index < uint(column_surfaces.length())) column_surfaces[invocation_index] = uvec2(0u);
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
