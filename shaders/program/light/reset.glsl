#include "/lib/world/shape_pool.glsl"
#include "/lib/surface/vegetation.glsl"
layout(local_size_x = 64) in;
const ivec3 workGroups = ivec3(16384, 1, 1);
uniform sampler2D blockSpecular;
uniform sampler2D blockAtlas;
shared float fill[64];

// The previous frame's terrain and shadow streams identify the atlas tile.
// Inspect a tile once on discovery. A single emissive texel makes its entire
// mask authoritative, including intentionally unlit pixels and cutouts.
void inspectMask(uint index) {
    uint lane = gl_LocalInvocationIndex;
    uvec4 entry = spriteMasks[index];
    if (entry.x == 0u || entry.y == 0u || entry.z != 0u) return;
    float sum = 0.0;
    vec2 mid = unpackUnorm2x16(entry.x);
    vec2 halfSize = 0.5 * unpackUnorm2x16(entry.y);
    ivec2 size = textureSize(blockSpecular, 0);
    ivec2 begin = clamp(ivec2(round((mid - halfSize) * size)), ivec2(0), size);
    ivec2 end = clamp(ivec2(round((mid + halfSize) * size)), begin, size);
    ivec2 span = end - begin;
    for (int texel_index = int(lane); texel_index < span.x * span.y; texel_index += 64) {
        ivec2 atlas_pixel = begin + ivec2(texel_index % span.x, texel_index / span.x);
        float specular_alpha = texelFetch(blockSpecular, atlas_pixel, 0).a;
        if (specular_alpha > 0.0 && specular_alpha < 1.0)
            sum +=
                specular_alpha * (255.0 / 254.0) * textureLod(blockAtlas, (vec2(atlas_pixel) + 0.5) / size, 0.0).a;
    }
    fill[lane] = sum;
    for (uint stride = 32u; stride > 0u; stride >>= 1u) {
        barrier();
        if (lane < stride) fill[lane] += fill[lane + stride];
    }
    if (lane == 0u) spriteMasks[index].zw = uvec2(1u, floatBitsToUint(fill[0] / max(1.0, float(span.x * span.y))));
}

void main() {
    if (gl_WorkGroupID.x < uint(maskCount)) inspectMask(gl_WorkGroupID.x);
    uint invocation_index = gl_GlobalInvocationID.x;
    if (invocation_index == 0u) wind_basis[frameCounter & 1] = current_wind_basis();
    if (detailed_block_shadows) {
        if (invocation_index == 0u) {
            corner_count = 0u;
            mask_count = 0u;
            panel_count = 0u;
        }
        directory[cell_geometry_base + invocation_index] = 0u;
    }
    if (invocation_index < tagCount) {
        directory[invocation_index] = 0u;
        directory[lampModelBase + invocation_index] = 0u;
    }
    if (invocation_index < uint(vanillaBricks.length()))
        vanillaBricks[invocation_index] = extraBricks[invocation_index] = uvec2(0u);
    if (invocation_index < spriteCount) {
        uint slot = spriteSlot(invocation_index);
        directory[slot] = directory[slot + 1u] = 0u;
    }
    for (uint face = 0u; face < 6u; face++)
        directory[faceBase + invocation_index + uint(cellCount) * face] = 0u;
    uint slot = regionalSlot(int(invocation_index));
    directory[slot] = directory[slot + 1u] = directory[slot + 2u] = 0u;
}
