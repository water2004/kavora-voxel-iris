#include "/program/shadow/common_vertex.glsl"
#include "/lib/world/item_capture.glsl"

uniform mat4 shadowModelViewInverse;
uniform int entityId;
uniform int currentRenderedItemId;
in vec2 mc_midTexCoord;
in vec3 vaNormal;
const int camera_player = 1;
const int dropped_stack = 2;
const int display_only = 3;

out vec2 texture_uv;
out vec4 vertex_color;
flat out int material_id;

void record_item(vec4 shadow_view_pos) {
    if (KV_ITEM_LIGHTS <= 0.0 || entityId == camera_player || entityId == display_only) return;
    if (item_light_level(currentRenderedItemId) <= 0.0) return;

    // Either diagonal has the centre of the quad. The base vertex of
    // a draw need not be a multiple of four.
    if ((gl_VertexID & 1) != 0) return;
    vec3 position = camera_to_grid((shadowModelViewInverse * shadow_view_pos).xyz);
    if (!in_voxel_window(ivec3(floor(position)))) return;
    uint index = atomicAdd(item_corner_count, 1u);
    if (index >= uint(item_samples.length())) return;
    uint profile = uint(currentRenderedItemId) | (entityId == dropped_stack ? dropped_profile : 0u);
    uint face = packUnorm2x16(mc_midTexCoord) ^ packSnorm4x8(vec4(vaNormal, 0.0));
    uint vertex = uint(gl_VertexID);
    uint next = atomicExchange(item_vertex_heads[vertex_bin(vertex)], index + 1u);
    item_samples[index] = ItemSample(pack_item_point(position, profile), uvec2(0u), vertex, face, next, 0u);
}

void main() {
    vec4 shadow_view_pos = modelViewMatrix * vec4(vaPosition, 1.0);
    texture_uv = transformed_texture_uv();
    vertex_color = vaColor;
    material_id = MAT_NONE;
    record_item(shadow_view_pos);
    project_shadow_vertex(shadow_view_pos);
}
