#include "/lib/water/medium.glsl"
#include "/lib/environment/reflection.glsl"
#include "/lib/water/waves.glsl"
#include "/lib/light/secondary.glsl"
#include "/lib/world/screen_trace.glsl"

// Prefer the rasterized hit while it is reliable. At silhouettes and
// screen edges, blend toward the same material sampled from the world.
// Apply absorption only along the segment actually travelled in water.
vec3 sceneRay(vec3 ray_origin, vec3 ray_direction, float openness, bool through_water, float slope_deviation,
              vec3 continuation, float background_distance, out float travel) {
    WaterMedium medium;
    if (through_water) {
        vec3 light_direction = keyDir();
        vec3 sun = keyLight() * shadowAt(ray_origin, light_direction, 1) * openness * cloudShadow(ray_origin);
        medium = waterMedium(ray_direction, skyIrradiance() * openness, cellFlux(ray_origin), sun, light_direction,
                             viewerClimate());
    }
    vec2 hit_uv = vec2(0.0);
    float screen_distance = 0.0;
    float screen_confidence =
        screenRay(ray_origin, ray_direction, through_water ? 40.0 : 96.0, through_water, hit_uv, screen_distance);
    vec3 screen_radiance = vec3(0.0);
    if (screen_confidence > 0.0) {
        screen_radiance = textureLod(colortex6, sceneUV(hit_uv), 0.0).rgb;
        if (through_water) screen_radiance = waterPath(screen_radiance, screen_distance, medium);
        if (screen_confidence > 0.998) {
            travel = screen_distance;
            return screen_radiance;
        }
    }
    OpticalHit hit;
    vec3 fallback_radiance;
    if (traceWorld(ray_origin, ray_direction, through_water ? 36.0 : 54.0, hit)) {
        travel = length(hit.point - ray_origin);
        vec4 registered_color = through_water ? registeredBed(hit.point) : vec4(0.0);
        fallback_radiance = registered_color.rgb;
        if (registered_color.a < 0.999) {
            float depth = through_water ? max(0.01, ray_origin.y - hit.point.y) : 0.0;
            fallback_radiance =
                mix(hitRadiance(hit, ray_direction, through_water, depth), fallback_radiance, registered_color.a);
        }
        if (through_water) fallback_radiance = waterPath(fallback_radiance, travel, medium);
    } else if (through_water) {
        travel = background_distance > 0.0 ? background_distance : 32.0;
        fallback_radiance = waterPath(background_distance > 0.0 ? continuation : vec3(0.0), travel, medium);
    } else {
        travel = 1e4;
        fallback_radiance = reflectedSky(ray_direction, slope_deviation) * smoothstep(0.0, 0.86, openness);
    }
    if (screen_confidence > 0.0) travel = mix(travel, screen_distance, screen_confidence);
    return mix(fallback_radiance, screen_radiance, screen_confidence);
}

// Fresnel partitions energy between the air and water paths. Below the
// surface their roles swap, and total internal reflection can hide the sky.
vec3 interfaceRadiance(vec3 hdr, vec3 surface_position, vec3 view_ray, vec3 normal, int material_id, float openness,
                       vec4 glass, float background_distance, out float parallax) {
    bool water = material_id == MAT_WATER;
    bool inside = water && isEyeInWater == 1 && normal.y < -0.92;
    vec3 geometric_normal = inside ? -normal : normal;
    float slope_deviation = 0.006;
    vec3 wave_normal = geometric_normal;
    if (water && geometric_normal.y > 0.92)
        wave_normal = waveNormal(surface_position, view_ray, length(surface_position), openness, geometric_normal,
                                 slope_deviation);
    if (inside) wave_normal = -wave_normal;
    float incident_cosine = saturate(-dot(wave_normal, view_ray));
    vec3 air_direction = inside ? refract(view_ray, wave_normal, 1.0 / WATER_ETA) : reflect(view_ray, wave_normal);
    bool total_internal_reflection = inside && dot(air_direction, air_direction) < 0.5;
    float reflectance =
        water ? (total_internal_reflection
                     ? 1.0
                     : waterFresnel(inside ? saturate(-dot(wave_normal, air_direction)) : incident_cosine))
              : 0.042 + 0.958 * pow(1.0 - incident_cosine, 5.0);
    float air_weight = inside ? 1.0 - reflectance : reflectance;
    vec3 water_radiance = hdr;
    float water_distance = background_distance;
    if (water) {
        vec3 water_direction = inside ? reflect(view_ray, wave_normal) : refract(view_ray, wave_normal, WATER_ETA);
        if (geometric_normal.y > 0.92) water_direction.y = min(-0.002, water_direction.y);
        water_radiance = sceneRay(surface_position - 0.01 * geometric_normal, normalize(water_direction), openness,
                                  true, slope_deviation, hdr, inside ? 0.0 : background_distance, water_distance);
    } else {
        float density = material_id == MAT_TINTED_GLASS ? max(0.58, glass.a) : glass.a;
        water_radiance *= mix(vec3(1.0), glass.rgb * glass.rgb, density);
        water_radiance += glass.rgb * glass.rgb * density
                          * (0.18 * skyIrradiance() * openness + 0.2 * cellFlux(surface_position));
    }
    float travel = 1e4;
    vec3 air_radiance = vec3(0.0);
    if (!total_internal_reflection) {
        if (water && geometric_normal.y > 0.92) air_direction.y = max(0.002, air_direction.y);
        air_direction = normalize(air_direction);
        air_radiance = sceneRay(surface_position + geometric_normal * 0.015, air_direction, openness, false,
                                slope_deviation, vec3(0.0), 0.0, travel);
    }
    bool water_dominates = luminance(water_radiance) * (1.0 - air_weight) > luminance(air_radiance) * air_weight;
    float surface_distance = length(surface_position);
    float distance_ratio =
        surface_distance / max(0.001, surface_distance + (water_dominates ? water_distance : travel));
    parallax = (water_dominates != inside ? 1.0 : 0.0) + 0.99 * distance_ratio;
    return mix(water_radiance, air_radiance, air_weight);
}

vec3 gloss(vec3 hdr, vec3 surface_position, vec3 view_ray, vec4 face) {
    vec4 surface = textureLod(colortex1, sceneUV(uv), 0.0);
    vec3 face_normal = octDecode(face.xy);
    vec3 shading_normal = visibleNormal(face_normal, octDecode(surface.xy), -view_ray);
    vec4 response = texelFetch(colortex2, ivec2(gl_FragCoord.xy), 0);
    if (peak(response.rgb) <= 0.0) return hdr;
    float film_weight = response.a;
    if (film_weight > 0.001 && face_normal.y > 0.9) {
        vec2 slope =
            rainPatch(eyePoint() + surface_position, 2.0 * length(surface_position) / renderSize().y, false)[2].xz;
        shading_normal = normalize(mix(shading_normal, face_normal, 0.7 * film_weight)
                                   - vec3(slope.x, 0.0, slope.y) * film_weight);
    }
    vec3 reflected = reflect(view_ray, shading_normal);
    if (dot(face_normal, reflected) < 0.0) reflected = reflect(view_ray, face_normal);
    float travel;
    vec3 radiance = sceneRay(surface_position + face_normal * 0.049, reflected, surface.w, false, 0.006, vec3(0.0),
                             0.0, travel);
    return hdr + response.rgb * response.rgb * radiance;
}
