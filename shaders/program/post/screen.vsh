// Full-screen quad vertex shader shared by all deferred, composite, and final passes.
// Iris draws a 2D quad with vaPosition in [0, 1]^2 and vaUV0 in [0, 1]^2,
// and supplies an orthographic modelViewProjectionMatrix mapping [0, 1]^2 to NDC [-1, 1]^2.
in vec3 vaPosition;
in vec2 vaUV0;
uniform mat4 modelViewProjectionMatrix;

out vec2 uv;

void main() {
    gl_Position = modelViewProjectionMatrix * vec4(vaPosition, 1.0);
    uv = vaUV0;
}
