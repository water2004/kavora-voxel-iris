#include "/lib/water/medium.glsl"
#include "/lib/environment/reflection.glsl"
#include "/lib/water/waves.glsl"
#include "/lib/light/secondary.glsl"
#include "/lib/world/screen_trace.glsl"

struct OpticalPath {
    vec3 radiance;
    float travel;
};

float screen_path(vec3 origin, vec3 direction, bool underwater, out OpticalPath path) {
    ScreenHit hit;
    float confidence =
        trace_screen_ray(origin, direction, underwater ? 40.0 : 96.0, glossy_trace, underwater, hit);
    path.travel = hit.travel;
    path.radiance = confidence > 0.0 ? textureLod(colortex6, sceneUV(hit.uv), 0.0).rgb : vec3(0.0);
    return confidence;
}

OpticalPath blend_paths(OpticalPath fallback, OpticalPath screen, float confidence) {
    return OpticalPath(mix(fallback.radiance, screen.radiance, confidence),
                       mix(fallback.travel, screen.travel, confidence));
}

OpticalPath trace_air(vec3 origin, vec3 direction, float openness, float slope_deviation) {
    OpticalPath screen;
    float confidence = screen_path(origin, direction, false, screen);
    if (confidence > 0.998) return screen;

    OpticalHit hit;
    OpticalPath fallback;
    if (trace_world_ray(origin, direction, 54.0, hit)) {
        fallback = OpticalPath(hit_radiance(hit, direction, DRY), length(hit.point - origin));
    } else {
        vec3 sky = reflectedSky(direction, slope_deviation) * smoothstep(0.0, 0.86, openness);
        fallback = OpticalPath(sky, 1e4);
    }
    return blend_paths(fallback, screen, confidence);
}

vec4 registered_bed(vec3 hit_position) {
    vec3 projected_hit = toScreen(hit_position);
    if (projected_hit.z <= 0.0 || any(greaterThanEqual(abs(projected_hit.xy - 0.5), vec2(0.5)))) return vec4(0.0);
    vec2 pixel = projected_hit.xy / pixelSize() - 0.5;
    ivec2 base_pixel = ivec2(floor(pixel));
    vec2 fraction = fract(pixel);
    float pixel_span = max(1e-6, render_pixel_span(length(hit_position)));
    vec4 radiance_and_weight = vec4(0.0);
    for (int corner = 0; corner < 4; corner++) {
        ivec2 corner_offset = ivec2(corner & 1, corner >> 1);
        ivec2 sample_pixel = base_pixel + corner_offset;
        if (any(greaterThanEqual(uvec2(sample_pixel), uvec2(renderSize())))) continue;
        SceneHit surface = opaque_hit((vec2(sample_pixel) + 0.5) * pixelSize());
        if (!surface.found) continue;
        vec2 axis_weight = mix(1.0 - fraction, fraction, vec2(corner_offset));
        float sample_weight = axis_weight.x * axis_weight.y
                              * (1.0 - smoothstep(1.0, 2.0, length(surface.position - hit_position) / pixel_span));
        if (sample_weight > 0.0)
            radiance_and_weight += sample_weight * vec4(texelFetch(colortex6, sample_pixel, 0).rgb, 1.0);
    }
    return vec4(radiance_and_weight.rgb / max(radiance_and_weight.a, 1e-6),
                min(1.0, radiance_and_weight.a) * screen_edge_support(projected_hit.xy));
}

// A screen hit and the voxel fallback may end at different depths.
// Attenuate each path over its own length before blending at a silhouette.
OpticalPath trace_water(vec3 origin, vec3 direction, float openness, OpticalPath background, vec3 extinction) {
    vec3 light_direction = keyDir();
    vec3 sun = keyLight() * solar_visibility(origin, light_direction, openness) * cloudShadow(origin);
    WaterMedium medium =
        waterMedium(direction, skyIrradiance() * openness, interpolated_lamp_flux(origin), sun, light_direction, extinction);
    OpticalPath screen;
    float confidence = screen_path(origin, direction, true, screen);
    if (confidence > 0.0) screen.radiance = waterPath(screen.radiance, screen.travel, medium);
    if (confidence > 0.998) return screen;

    OpticalHit hit;
    OpticalPath fallback = background;
    if (trace_world_ray(origin, direction, 36.0, hit)) {
        vec4 bed = registered_bed(hit.point);
        fallback = OpticalPath(bed.rgb, length(hit.point - origin));
        if (bed.a < 0.999) {
            float depth = max(0.01, origin.y - hit.point.y);
            vec3 bottom = hit_radiance(hit, direction, WaterColumn(depth, extinction, openness));
            fallback.radiance = mix(bottom, bed.rgb, bed.a);
        }
    } else if (background.travel <= 0.0) {
        fallback = OpticalPath(vec3(0.0), 32.0);
    }
    fallback.radiance = waterPath(fallback.radiance, fallback.travel, medium);
    return blend_paths(fallback, screen, confidence);
}

