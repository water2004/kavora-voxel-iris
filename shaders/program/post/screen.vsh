in vec3 vaPosition;
in vec2 vaUV0;
uniform mat4 modelViewProjectionMatrix;
out vec2 uv;
void main() {
    gl_Position = modelViewProjectionMatrix * vec4(vaPosition, 1.0);
    uv = vaUV0;
}
