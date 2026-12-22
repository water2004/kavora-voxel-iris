// Full-screen quad vertex shader shared by all deferred, composite, and final passes.
// Iris's FullScreenQuadRenderer supplies vaPosition + modelViewProjectionMatrix mapping the quad
// to NDC [-1, 1]^2, so deriving uv directly from gl_Position.xy avoids relying on vaUV0 binding.
in vec3 vaPosition;
uniform mat4 modelViewProjectionMatrix;

out vec2 uv;

void main() {
    gl_Position = modelViewProjectionMatrix * vec4(vaPosition, 1.0);
    uv = gl_Position.xy * 0.5 + 0.5;
}
