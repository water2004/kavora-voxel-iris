#include "/lib/core/gbuffer.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lighting.glsl"
#include "/lib/sky/sky.glsl"
#include "/lib/sky/weather.glsl"

in vec2 uv;
// G-buffer inputs from surface/opaque.glsl + half-resolution irradiance (colortex12):
//   colortex0: rgb = base color, a = material AO
//   colortex1: xy = detailed normal (oct), z = packed block light + corner visibility, w = sky light
//   colortex2: LabPBR specular/roughness/metalness texture
//   colortex3: xy = flat face normal (oct), zw = packed material metadata (lib/core/gbuffer.glsl)
uniform sampler2D colortex0, colortex1, colortex2, colortex12;

// Deferred lighting outputs:
//   colortex6 (lit_scene_out):       rgb = outgoing radiance, a = signed range
//   colortex0 (camera_light_out):    rgb = direct/indirect light for the camera, a = roughness
//   colortex2 (sharp_reflection_out): rgb = sqrt(mirror reflection), a = wet film factor
/* RENDERTARGETS: 6,0,2 */
layout(location = 0) out vec4 lit_scene_out;
layout(location = 1) out vec4 camera_light_out;
layout(location = 2) out vec4 sharp_reflection_out;

#include "/lib/light/surface_grid.glsl"
#include "/program/light/upsample.glsl"
#include "/program/light/debug.glsl"

void main() {
    SceneHit opaque = opaque_hit(uv);
    if (!opaque.found) {
        // Sky pixel: evaluate sky dome radiance directly.
        lit_scene_out = vec4(skyRadiance(worldRay(uv)), 0.0);
        camera_light_out = KV_DEBUG == 8 ? vec4(0.0) : lit_scene_out;
        sharp_reflection_out = vec4(0.0);
        return;
    }

    vec4 color_and_ao = textureLod(colortex0, sceneUV(uv), 0.0);
    vec4 normal_and_light = texelFetch(colortex1, ivec2(gl_FragCoord.xy), 0);
    vec2 block_and_corner = unpack_block_and_corner(normal_and_light.z);
    vec4 extra_surface_data = texelFetch(colortex3, ivec2(gl_FragCoord.xy), 0);
    vec4 pbr_sample = textureLod(colortex2, sceneUV(uv), 0.0);

    vec3 flat_face_normal = octDecode(extra_surface_data.xy);
    vec3 detailed_normal = octDecode(normal_and_light.xy);
    vec3 dir_to_camera = normalize(-opaque.position);

    int material_id = unpackSurfaceId(extra_surface_data);
    SurfaceLighting lighting = unpack_surface_lighting(extra_surface_data, material_id);
    float sky_light = is_end ? 1.0 : normal_and_light.w;

    // Compute vertical water depth above this opaque pixel (used for underwater caustics).
    float water_depth = 0.0;
    float depth = front_depth(uv);
    bool is_under_water =
        material_id != MAT_HAND && visible_interface(ivec2(gl_FragCoord.xy), depth).material == MAT_WATER;
    if (is_overworld && material_id != MAT_HAND) {
        if (isEyeInWater == 1 && !is_under_water) {
            water_depth = max(0.05, -opaque.position.y);
        } else if (isEyeInWater != 1 && is_under_water) {
            SceneHit water = front_hit(uv, depth);
            if (water.found) water_depth = max(0.0, water.position.y - opaque.position.y);
        }
    }

    vec4 irradiance = vec4(0.0);
    if (trace_diffuse && material_id != MAT_HAND) {
        DiffuseReceiver receiver = diffuse_receiver(opaque.position, flat_face_normal, material_id);
        if (receiver.world_weight < 1.0) {
            vec3 receiver_normal = visibleNormal(flat_face_normal, detailed_normal, dir_to_camera);
            vec4 screen = upsample_irradiance(uv, opaque.position, flat_face_normal, receiver_normal);
            irradiance = (1.0 - receiver.world_weight) * screen;
        }
        // Missing weight already comes from the directional field in shade_surface.
        if (receiver.planar) {
            vec3 resident = surface_irradiance(opaque.position, flat_face_normal);
            resident *= max(0.0, mix(1.0, block_and_corner.y, KV_AO_STRENGTH));
            irradiance += receiver.world_weight * vec4(resident, 1.0);
        }
    }

    Surface surface = Surface(opaque.position, flat_face_normal, detailed_normal, color_and_ao.a,
                              block_and_corner.y, lighting.parallax_visibility, sky_light, block_and_corner.x);
    MaterialSample source =
        MaterialSample(material_id, color_and_ao.rgb, pbr_sample, lighting.emission, lighting.mask_coverage);
    Shading shaded = shade_surface(surface, source, dir_to_camera, is_under_water ? SUBMERGED_SURFACE : DIRECT_VIEW,
                                   water_depth, irradiance);
    vec3 final_radiance = display_lighting(shaded, surface, source, opaque.near_depth >= 1.0);
    // Reflections keep the whole radiance. A negative range tells diffuse
    // rays to resolve this lamp in the world, where emission is separable.
    float range = material_id == MAT_HAND ? 0.0 : length(opaque.position);
    if (source.emission_level > 0.0 && material_id != MAT_LAVA && material_id != MAT_ENTITY) range = -range;
    lit_scene_out = vec4(shaded.outgoing, range);
    camera_light_out = vec4(KV_DEBUG == 0 ? shaded.camera : final_radiance, shaded.roughness);
    sharp_reflection_out = vec4(sqrt(shaded.sharp), shaded.film);
}
