#include "/lib/water/air_path.glsl"
#include "/lib/water/waves.glsl"
#include "/lib/world/receiver.glsl"

// A screen hit and the voxel fallback may end at different depths.
// Attenuate each path over its own length before blending at a silhouette.
OpticalPath trace_water(vec3 origin, vec3 direction, float sky_access, OpticalPath background, vec3 extinction) {
    vec3 to_light = keyDir();
    vec3 sun = keyLight() * solar_visibility(origin, to_light, sky_access) * cloudShadow(origin);
    WaterMedium medium = sample_water_medium(direction, skyIrradiance() * sky_access, interpolated_lamp_flux(origin),
                                             sun, to_light, extinction);
    OpticalPath screen;
    float confidence = screen_path(origin, direction, true, colortex0, screen);
    if (confidence > 0.0) screen.radiance = apply_water_medium(screen.radiance, screen.travel, medium);
    if (confidence > accepted_screen_confidence) return screen;

    OpticalHit hit;
    OpticalPath fallback = background;
    if (trace_world_ray(origin, direction, 36.0, hit)) {
        vec4 bed_receiver;
        vec4 screen_bed = screen_hit_radiance(hit.point, hit.face, colortex0, bed_receiver);
        fallback = OpticalPath(screen_bed.rgb, length(hit.point - origin), bed_receiver);
        if (screen_bed.a < 0.999) {
            float vertical_depth = max(0.01, origin.y - hit.point.y);
            WaterColumn column = WaterColumn(vertical_depth, extinction, sky_access);
            Shading world_bed = shade_hit(hit, direction, column, transmitted_view);
            vec4 world_receiver = receiver_motion(cell_material(hit.cell.x), vec2(0.0), world_bed.light_change);
            fallback.receiver = combine_receivers(world_receiver, bed_receiver, screen_bed.a);
            fallback.radiance = mix(world_bed.camera, screen_bed.rgb, screen_bed.a);
        }
    } else if (background.travel <= 0.0) {
        fallback = OpticalPath(vec3(0.0), 32.0, static_receiver);
    }
    fallback.radiance = apply_water_medium(fallback.radiance, fallback.travel, medium);
    return blend_paths(fallback, screen, confidence);
}

// A zero normal means the ray already crossed a submerged glass face.
// There is no second air/water split or wave normal at that point.
struct WaterEntry {
    vec3 position;
    vec3 direction;
    vec3 normal;
    float sky;
    vec3 extinction;
};

// Fresnel partitions energy between the air and water paths. Below the
// surface their roles swap, and total internal reflection can hide the sky.
OpticalPath shade_water(OpticalPath background, WaterEntry entry, vec2 pixel_center, out float motion_tag) {
    const float horizontal_threshold = 0.92;
    vec3 surface_position = entry.position;
    vec3 view_ray = entry.direction;
    vec3 normal = entry.normal;
    float sky_access = entry.sky;
    bool submerged = dot(normal, normal) == 0.0;
    bool view_from_below = isEyeInWater == 1 && normal.y < -horizontal_threshold;
    vec3 outward_normal = view_from_below ? -normal : normal;
    bool horizontal_surface = outward_normal.y > horizontal_threshold;
    float camera_distance = length(surface_position);
    float slope_deviation = 0.006;
    float disturbance = 0.0;
    vec3 wave_normal = outward_normal;
    if (horizontal_surface)
        wave_normal = waveNormal(surface_position, view_ray, camera_distance, sky_access, outward_normal,
                                 slope_deviation, disturbance);

    // Wave slopes use the outward normal. Reflection and refraction need
    // the normal facing the viewer, even when looking up through the surface.
    if (view_from_below) wave_normal = -wave_normal;
    vec3 air_direction = view_from_below ? refract(view_ray, wave_normal, 1.0 / WATER_ETA)
                                         : reflect(view_ray, wave_normal);
    bool trace_above = !submerged && (!view_from_below || dot(air_direction, air_direction) > 0.5);
    float air_weight = 0.0;
    if (trace_above) {
        // Evaluate Fresnel from the air side for both directions of travel.
        float air_cosine = saturate(-dot(wave_normal, view_from_below ? air_direction : view_ray));
        float reflectance = water_fresnel(air_cosine, underwater_cosine(air_cosine));
        air_weight = view_from_below ? 1.0 - reflectance : reflectance;
    }

    vec3 water_direction = view_from_below ? reflect(view_ray, wave_normal)
                                           : refract(view_ray, wave_normal, WATER_ETA);
    if (horizontal_surface) water_direction.y = min(-0.002, water_direction.y);
    // From below, the straight background lies beyond the water surface.
    // It cannot supply the bed distance for an internally reflected ray.
    if (view_from_below) background.travel = 0.0;
    if (submerged) water_direction = view_ray;
    OpticalPath water = trace_water(surface_position - 0.01 * outward_normal, normalize(water_direction),
                                    sky_access, background, entry.extinction);
    OpticalPath air = OpticalPath(vec3(0.0), sky_path_length, static_receiver);
    if (trace_above) {
        if (horizontal_surface) air_direction.y = max(0.002, air_direction.y);
        air = trace_air(surface_position + outward_normal * 0.015, normalize(air_direction), sky_access,
                        slope_deviation, pixel_center);
    }

    // Reproject the path contributing most of the visible light.
    float water_light = luminance(water.radiance) * (1.0 - air_weight);
    float air_light = luminance(air.radiance) * air_weight;
    bool water_dominates = water_light > air_light;
    bool transmitted = water_dominates != view_from_below;
    float travel = water_dominates ? water.travel : air.travel;
    motion_tag = water_tag(transmitted, camera_distance / max(0.001, camera_distance + travel));
    // The wind vector must belong to the same path as the optical depth.
    vec4 receiver = water_dominates ? water.receiver : air.receiver;
    float air_share = air_light / max(1e-6, water_light + air_light);
    receiver.w = mix(water.receiver.w, air.receiver.w, air_share);
    vec3 radiance = mix(water.radiance, air.radiance, air_weight);
    if (!view_from_below && disturbance > 0.0)
        radiance += skyIrradiance() * sky_access * (1.0 - air_weight) * disturbance * 0.62;
    return OpticalPath(radiance, travel, receiver);
}
