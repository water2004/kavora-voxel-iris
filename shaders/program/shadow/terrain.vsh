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

out vec2 terrain_uv;
out vec4 terrain_color;
flat out int terrain_material_id;
flat out int capture_cell;
flat out ivec3 model_position;

void main() {
    vec4 shadow_view_pos = modelViewMatrix * vec4(vaPosition + chunkOffset, 1.0);
    terrain_uv = transformed_texture_uv();
    // Terrain vertex alpha carries vanilla corner AO, never opacity.
    terrain_color = vec4(vaColor.rgb, 1.0);
    int block_class = terrain_block_class();
    terrain_material_id = block_material(block_class);

    vec3 pos_relative_to_camera = (shadowModelViewInverse * shadow_view_pos).xyz;
    vec3 block_center_relative = terrain_block_center(pos_relative_to_camera);

    // Match the foliage wind sway used in the main camera pass so plant shadows sway in sync.
    if (isFoliage(terrain_material_id)) {
        float sky_light = vertex_light_levels().y;
        vec4 vertex = wind_vertex(pos_relative_to_camera, terrain_material_id, at_midBlock.y, sky_light);
        vec2 wind_xz = evaluate_wind(wind_basis[frameCounter & 1], vertex);
        shadow_view_pos.xyz += transpose(mat3(shadowModelViewInverse)) * vec3(wind_xz.x, 0.0, wind_xz.y);
    }

    vec3 face_normal = mat3(shadowModelViewInverse) * normalMatrix * vaNormal;
    uint model = model_vertex(block_class, at_midBlock.xyz, face_normal);
    CapturedLamp lamp = capture_lamp(block_class, model, at_midBlock.w, block_center_relative, gtexture,
                                     mc_midTexCoord, terrain_uv, terrain_color.rgb);

    // Capture voxel occupancy, face orientation, and block albedo inside the active 3D voxel volume.
    ivec3 volume_size = imageSize(sceneOut);
    ivec3 voxel_cell = ivec3(floor(cellSpace(block_center_relative)));
    capture_cell = -1;
    model_position = ivec3(round(32.0 - at_midBlock.xyz));
    if (resident(voxel_cell, volume_size)) {
        bool water = isWater(terrain_material_id);
        if (detailed_block_shadows && !water && !thin_cover(block_class)
            && !isFoliage(terrain_material_id) && !isGlassBlock(terrain_material_id))
            capture_cell = flatten(voxel_cell.xzy, extent.xz);
        // Each wall owns the face looking into this cell. Ignore the
        // duplicate back of a sheet so it cannot replace the opposite wall.
        bool front = !attached_faces(block_class) || dot(face_normal, at_midBlock.xyz) > 0.0;
        if (!water && front && all(lessThan(terrain_uv, mc_midTexCoord))) {
            vec4 tangent = world_texture_tangent(shadowModelViewInverse);
            recordFace(voxel_cell, face_normal, tangent.xyz, tangent.w,
                       mc_midTexCoord, 2.0 * (mc_midTexCoord - terrain_uv), terrain_color.rgb);
        }
        vec3 block_color = lamp.uses_sprite_color
                               ? lamp.sprite_color
                               : textureLod(gtexture, mc_midTexCoord, 2.0).rgb * terrain_color.rgb;
        imageAtomicOr(shapeOut, voxel_cell, model | sky_sample(float(vaUV2.y)));
        imageAtomicMax(sceneOut, voxel_cell, encodeCell(block_class, lamp.level, block_color));
    }

    project_shadow_vertex(shadow_view_pos);
}
