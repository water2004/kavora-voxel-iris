#version 430 core
#define KV_OVERWORLD
#include "/program/forward/common_vertex.glsl"

// The discrete game mesh is replaced by the world-space discharge.
void main() {
    init_forward_vertex();
    gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
}
