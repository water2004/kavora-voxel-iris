#include "/lib/light/shadow_projection.glsl"
#include "/lib/iris/vertex.glsl"
#include "/lib/core/materials.glsl"

// Terrain, entities and block entities write the same projection that
// surfaces, water and volumes sample.
void project_shadow_vertex(vec4 shadow_view_pos) {
    gl_Position = vec4(project_shadow(shadow_view_pos.xyz, projectionMatrix).clip_position, 1.0);
}
