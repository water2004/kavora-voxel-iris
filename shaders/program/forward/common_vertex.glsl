#include "/lib/core/view.glsl"

// Shared vertex setup for forward-rendered objects (particles, translucent entities,
// beacon beams, armor glint, lightning, and basic lines) that render directly into colortex8
// instead of going through the deferred G-buffer.
uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
uniform mat4 textureMatrix = mat4(1.0);

in vec3 vaPosition;
in vec2 vaUV0;
in vec4 vaColor;

out vec2 texture_uv;
out vec4 vertex_tint;
out vec4 vertex_illumination;

// Transforms the vertex into clip space and fills the shared forward outputs.
// Returns the vertex position in camera space for passes that also compute world-space lighting.
vec4 init_forward_vertex() {
    texture_uv = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
    vertex_tint = vaColor;
    vertex_illumination = vec4(1.0);
    vec4 camera_space_pos = modelViewMatrix * vec4(vaPosition, 1.0);
    gl_Position = sceneClip(projectionMatrix * camera_space_pos);
    return camera_space_pos;
}
