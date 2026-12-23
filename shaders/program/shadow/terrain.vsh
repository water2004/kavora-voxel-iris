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

void main() {
    vec4 shadow_view_pos = init_shadow_vertex(vaPosition + chunkOffset);
    // Terrain vertex alpha carries vanilla corner AO, never opacity.
    vertex_color.a = 1.0;
    material_id = terrain_material();

    vec3 pos_relative_to_camera = (shadowModelViewInverse * shadow_view_pos).xyz;
    vec3 block_center_relative = terrain_block_center(pos_relative_to_camera);

    // Match the foliage wind sway used in the main camera pass so plant shadows sway in sync.
    if (isFoliage(material_id)) {
        float sky_light = vertex_light_levels().y;
        vec2 wind_xz = windOffset(pos_relative_to_camera, material_id, at_midBlock.y, sky_light);
        shadow_view_pos.xyz += transpose(mat3(shadowModelViewInverse)) * vec3(wind_xz.x, 0.0, wind_xz.y);
    }

    CapturedLamp lamp = capture_lamp(material_id, at_midBlock.w, block_center_relative, gtexture, mc_midTexCoord,
                                     texture_uv, vertex_color.rgb);

    // Capture voxel occupancy, face orientation, and block albedo inside the active 3D voxel volume.
    ivec3 volume_size = imageSize(sceneOut);
    ivec3 voxel_cell = ivec3(floor(cellSpace(block_center_relative)));
    if (resident(voxel_cell, volume_size)) {
        // Publish each face once from its low-UV corner; never let water overwrite a waterlogged plant cutout.
        if (material_id != MAT_WATER && all(lessThan(texture_uv, mc_midTexCoord))) {
            mat3 normal_to_world_axes = mat3(shadowModelViewInverse) * normalMatrix;
            vec4 tangent = world_texture_tangent(shadowModelViewInverse);
            recordFace(voxel_cell, normal_to_world_axes * vaNormal, tangent.xyz, tangent.w,
                       mc_midTexCoord, 2.0 * (mc_midTexCoord - texture_uv), vertex_color.rgb);
        }
        vec3 block_color = lamp.uses_sprite_color
                               ? lamp.sprite_color
                               : textureLod(gtexture, mc_midTexCoord, 2.0).rgb * vertex_color.rgb;
        imageAtomicOr(shapeOut, voxel_cell, encode_shape_vertex(at_midBlock.xyz, float(vaUV2.y)));
        imageAtomicMax(sceneOut, voxel_cell, encodeCell(material_id, lamp.level, block_color));
    }

    project_shadow_vertex(shadow_view_pos);
}
