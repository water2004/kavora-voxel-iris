#include "/program/shadow/common_vertex.glsl"

// Shadow vertex shader for non-terrain casters (entities, block entities, and position-only draws).
void main() {
    init_shadow_vertex(vaPosition);
    apply_shadow_distortion();
}
