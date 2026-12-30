#include "/lib/core/view.glsl"
#include "/lib/core/materials.glsl"

#include "/lib/iris/vertex.glsl"
#include "/lib/iris/lightmap.glsl"

// The inverse transpose keeps normals perpendicular under non-uniform scaling.
uniform mat3 normalMatrix;
in vec3 vaNormal;

// Positions and directions use world axes. The position is relative to
// the current camera. Wind motion is a normalized XZ delta for history.
out vec2 texture_uv;
out vec2 wind_motion;
out vec2 block_and_sky_light;
out vec4 vertex_color;
out vec3 face_normal, pos_relative_to_camera;
out vec4 texture_right_dir_and_flip; // xyz = +U tangent, w = handedness

flat out vec2 block_texture_center_uv, block_texture_half_size_uv;
// Preserve the shape flags until the G-buffer is written. Only material
// lookups strip them with block_material().
flat out int surface_class;
flat out float glow_strength;
flat out float emission_coverage;
flat out int filter_emission;

// Return the view position for projection. Terrain first captures the
// undeformed block, then updates both positions for wind. Hand and actor
// draws can project this value directly without a world-space round trip.
vec4 init_surface_vertex(vec3 local_pos) {
    vec4 camera_space_pos = modelViewMatrix * vec4(local_pos, 1.0);
    pos_relative_to_camera = (gbufferModelViewInverse * camera_space_pos).xyz;
    texture_uv = transformed_texture_uv();
    wind_motion = vec2(0.0);
    block_and_sky_light = vertex_light_levels();
    vertex_color = vaColor;
    mat3 normal_to_world_axes = mat3(gbufferModelViewInverse) * normalMatrix;
    face_normal = safeUnit(normal_to_world_axes * vaNormal);
    // Only draws with a tangent attribute replace this default. A zero tangent
    // makes relief and normal mapping fall back to the geometric surface.
    texture_right_dir_and_flip = vec4(0.0);
    surface_class = MAT_DEFAULT;
    block_texture_center_uv = vec2(0.0);
    block_texture_half_size_uv = vec2(0.0);
    glow_strength = 0.0;
    emission_coverage = 0.0;
    filter_emission = 0;
    return camera_space_pos;
}
