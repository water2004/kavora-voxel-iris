// Full-screen quad vertex shader shared by all deferred, composite, and final passes.
// Iris supplies separate modelViewMatrix (identity) and projectionMatrix (ortho [0, 1]^2 -> [-1, 1]^2),
// NOT a combined modelViewProjectionMatrix uniform, in Core Profile.
#include "/lib/core/projection.glsl"
in vec3 vaPosition;
uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;

out vec2 uv;

void main() {
    // Keep the world-space caches running, but don't publish an image
    // or history from a frame whose pixels cannot be unprojected.
    gl_Position = camera_ready() ? projectionMatrix * modelViewMatrix * vec4(vaPosition, 1.0)
                                 : vec4(0.0, 0.0, 0.0, 1.0);
    uv = gl_Position.xy * 0.5 + 0.5;
}
