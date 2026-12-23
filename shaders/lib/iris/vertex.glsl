// Iris Core Profile vertex inputs shared by surface, shadow and forward draws.
// For terrain, add chunkOffset before the view transform. Other draw types
// supply a position in the coordinate system selected by modelViewMatrix.
in vec3 vaPosition;
in vec2 vaUV0;   // Primary texture coordinates, normalized to the atlas.
in vec4 vaColor; // Biome or model tint. The meaning of alpha depends on the draw.

uniform mat4 modelViewMatrix;  // Local coordinates to camera or shadow view.
uniform mat4 projectionMatrix; // View coordinates to homogeneous clip coordinates.
// Some effects animate UVs without rebuilding the mesh.
uniform mat4 textureMatrix = mat4(1.0);

vec2 transformed_texture_uv() {
    return (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
}
