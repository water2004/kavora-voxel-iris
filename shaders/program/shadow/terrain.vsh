#include "/program/shadow/common_vertex.glsl"
#define KV_RECORD_LAMPS
#include "/lib/light/regional.glsl"
#include "/lib/surface/vegetation.glsl"
#include "/program/shadow/capture.glsl"

// Terrain shadow pass also captures the surrounding voxel scene (block shapes, faces, and lamps)
// into 3D images and SSBOs for voxel GI and local lighting.
uniform vec3 chunkOffset;
uniform mat3 normalMatrix;
uniform mat4 shadowModelViewInverse;
uniform sampler2D gtexture;

#include "/lib/iris/lightmap.glsl"
in vec3 vaNormal;
in vec4 at_midBlock;
in vec4 at_tangent;
in vec2 mc_midTexCoord;
in vec4 mc_Entity;

layout(r32ui) uniform uimage3D sceneOut, shapeOut;

void main() {
    vec4 shadow_view_pos = init_shadow_vertex(vaPosition + chunkOffset);
    // Terrain vertex alpha carries vanilla corner AO, never opacity.
    vertex_color.a = 1.0;
    material_id = max(1, int(mc_Entity.x + 0.5));

    vec3 pos_relative_to_camera = (shadowModelViewInverse * shadow_view_pos).xyz;
    vec3 block_center_relative = pos_relative_to_camera + at_midBlock.xyz / 64.0;

    // Match the foliage wind sway used in the main camera pass so plant shadows sway in sync.
    if (isFoliage(material_id)) {
        float sky_light = vertex_light_levels().y;
        vec2 wind_xz = windOffset(pos_relative_to_camera, material_id, at_midBlock.y, sky_light);
        shadow_view_pos.xyz += transpose(mat3(shadowModelViewInverse)) * vec3(wind_xz.x, 0.0, wind_xz.y);
        gl_Position = projectionMatrix * shadow_view_pos;
    }

    // Record light-emitting blocks into the regional lamp directory.
    float light_level = opticalLevel(material_id, at_midBlock.w);
    bool should_sample_lamp_color = light_level > 0.5 && useSpriteColour(material_id);
    vec3 lamp_color = should_sample_lamp_color
        ? lampPaint(gtexture, mc_midTexCoord, texture_uv, vertex_color.rgb)
        : vec3(0.0);
    if (light_level > 0.5) {
        requestMask(mc_midTexCoord, texture_uv);
        recordLamp(
            cameraPositionInt + ivec3(floor(block_center_relative + cameraPositionFract)),
            material_id,
            uint(round(light_level)),
            lamp_color
        );
    }

    // Capture voxel occupancy, face orientation, and block albedo inside the active 3D voxel volume.
    ivec3 volume_size = imageSize(sceneOut);
    ivec3 voxel_cell = ivec3(floor(cellSpace(block_center_relative)));
    if (resident(voxel_cell, volume_size)) {
        // Publish each face once from its low-UV corner; never let water overwrite a waterlogged plant cutout.
        if (material_id != MAT_WATER && all(lessThan(texture_uv, mc_midTexCoord))) {
            mat3 normal_to_world_axes = mat3(shadowModelViewInverse) * normalMatrix;
            recordFace(
                voxel_cell,
                normal_to_world_axes * vaNormal,
                normal_to_world_axes * at_tangent.xyz,
                at_tangent.w,
                mc_midTexCoord,
                2.0 * (mc_midTexCoord - texture_uv),
                vertex_color.rgb
            );
        }
        vec3 block_color = should_sample_lamp_color
            ? lamp_color
            : textureLod(gtexture, mc_midTexCoord, 2.0).rgb * vertex_color.rgb;
        // Record the vertex's quantized position inside the block (0..8 on each axis) and quantized sky light (0..4).
        ivec3 quantized_pos = ivec3(clamp(round(4.0 - at_midBlock.xyz * 0.125), 0.0, 8.0));
        uint quantized_sky = uint(clamp(round((float(vaUV2.y) + 8.0) / 64.0), 0.0, 4.0));
        uint occupied_axes_bits = (1u << quantized_pos.x) | (1u << (9 + quantized_pos.y)) | (1u << (18 + quantized_pos.z));
        imageAtomicOr(shapeOut, voxel_cell, occupied_axes_bits | (1u << (27u + quantized_sky)));
        imageAtomicMax(sceneOut, voxel_cell, encodeCell(material_id, light_level, block_color));
    }

    apply_shadow_distortion();
}
