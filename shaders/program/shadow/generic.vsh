#include "/program/shadow/common_vertex.glsl"

out vec2 texture_uv;
out vec4 vertex_color;
flat out int material_id;

// Shadow vertex shader for non-terrain casters (entities, block entities, and position-only draws).
void main() {
    texture_uv = transformed_texture_uv();
    vertex_color = vaColor;
    material_id = MAT_NONE;
    project_shadow_vertex(modelViewMatrix * vec4(vaPosition, 1.0));
}
