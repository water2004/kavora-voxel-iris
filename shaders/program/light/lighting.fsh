#include "/lib/core/gbuffer.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lighting.glsl"
#include "/program/light/camera_lamps.glsl"
#include "/lib/sky/sky.glsl"
#include "/lib/sky/weather.glsl"

in vec2 uv;
// G-buffer inputs from surface/opaque.glsl + half-resolution irradiance (colortex12):
//   colortex0: rgb = base color, a = material AO
//   colortex1: xy = detailed normal (oct), z = packed block light + corner visibility, w = sky light
//   colortex2: LabPBR specular/roughness/metalness texture
//   colortex3: xy = flat face normal (oct), zw = packed material metadata (lib/core/gbuffer.glsl)
//   colortex4: unlit interface color for dyed water
uniform sampler2D colortex0, colortex1, colortex2, colortex3, colortex4, colortex12;

// Deferred lighting outputs:
//   colortex6 (lit_scene_out):       rgb = outgoing radiance, a = signed range
//   colortex0 (camera_light_out):    rgb = direct/indirect light for the camera, a = roughness
//   colortex2 (sharp_reflection_out): rgb = sqrt(mirror reflection), a = wet film factor
/* RENDERTARGETS: 6,0,2 */
layout(location = 0) out vec4 lit_scene_out;
layout(location = 1) out vec4 camera_light_out;
layout(location = 2) out vec4 sharp_reflection_out;

#include "/program/light/upsample.glsl"
#include "/program/light/debug.glsl"

void main() {
    // Match the compute pass at the exact pixel center, including with SR.
    ivec2 pixel = ivec2(gl_FragCoord.xy);
    SceneHit opaque = opaque_hit(gl_FragCoord.xy * pixelSize());
    if (!opaque.found) {
        // Sky pixel: evaluate sky dome radiance directly.
        lit_scene_out = vec4(skyRadiance(worldRay(uv)), 0.0);
        camera_light_out = KV_DEBUG == 8 ? vec4(0.0) : lit_scene_out;
        sharp_reflection_out = vec4(0.0);
        return;
    }

    vec4 color_and_ao = textureLod(colortex0, sceneUV(uv), 0.0);
    vec4 normal_and_light = texelFetch(colortex1, pixel, 0);
    vec2 block_and_corner = unpack_block_and_corner(normal_and_light.z);
    vec4 extra_surface_data = texelFetch(colortex3, pixel, 0);
    vec4 pbr_sample = textureLod(colortex2, sceneUV(uv), 0.0);

    vec3 flat_face_normal = octDecode(extra_surface_data.xy);
    vec3 detailed_normal = octDecode(normal_and_light.xy);
    vec3 dir_to_camera = normalize(-opaque.position);

    SurfaceLighting lighting = unpack_surface_lighting(extra_surface_data);
    int material_id = lighting.material;
    float sky_light = is_end ? 1.0 : normal_and_light.w;

    // Use the actual entry material when looking through a water surface.
    // From inside the volume the camera supplies only a medium type.
    WaterColumn water = DRY;
    float depth = front_depth(uv);
    InterfaceLayer layer = visible_interface(pixel, depth);
    int interface_id = layer.material;
    bool is_under_water = material_id != MAT_HAND && is_water_material(interface_id);
    if (is_overworld && material_id != MAT_HAND) {
        if (isEyeInWater == 1 && !is_under_water) {
            water = WaterColumn(max(0.05, -opaque.position.y), waterAttenuation(viewerClimate()), sky_light);
        } else if (isEyeInWater == 0 && is_window_glass(interface_id)) {
            // The front depth is glass, so it cannot identify a flooded
            // receiver. Use the same captured exit as underwater sunlight.
            vec3 receiver = camera_to_grid(opaque.position) + flat_face_normal * 0.01;
            WaterExit exit_above = trace_water_exit(receiver, vec3(0.0, 1.0, 0.0), float(voxel_extent.y));
            if (exit_above.distance > 0.0) {
                is_under_water = true;
                water = WaterColumn(exit_above.distance, exit_above.extinction, exit_above.sky_access);
            }
        } else if (isEyeInWater != 1 && is_under_water) {
            SceneHit entry = front_hit(uv, depth);
            if (entry.found) {
                vec3 color = interface_id == MAT_COLORED_WATER ? texelFetch(colortex4, pixel, 0).rgb : vec3(1.0);
                water = WaterColumn(max(0.0, entry.position.y - opaque.position.y),
                                    water_extinction(interface_id, color), layer.sky);
            }
        }
    }

    Surface surface = Surface(opaque.position, flat_face_normal, detailed_normal, color_and_ao.a,
                              block_and_corner.y, lighting.parallax_visibility, sky_light, block_and_corner.x);
    MaterialSample source =
        MaterialSample(material_id, color_and_ao.rgb, pbr_sample, lighting.emission, lighting.mask_coverage);
    SurfaceResponse response = surface_response(surface, source, dir_to_camera, !is_under_water);
    vec4 irradiance = vec4(0.0);
    if (trace_diffuse && material_id != MAT_HAND)
        irradiance = upsample_irradiance(uv, opaque.position, flat_face_normal, response.highlight.normal);

    LampOwner owner = emitter_owner(camera_to_grid(opaque.position), flat_face_normal, lighting.emitter_class);
    LocalLighting local = camera_lamps(pixel, surface, owner, response);
    Shading shaded = shade_surface(surface, material_id, response, local, water, KV_SHADOW_TAPS, irradiance);
    vec3 final_radiance = display_lighting(shaded, surface, source, opaque.near_depth >= 1.0);
    // Reflections keep the whole radiance. A negative range tells diffuse
    // rays to resolve this lamp in the world, where emission is separable.
    float range = material_id == MAT_HAND ? 0.0 : length(opaque.position);
    if (owner.present) range = -range;
    lit_scene_out = vec4(shaded.outgoing, range);
    camera_light_out = vec4(KV_DEBUG == 0 ? shaded.camera : final_radiance, shaded.roughness);
    sharp_reflection_out = vec4(sqrt(shaded.sharp), shaded.film);
}
