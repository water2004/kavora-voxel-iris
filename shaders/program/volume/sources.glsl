#include "/lib/core/scene_depth.glsl"
#include "/lib/light/field.glsl"
#include "/lib/light/lamp_geometry.glsl"
#include "/lib/world/regional_lamps.glsl"
#include "/lib/volume/froxel_grid.glsl"

// Iris reads the dispatch extent as a literal. Match regional_extent,
// with one lane per 4x4x4 source brick in the section.
layout(local_size_x = 64) in;
const ivec3 workGroups = ivec3(32, 16, 32);

// The regional directory contains sources, not intervening walls. Check
// their projected apertures against opaque terrain. The front of a full
// block can lie half a diagonal in front of its centre.
float visible_emitter(vec3 position) {
    vec3 projected = project_to_screen(position);
    if (projected.z <= 0.0) return 0.0;
    float support = screen_edge_support(projected.xy, float(KV_FOG_PIXEL));
    if (support == 0.0) return 0.0;
    SceneHit front = opaque_hit(projected.xy);
    if (!front.found) return support;
    float gap = length(position) - length(front.position);
    return support * (1.0 - smoothstep(0.87, 1.5, gap));
}

// Preserve total flux and its first two spatial moments. A single lamp
// retains its aperture. A group broadens according to its actual extent.
uvec2 fog_source(int brick_index, vec3 brick_origin) {
    LampBrick lamps = read_lamp_brick(brick_index);
    uvec2 cells = lamps.cells;
    vec3 flux = vec3(0.0), weighted_center = vec3(0.0);
    float second_moment = 0.0;
    while ((cells.x | cells.y) != 0u) {
        int cell = take_first_bit(cells);
        RegionalLamp light = read_lamp(brick_index, cell, lamps.representative);
        int material = block_material(light.block_class);
        vec3 tint = emitter_tint(material, light.tint);
        BlockLamp lamp = block_lamp(light.block_class, light.model, light.level / 15.0, tint);
        // Share the same E/pi to mean incident light conversion as the
        // near field. Attached faces already divide the block's flux.
        vec3 radiance = lamp.tint * (0.25 * lamp_power(lamp.normalized_level));
        while (lamp.parts != 0u) {
            LampGeometry shape = take_lamp_part(lamp);
            vec3 center = vec3(brick_offset_from_bit(cell)) + shape.center;
            vec3 power = radiance * visible_emitter(brick_origin + center);
            float weight = luminance(power);
            flux += power;
            weighted_center += center * weight;
            second_moment += (dot(center, center) + lamp_spread_squared(shape.radius)) * weight;
        }
    }
    float intensity = luminance(flux);
    if (intensity <= 0.0) return uvec2(0u);
    vec3 center = weighted_center / intensity;
    float spread = max(filament_spread_squared, second_moment / intensity - dot(center, center));
    return uvec2(pack_lamp_lobe(flux), packUnorm4x8(vec4(center, sqrt(spread)) / float(brick_edge)));
}

void main() {
    if (!needs_volume_grid() || !camera_ready() || (KV_FOG_LAMPS == 0.0 && isEyeInWater != 1)) return;
    ivec3 section = ivec3(gl_WorkGroupID);
    int page = regional_section_index(section);
    uvec2 bricks = vanilla_lamp_bricks[page] | glow_lamp_bricks[page];
    int index = int(gl_LocalInvocationIndex);
    if ((bricks[index >> 5] & (1u << (index & 31))) == 0u) return;
    vec3 origin = vec3(section * section_edge + brick_offset_from_bit(index) * brick_edge) - regional_position(vec3(0.0));
    int brick_index = regional_brick_index(page, index);
    uvec2 source = fog_source(brick_index, origin);
    uint slot = fog_source_address(brick_index);
    directory[slot] = source.x;
    directory[slot + 1u] = source.y;
}