// Glass and opaque reflectors use the same dry reflection path. Glass
// partitions the background, opaque materials already reserved this lobe.
struct Reflection {
    vec3 origin;
    vec3 direction;
    vec3 weight;
};

vec3 glass_background(vec3 background, vec3 position, vec3 view_ray, vec3 normal, InterfaceLayer layer,
                        vec4 glass, out Reflection reflection) {
    float density = layer.material == MAT_TINTED_GLASS ? max(0.58, glass.a) : glass.a;
    vec3 tint = glass.rgb * glass.rgb;
    vec3 transmitted = background * mix(vec3(1.0), tint, density);
    transmitted += tint * density * (0.18 * skyIrradiance() * layer.sky + 0.2 * interpolated_lamp_flux(position));

    float reflectance = 0.042 + 0.958 * pow(1.0 - saturate(-dot(normal, view_ray)), 5.0);
    vec3 direction = normalize(reflect(view_ray, normal));
    reflection = Reflection(position + normal * 0.015, direction, vec3(reflectance));
    return transmitted;
}

// Fresnel partitions energy between the air and water paths. Below the
// surface their roles swap, and total internal reflection can hide the sky.
vec3 shade_water(OpticalPath background, vec3 surface_position, vec3 view_ray, vec3 normal, InterfaceLayer layer,
                 vec3 color, out float motion_tag) {
    float openness = layer.sky;
    bool inside = isEyeInWater == 1 && normal.y < -0.92;
    vec3 geometric_normal = inside ? -normal : normal;
    float slope_deviation = 0.006;
    vec3 wave_normal = geometric_normal;
    if (geometric_normal.y > 0.92)
        wave_normal = waveNormal(surface_position, view_ray, length(surface_position), openness, geometric_normal,
                                 slope_deviation);
    if (inside) wave_normal = -wave_normal;
    float incident_cosine = saturate(-dot(wave_normal, view_ray));
    vec3 air_direction = inside ? refract(view_ray, wave_normal, 1.0 / WATER_ETA) : reflect(view_ray, wave_normal);
    bool total_internal_reflection = inside && dot(air_direction, air_direction) < 0.5;
    float reflectance = total_internal_reflection
                            ? 1.0
                            : waterFresnel(inside ? saturate(-dot(wave_normal, air_direction)) : incident_cosine);
    float air_weight = inside ? 1.0 - reflectance : reflectance;

    vec3 water_direction = inside ? reflect(view_ray, wave_normal) : refract(view_ray, wave_normal, WATER_ETA);
    if (geometric_normal.y > 0.92) water_direction.y = min(-0.002, water_direction.y);
    if (inside) background.travel = 0.0;
    vec3 extinction = water_extinction(layer.material, color);
    OpticalPath water = trace_water(surface_position - 0.01 * geometric_normal, normalize(water_direction),
                                    openness, background, extinction);
    OpticalPath air = OpticalPath(vec3(0.0), 1e4);
    if (!total_internal_reflection) {
        if (geometric_normal.y > 0.92) air_direction.y = max(0.002, air_direction.y);
        air = trace_air(surface_position + geometric_normal * 0.015, normalize(air_direction), openness,
                        slope_deviation);
    }

    // Reproject the path contributing most of the visible light.
    bool water_dominates = luminance(water.radiance) * (1.0 - air_weight) > luminance(air.radiance) * air_weight;
    float surface_distance = length(surface_position);
    float travel = water_dominates ? water.travel : air.travel;
    motion_tag = water_tag(water_dominates != inside, surface_distance / max(0.001, surface_distance + travel));
    return mix(water.radiance, air.radiance, air_weight);
}

Reflection glossy_reflection(vec3 surface_position, vec3 view_ray, vec4 face, vec4 surface, vec4 response) {
    vec3 face_normal = octDecode(face.xy);
    vec3 shading_normal = visible_normal(face_normal, octDecode(surface.xy), -view_ray);
    float film_weight = response.a;
    if (film_weight > 0.001 && face_normal.y > 0.9) {
        vec2 slope =
            rainPatch(eye_in_grid() + surface_position, 2.0 * length(surface_position) / renderSize().y, false)[2].xz;
        shading_normal = normalize(mix(shading_normal, face_normal, 0.7 * film_weight)
                                   - vec3(slope.x, 0.0, slope.y) * film_weight);
    }
    vec3 reflected = reflect(view_ray, shading_normal);
    if (dot(face_normal, reflected) < 0.0) reflected = reflect(view_ray, face_normal);
    return Reflection(surface_position + face_normal * 0.049, reflected, response.rgb * response.rgb);
}
