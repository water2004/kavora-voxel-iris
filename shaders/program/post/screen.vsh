// Full-screen quad vertex shader shared by all deferred, composite, and final passes.
// Iris supplies separate modelViewMatrix (identity) and projectionMatrix (ortho [0, 1]^2 -> [-1, 1]^2),
// NOT a combined modelViewProjectionMatrix uniform, in Core Profile.
in vec3 vaPosition;
uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;

out vec2 uv;

void main() {
    gl_Position = projectionMatrix * modelViewMatrix * vec4(vaPosition, 1.0);
    uv = gl_Position.xy * 0.5 + 0.5;
}
