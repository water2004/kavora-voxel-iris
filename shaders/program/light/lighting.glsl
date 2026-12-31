#include "/lib/core/gbuffer.glsl"
#include "/lib/core/scene_depth.glsl"
#include "/lib/light/lighting.glsl"
#include "/program/light/camera_lamps.glsl"
#include "/lib/sky/sky.glsl"
#include "/lib/sky/weather.glsl"
#include "/lib/temporal/receiver.glsl"
#include "/lib/water/ripple.glsl"

layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(1.0, 1.0);
uniform sampler2D colortex1, colortex3, colortex12, colortex22;

// Each invocation reads its own albedo/AO and LabPBR sample exactly once.
// The neighbouring normal samples for GI stay read-only in colortex1.
// After shading, 0 holds camera light and roughness, 2 holds sqrt(mirror)
// and puddle coverage, and 6 supplies outgoing radiance to other rays.
layout(rgba8) uniform writeonly image2D colorimg23;
layout(rgba16f) uniform image2D colorimg0;
layout(rgba8) uniform image2D colorimg2;
layout(rgba16f) uniform writeonly image2D colorimg6;

#include "/program/light/upsample.glsl"
#include "/program/light/debug.glsl"

void main() {
    ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
    if (!camera_ready() || any(greaterThanEqual(pixel, ivec2(render_extent())))) return;
    vec2 uv = (vec2(pixel) + 0.5) * render_pixel_uv();
    SceneHit opaque = opaque_hit(uv);
    if (!opaque.found) {
        vec4 sky = vec4(sky_radiance_for_pixel(world_view_ray(uv), vec2(pixel) + 0.5), 0.0);
        imageStore(colorimg23, pixel, static_receiver);
        imageStore(colorimg6, pixel, sky);
        imageStore(colorimg0, pixel, KV_DEBUG == 8 ? vec4(0.0) : sky);
        imageStore(colorimg2, pixel, vec4(0.0));
        return;
    }

    vec4 color_and_ao = imageLoad(colorimg0, pixel);
    vec4 normal_and_light = texelFetch(colortex1, pixel, 0);
    vec2 block_and_corner = unpack_block_and_corner(normal_and_light.z);
    vec4 extra_surface_data = texelFetch(colortex3, pixel, 0);
    vec4 pbr_sample = imageLoad(colorimg2, pixel);

    vec3 flat_face_normal = decode_octahedral(extra_surface_data.xy);
    vec3 detailed_normal = decode_octahedral(normal_and_light.xy);
    vec3 dir_to_camera = normalize(-opaque.position);

    SurfaceLighting lighting = unpack_surface_lighting(extra_surface_data);
    int material_id = lighting.material;
    float sky_light = is_end ? 1.0 : surface_sky(normal_and_light.w);

    // The Overworld shadow pass writes only opaque receivers. Other dimensions
    // have no shadow atlas and evaluate their light directly.
    SolarVisibility visibility;
    int interface_id = visible_interface(pixel, front_depth(uv)).material;
    bool behind_water = material_id != MAT_HAND && is_water_material(interface_id);
    if (is_overworld) {
        vec4 beam = texelFetch(colortex22, pixel, 0);
        visibility = SolarVisibility(beam.rgb, max(0.0, beam.a), beam.a < 0.0, beam.a < 0.0 ? beam.a + 2.0 : 0.0);
        // A lake bed seen through glass has the window's front depth.
        if (isEyeInWater == 0 && is_window_glass(interface_id)) behind_water = visibility.submerged;
    } else {
        visibility = trace_sunlight(opaque.position, flat_face_normal, material_id,
                                    lighting.parallax_visibility, sky_light, DRY, KV_SHADOW_TAPS);
    }

    Surface surface = Surface(opaque.position, flat_face_normal, detailed_normal, color_and_ao.a,
                              block_and_corner.y, lighting.parallax_visibility, surface_depression(normal_and_light.w),
                              sky_light, block_and_corner.x);
    MaterialSample source =
        MaterialSample(material_id, color_and_ao.rgb, pbr_sample, lighting.emission, lighting.mask_coverage);
    // A refracted camera path still has direct highlights. Reserve a
    // mirror lobe only when the reflection pass can actually return it.
    if (visibility.submerged && isEyeInWater == 0)
        dir_to_camera = vec3(dir_to_camera.x * WATER_ETA, underwater_cosine(dir_to_camera.y),
                             dir_to_camera.z * WATER_ETA);
    int view_path = behind_water ? transmitted_view : camera_view;
    SurfaceMaterial material = evaluate_material(surface, source, visibility.submerged);
    float disturbance;
    surface.shading_normal = puddle_normal(opaque.position, flat_face_normal, detailed_normal, material.puddle,
                                          disturbance);
    SurfaceResponse response =
        surface_response(surface, source, material, dir_to_camera, visibility.submerged, view_path);
    vec4 irradiance = vec4(0.0);
    if (trace_diffuse && material_id != MAT_HAND) {
        irradiance = upsample_irradiance(pixel, opaque.position, flat_face_normal, response.highlight.normal);
        // A refracted lake bed leaves the viewport before the surface above it.
        // Match its off-screen probe lighting while depth and motion are still valid.
        if (behind_water && visibility.submerged) {
            float screen_weight = screen_edge_support(uv, 0.07 * render_extent().y);
            irradiance *= mix(1.0, screen_weight, voxel_support(opaque.position));
        }
    }

    LampOwner owner = emitter_owner(camera_to_grid(opaque.position), flat_face_normal, lighting.emitter_class);
    LocalLighting local = camera_lamps(pixel, surface, owner, response);
    Shading shaded = shade_surface(surface, material_id, response, local, visibility, irradiance, true);
    // The terrain stays fixed while the moving water changes its radiance.
    // Let TAA keep the undisturbed parts of the same paving stone.
    if (disturbance > 0.0) {
        // Unlike deep water the film also catches light returned by the
        // stone just beneath it. Keep the crest in the local light's colour.
        vec3 film_light = 2.0 * diffuse_sky_light() * sky_light + 5.0 * shaded.indirect * response.diffuse;
        vec3 sheen = film_light * disturbance;
        shaded.camera += sheen;
        float change = luminance(sheen) / max(0.001, luminance(shaded.camera));
        shaded.light_change = max(shaded.light_change, min(0.25, max(change, 2.0 * disturbance)));
    }
    vec3 final_radiance = display_lighting(shaded, surface, source, opaque.near_depth >= 1.0);
    // Reflections keep the whole radiance. A negative range tells diffuse
    // rays to resolve this lamp in the world, where emission is separable.
    float range = material_id == MAT_HAND ? 0.0 : length(opaque.position);
    if (owner.present) range = -range;
    imageStore(colorimg23, pixel, receiver_motion(material_id, unpack_wind_motion(extra_surface_data),
                                               shaded.light_change));
    imageStore(colorimg6, pixel, vec4(shaded.outgoing, range));
    imageStore(colorimg0, pixel, vec4(KV_DEBUG == 0 ? shaded.camera : final_radiance, shaded.roughness));
    imageStore(colorimg2, pixel, vec4(sqrt(shaded.sharp), shaded.puddle));
}
