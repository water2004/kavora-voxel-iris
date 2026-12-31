#include "/program/shadow/common_vertex.glsl"
#include "/lib/world/record_lamps.glsl"
#include "/lib/surface/vegetation.glsl"
#include "/program/shadow/capture.glsl"

// Terrain shadow pass also captures the surrounding voxel scene (block shapes, faces, and lamps)
// into 3D images and SSBOs for voxel GI and local lighting.
#include "/lib/iris/terrain.glsl"
#include "/lib/iris/tangent.glsl"
uniform mat3 normalMatrix;
uniform mat4 shadowModelViewInverse;

#include "/lib/iris/lightmap.glsl"
in vec3 vaNormal;

layout(r32ui) uniform uimage3D sceneOut, shapeOut;

out vec2 texture_uv;
out vec4 vertex_color;
flat out int material_id;

void main() {
    vec4 shadow_view_pos = modelViewMatrix * vec4(vaPosition + chunkOffset, 1.0);
    texture_uv = transformed_texture_uv();
    // Terrain vertex alpha carries vanilla corner AO, never opacity.
    vertex_color = vec4(vaColor.rgb, 1.0);
    int block_class = terrain_block_class();
    material_id = block_material(block_class);

    vec3 pos_relative_to_camera = (shadowModelViewInverse * shadow_view_pos).xyz;
    vec3 block_center_relative = terrain_block_center(pos_relative_to_camera);

    // Match the foliage wind sway used in the main camera pass so plant shadows sway in sync.
    if (sways_in_wind(block_class)) {
        float sky_light = vertex_light_levels().y;
        vec4 vertex = wind_vertex(pos_relative_to_camera, material_id, at_midBlock.y, sky_light);
        vec2 wind_xz = evaluate_wind(wind_basis[current_frame_slot()], vertex);
        shadow_view_pos.xyz += transpose(mat3(shadowModelViewInverse)) * vec3(wind_xz.x, 0.0, wind_xz.y);
    }

    vec3 face_normal = mat3(shadowModelViewInverse) * normalMatrix * vaNormal;
    uint model = model_vertex(block_class, at_midBlock.xyz, face_normal);
    CapturedLamp lamp = capture_lamp(block_class, model, at_midBlock.w, block_center_relative, gtexture,
                                     mc_midTexCoord, texture_uv, vertex_color.rgb);

    // Capture voxel occupancy, face orientation, and block albedo inside the active 3D voxel volume.
    ivec3 voxel_cell = ivec3(floor(camera_to_grid(block_center_relative)));
    if (in_voxel_window(voxel_cell)) {
        bool water = is_water_material(material_id);
        if (detailed_block_shadows && !water && !thin_cover(block_class)
            && !is_foliage(material_id) && !is_glass_block(material_id) && !is_coral(material_id))
            record_corner(voxel_cell, at_midBlock.xyz, texture_uv);
        // Each wall owns the face looking into this cell. Ignore the
        // duplicate back of a sheet so it cannot replace the opposite wall.
        bool front = !attached_faces(block_class) || dot(face_normal, at_midBlock.xyz) > 0.0;
        if (!water && front && all(lessThan(texture_uv, mc_midTexCoord))) {
            vec4 tangent = world_texture_tangent(shadowModelViewInverse);
            record_face(voxel_cell, face_normal, tangent.xyz, tangent.w,
                       mc_midTexCoord, 2.0 * (mc_midTexCoord - texture_uv), vertex_color.rgb);
        }
        vec3 block_color = lamp.uses_sprite_color
                               ? lamp.sprite_color
                               : textureLod(gtexture, mc_midTexCoord, 2.0).rgb * vertex_color.rgb;
        imageAtomicOr(shapeOut, voxel_cell, model | sky_sample(float(vaUV2.y)));
        imageAtomicMax(sceneOut, voxel_cell, encode_cell(block_class, lamp.level, block_color));
    }

    project_shadow_vertex(shadow_view_pos);
}
