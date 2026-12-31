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

// This is the last reader of the opaque G-buffer at this pixel. Resolve
// the face, including ownership of a thin emitter, before shading can
// perturb the normal or replace the input attachments.
struct CameraSurface {
    Surface surface;
    MaterialSample source;
    LampOwner owner;
    vec2 wind_motion;
};

CameraSurface read_camera_surface(ivec2 pixel, vec3 position) {
    vec4 color_and_ao = imageLoad(colorimg0, pixel);
    vec4 normal_and_light = texelFetch(colortex1, pixel, 0);
    vec4 face_meta = texelFetch(colortex3, pixel, 0);
    vec4 pbr_sample = imageLoad(colorimg2, pixel);

    vec2 block_and_corner = unpack_block_and_corner(normal_and_light.z);
    SurfaceLighting lighting = unpack_surface_lighting(face_meta);
    vec3 face = decode_octahedral(face_meta.xy);
    float sky_light = is_end ? 1.0 : surface_sky(normal_and_light.w);
    Surface surface = Surface(position, face, decode_octahedral(normal_and_light.xy), color_and_ao.a,
                              block_and_corner.y, lighting.parallax_visibility, surface_depression(normal_and_light.w),
                              sky_light, block_and_corner.x);
    MaterialSample source = MaterialSample(lighting.material, color_and_ao.rgb, pbr_sample,
                                           lighting.emission, lighting.mask_coverage);
    LampOwner owner = emitter_owner(camera_to_grid(position), face, lighting.emitter_class);
    return CameraSurface(surface, source, owner, unpack_wind_motion(face_meta));
}

// The camera and the sun need not enter through the same surface.
// Through glass, the front depth belongs to the window, so the visibility
// pass checks the water column at the receiver itself.
SolarVisibility camera_visibility(ivec2 pixel, vec2 uv, Surface surface, int material_id, out bool behind_water) {
    int interface_id = visible_interface(pixel, front_depth(uv)).material;
    behind_water = material_id != MAT_HAND && is_water_material(interface_id);
    if (!is_overworld)
        return trace_sunlight(surface.position, surface.face_normal, material_id, surface.height_visibility,
                              surface.sky_access, DRY, KV_SHADOW_TAPS);

    SolarVisibility visibility = unpack_solar_visibility(texelFetch(colortex22, pixel, 0));
    if (isEyeInWater == 0 && is_window_glass(interface_id)) behind_water = visibility.submerged;
    return visibility;
}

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

    CameraSurface hit = read_camera_surface(pixel, opaque.position);
    Surface surface = hit.surface;
    int material_id = hit.source.id;
    bool behind_water;
    SolarVisibility visibility = camera_visibility(pixel, uv, surface, material_id, behind_water);
    vec3 dir_to_camera = normalize(-surface.position);

    // A refracted camera path still has direct highlights. Reserve a
    // mirror lobe only when the reflection pass can actually return it.
    if (visibility.submerged && isEyeInWater == 0)
        dir_to_camera = vec3(dir_to_camera.x * WATER_ETA, underwater_cosine(dir_to_camera.y),
                             dir_to_camera.z * WATER_ETA);
    int view_path = behind_water ? transmitted_view : camera_view;
    SurfaceMaterial material = evaluate_material(surface, hit.source, visibility.submerged);
    float disturbance;
    surface.shading_normal = puddle_normal(surface.position, surface.face_normal, surface.shading_normal,
                                           material.puddle, disturbance);
    SurfaceResponse response =
        surface_response(surface, hit.source, material, dir_to_camera, visibility.submerged, view_path);
    vec4 irradiance = vec4(0.0);
    if (trace_diffuse && material_id != MAT_HAND) {
        irradiance = upsample_irradiance(pixel, surface.position, surface.face_normal, response.highlight.normal);
        // A refracted lake bed leaves the viewport before the surface above it.
        // Match its off-screen probe lighting while depth and motion are still valid.
        if (behind_water && visibility.submerged) {
            float screen_weight = screen_edge_support(uv, 0.07 * render_extent().y);
            irradiance *= mix(1.0, screen_weight, voxel_support(surface.position));
        }
    }

    LocalLighting local = camera_lamps(pixel, surface, hit.owner, response);
    Shading shaded = shade_surface(surface, material_id, response, local, visibility, irradiance, true);

    // The terrain stays fixed while the moving water changes its radiance.
    // Let TAA keep the undisturbed parts of the same paving stone.
    if (disturbance > 0.0) {
        // Unlike deep water the film also catches light returned by the
        // stone just beneath it. Keep the crest in the local light's colour.
        vec3 film_light = 2.0 * diffuse_sky_light() * surface.sky_access + 5.0 * shaded.indirect * response.diffuse;
        vec3 sheen = film_light * disturbance;
        shaded.camera += sheen;
        float change = luminance(sheen) / max(0.001, luminance(shaded.camera));
        shaded.light_change = max(shaded.light_change, min(0.25, max(change, 2.0 * disturbance)));
    }

    vec3 display = display_lighting(shaded, surface, hit.source, opaque.near_depth >= 1.0);
    // Reflections keep the whole radiance. A negative range tells diffuse
    // rays to resolve this lamp in the world, where emission is separable.
    float range = material_id == MAT_HAND ? 0.0 : length(surface.position);
    if (hit.owner.present) range = -range;
    imageStore(colorimg23, pixel, receiver_motion(material_id, hit.wind_motion, shaded.light_change));
    imageStore(colorimg6, pixel, vec4(shaded.outgoing, range));
    imageStore(colorimg0, pixel, vec4(display, shaded.roughness));
    imageStore(colorimg2, pixel, vec4(sqrt(shaded.mirror), shaded.puddle));
}
