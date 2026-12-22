#include "/lib/core/view.glsl"

// Transforms vertices from model space to camera space (provided by Iris).
// Camera sits at the origin, looking down -Z, with +Y up and +X right.
uniform mat4 modelViewMatrix;
// Transforms camera space to clip space (x, y, z, w) for 2D projection (provided by Iris).
// Maps xy onto a virtual screen at z = -1 (normalized to [-1, 1] by FOV & aspect), remaps depth z along [near, far] spaced uniformly in 1/d to [-1, 1], and stores distance d = -view.z in w for hardware clipping and perspective divide (xyz / w).
uniform mat4 projectionMatrix;
// Transforms normal/tangent vectors from model space to camera space (provided by Iris).
uniform mat3 normalMatrix;
// vaUV0 = (u, v) is the texture coordinate of the vertex (0..1), provided by Iris.
// Some animations need to shift, scale, or rotate the texture without rebuilding vertex data;
// texture_uv = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy gives the final UV for sampling (defaults to identity).
uniform mat4 textureMatrix = mat4(1.0);

// Per-vertex local position (provided by Iris).
// For terrain: position inside the 16x16x16 chunk section, normally in [0, 16] per axis.
// For entities/hand: local model position.
in vec3 vaPosition;
// Per-vertex primary texture coordinate (u, v) in [0, 1] (provided by Iris).
in vec2 vaUV0;
// Per-vertex vanilla light levels (block_light * 16, sky_light * 16), integer range 0..240 (provided by Iris).
in ivec2 vaUV2;
// Per-vertex RGBA tint color in [0, 1] (provided by Iris).
// Carries biome tint (e.g. grass/leaves/water) and vanilla corner ambient occlusion; pure white (1, 1, 1) when untinted.
in vec4 vaColor;
// Per-vertex face normal in model space, perpendicular to the face (provided by Iris).
in vec3 vaNormal;

// Interpolated outputs passed to surface_opaque.fsh / surface_transparent.fsh.
out vec2 texture_uv;
out vec2 block_and_sky_light;
out vec4 vertex_color;
out vec3 face_normal, pos_relative_to_camera;
out vec4 texture_right_dir_and_flip;

// Flat outputs passed to the fragment shader (constant across the whole face, no interpolation).
flat out vec2 block_texture_center_uv, block_texture_half_size_uv;
flat out int material_id;
flat out float glow_strength;
flat out float glowing_area_ratio_of_texture;

// Runs the shared coordinate, UV, light, color, normal, and clip-position setup for any surface vertex.
void init_surface_vertex(vec3 local_pos) {
    vec4 camera_space_pos = modelViewMatrix * vec4(local_pos, 1.0);
    pos_relative_to_camera = (gbufferModelViewInverse * camera_space_pos).xyz;
    texture_uv = (textureMatrix * vec4(vaUV0, 0.0, 1.0)).xy;
    block_and_sky_light = clamp(vec2(vaUV2) / 240.0, 0.0, 1.0);
    vertex_color = vaColor;
    mat3 normal_to_world_axes = mat3(gbufferModelViewInverse) * normalMatrix;
    face_normal = safeUnit(normal_to_world_axes * vaNormal);
    texture_right_dir_and_flip = vec4(0.0);
    material_id = 1;
    block_texture_center_uv = vec2(0.0);
    block_texture_half_size_uv = vec2(0.0);
    glow_strength = 0.0;
    glowing_area_ratio_of_texture = 0.0;
    gl_Position = sceneClip(projectionMatrix * camera_space_pos);
}

// Transforms the vertex's texture +U direction into world axes and preserves the +1/-1 flip sign.
void set_texture_right_dir(vec4 raw_tangent) {
    mat3 normal_to_world_axes = mat3(gbufferModelViewInverse) * normalMatrix;
    texture_right_dir_and_flip = vec4(safeUnit(normal_to_world_axes * raw_tangent.xyz), raw_tangent.w);
}
