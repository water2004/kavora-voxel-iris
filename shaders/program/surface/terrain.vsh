#include "/program/surface/common_vertex.glsl"
#include "/lib/iris/tangent.glsl"
#include "/lib/world/record_lamps.glsl"
#include "/lib/surface/vegetation.glsl"

#include "/lib/iris/terrain.glsl"

void main() {
    vec4 view_position = init_surface_vertex(vaPosition + chunkOffset);
    texture_right_dir_and_flip = world_texture_tangent(gbufferModelViewInverse);

    surface_class = terrain_block_class();
    int material_id = block_material(surface_class);
    vec3 block_center_relative = terrain_block_center(pos_relative_to_camera);
    uint model = model_vertex(surface_class, at_midBlock.xyz, face_normal);
    CapturedLamp lamp = capture_lamp(surface_class, model, at_midBlock.w, block_center_relative, gtexture,
                                     mc_midTexCoord, texture_uv, vertex_color.rgb);
    glow_strength = lamp.level / 15.0;
    emission_coverage = lamp.mask_coverage;
    filter_emission = int(lamp.varying_mask);

    block_texture_center_uv = mc_midTexCoord;
    block_texture_half_size_uv = abs(texture_uv - block_texture_center_uv);

    if (sways_in_wind(surface_class)) {
        vec4 vertex = wind_vertex(pos_relative_to_camera, material_id, at_midBlock.y, block_and_sky_light.y);
        pos_relative_to_camera.xz += evaluate_wind(wind_basis[current_frame_slot()], vertex);
        wind_motion = normalized_wind_motion(vertex);
        view_position = gbufferModelView * vec4(pos_relative_to_camera, 1.0);
    }
    gl_Position = scene_clip_position(projectionMatrix * view_position);
}
