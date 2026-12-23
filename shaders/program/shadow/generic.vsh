#include "/program/shadow/common_vertex.glsl"

// Shadow vertex shader for non-terrain casters (entities, block entities, and position-only draws).
void main() {
    vec4 shadow_view_pos = init_shadow_vertex(vaPosition);
    project_shadow_vertex(shadow_view_pos);
}
