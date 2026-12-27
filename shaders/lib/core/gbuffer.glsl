#ifndef KV_GBUFFER
#define KV_GBUFFER
#include "/lib/core/materials.glsl"

// colortex1.z is UNORM16. Keep the interpolated block light and terrain
// corner visibility separate from the material's own small-scale occlusion.
// All sixteen Minecraft light levels are exact multiples of 17 / 255.
float pack_block_and_corner(float block_light, float corner_visibility) {
    vec2 bytes = round(clamp(vec2(block_light, corner_visibility), 0.0, 1.0) * 255.0);
    return (bytes.x + 256.0 * bytes.y) / 65535.0;
}

vec2 unpack_block_and_corner(float encoded) {
    uint word = uint(round(encoded * 65535.0));
    return vec2(word & 255u, word >> 8u) / 255.0;
}

// Packing and unpacking for colortex3 (RGBA16):
//   xy: oct-encoded geometric face normal
//   z:  (surface class including shape flags << 8) | relief depth
//   w:  (maskFill4 << 12) | (sun visibility << 4) | emissionLevel4
// Foliage has no relief mapping. Its two relief bytes store signed XZ
// displacement instead. A stationary vertex is exactly zero on both axes.
vec2 pack_surface_meta(int surface_class, float depth, float visibility, float emission,
                       float mask_coverage, vec2 wind_motion) {
    vec2 detail = round(clamp(vec2(depth, visibility), 0.0, 1.0) * 255.0);
    if (is_foliage(block_material(surface_class))) detail = 128.0 + round(clamp(wind_motion, -1.0, 1.0) * 127.0);
    float source = round(emission * 15.0) + 4096.0 * ceil(15.0 * clamp(mask_coverage, 0.0, 1.0));
    return vec2(float(surface_class) * 256.0 + detail.x, source + 16.0 * detail.y) / 65535.0;
}

int unpack_surface_class(vec4 face_meta) {
    return int(round(face_meta.z * 65535.0)) >> 8;
}

int unpack_surface_id(vec4 face_meta) {
    return block_material(unpack_surface_class(face_meta));
}

// A sheet belongs to the cell in front of its supporting wall. Biasing
// behind the visible face would select the wall and allow self-lighting.
ivec3 surface_cell(vec3 grid_position, vec3 normal, int surface_class) {
    float offset = attached_faces(surface_class) ? 0.025 : -0.025;
    return ivec3(floor(grid_position + normal * offset));
}

LampOwner emitter_owner(vec3 grid_position, vec3 normal, int source_class) {
    return LampOwner(surface_cell(grid_position, normal, source_class), source_class != MAT_NONE);
}

float unpack_parallax_depth(vec4 face_meta) {
    return float(uint(round(face_meta.z * 65535.0)) & 255u) / 255.0;
}

vec2 unpack_wind_motion(vec4 face_meta) {
    uvec2 words = uvec2(round(face_meta.zw * 65535.0));
    vec2 bytes = vec2(words.x & 255u, (words.y >> 4u) & 255u);
    return (bytes - 128.0) / 127.0;
}

// Keep the finish separate from the block that owns an indexed light.
// An emissive entity has no entry in the terrain light list.
struct SurfaceLighting {
    int material;
    int emitter_class;
    float emission;
    float parallax_visibility;
    float mask_coverage;
};

SurfaceLighting unpack_surface_lighting(vec4 face_meta) {
    int surface_class = unpack_surface_class(face_meta);
    int material_id = block_material(surface_class);
    uint packed_light = uint(round(face_meta.w * 65535.0));
    float emission = float(packed_light & 15u) / 15.0;
    int emitter = indexed_lamp(material_id, emission) ? surface_class : MAT_NONE;
    float visibility = is_foliage(material_id) ? 1.0 : float((packed_light >> 4u) & 255u) / 255.0;
    return SurfaceLighting(material_id, emitter, emission, visibility, float(packed_light >> 12u) / 15.0);
}

#endif
