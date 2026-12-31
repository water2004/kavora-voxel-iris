#include "/lib/light/daylight.glsl"
#include "/lib/sky/weather.glsl"
#include "/lib/sky/lightning.glsl"
#include "/lib/light/water_sun.glsl"
#include "/lib/water/caustic_sample.glsl"
#include "/lib/volume/noise_volume.glsl"
#include "/lib/core/noise.glsl"
#define KV_FOG_COMPUTE
#include "/lib/volume/fog.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
const vec2 workGroupsRender = vec2(1.0, 0.75);
#ifdef KV_OVERWORLD
#include "/lib/sky/falling_weather.glsl"
#define secondsNow cloud_seconds
#else
#define secondsNow frameTimeCounter
#endif
#include "/lib/volume/incident_light.glsl"

// Artist-defined equilibrium radiance and extinction (m^-1) for each
// volcanic aerosol. Local emitters and their bounce enter separately.
const vec4 wastes = vec4(0.009, 0.0010, 0.0008, 0.010);
const vec4 soul = vec4(0.0006, 0.0085, 0.013, 0.022);
const vec4 crimson = vec4(0.020, 0.0008, 0.0014, 0.016);
const vec4 warped = vec4(0.0016, 0.0028, 0.011, 0.016);
const vec4 basalt = vec4(0.010, 0.0065, 0.006, 0.024);

// Iris supplies the viewer biome. Smooth each contribution independently.
uniform float kvSoul, kvCrimson, kvWarped, kvBasalt;
vec4 cinderAir(vec3 world) {
    vec4 medium = wastes + kvSoul * (soul - wastes) + kvCrimson * (crimson - wastes) + kvWarped * (warped - wastes)
                  + kvBasalt * (basalt - wastes);
    medium = mix(wastes, medium, KV_BIOMES);
    vec3 drift = world - vec3(0.25, 0.34, -0.5) * secondsNow;
    float ash = lattice_value_noise(drift / 32.0, 2048, true);
    float dust = lattice_value_noise((drift + ash * 5.0) / 8.0, 8192, true);
    medium.w *= 0.36 + 0.83 * ash + 0.43 * dust;
    return medium;
}

// Low-frequency world-locked moist air near the condensation layer.
// Voxel data contains a habitat estimate at quart-biome resolution.
float extinctionAt(vec3 world, vec4 climate, float sky_access, out float dry_air) {
    float humidity = 0.425 + dot(climate, vec4(0.575, -0.378, -0.11, -0.055));
    float height_above_sea = world.y - 64.0;
    float exposure = mix(0.14, 1.0, smoothstep(0.0, 0.46, sky_access));
    float morning = world_sun_direction().x > 0.0 ? 1.0 - smoothstep(0.23, 0.63, world_sun_direction().y)
                                     : (0.37 - 0.37 * smoothstep(0.16, 0.41, world_sun_direction().y));
    morning *= smoothstep(-0.19, 0.04, world_sun_direction().y);
    float mist_strength = max(KV_MORNING_MIST * morning, 0.82 * rainStrength);
    float mist = 0.0;
    if (mist_strength > 0.01) {
        vec2 wind_offset = world.xz - vec2(0.3125, 0.125) * secondsNow;
        float fogbank = lattice_value_noise(vec3(wind_offset.x, 0, wind_offset.y) / 128.0, 512, false);
        float curl = lattice_value_noise(vec3(wind_offset.x, height_above_sea * 1.4, wind_offset.y) / 32.0, 2048, true);
        float mask = smoothstep(0.12, 0.86, mix(fogbank, curl, 0.27));
        float height = exp(-abs(height_above_sea) / (height_above_sea > 0.0 ? 18.0 : 8.0));
        float woodland = smoothstep(0.46, 0.68, humidity) * smoothstep(2.0, 11.0, height_above_sea);
        mist = 0.021 * mist_strength * humidity * height * (0.16 + 0.89 * mask)
               * (1.0 + 2.05 * KV_WOODLAND_MIST * woodland);
        // A shallow temperature inversion gathers above water level and
        // dissolves into smaller filaments of mist among the tree trunks.
        if (height_above_sea < 52.0 && height_above_sea > -7.0) {
            vec3 phase = vec3(wind_offset / 128.0, height_above_sea / 31.0);
            vec4 low = sample_noise_volume(phase);
            float strand = smoothstep(0.43, 0.78, dot(low.xyz, vec3(0.56, 0.32, 0.12)));
            float layer = height_above_sea - 1.8 - (low.g - 0.5) * 3.0 - (fogbank - 0.5) * 6.0;
            float bank = exp(-0.50 * layer * layer) * (0.085 + strand);
            float wisps = (strand * strand + 0.068) * exp(-0.045 * abs(height_above_sea - 12.0));
            wisps *= smoothstep(-7.0, 3.0, height_above_sea) * (1.0 - smoothstep(36.0, 52.0, height_above_sea));
            mist +=
                mist_strength * humidity * (0.040 * bank + 0.056 * wisps * (0.14 + KV_WOODLAND_MIST * woodland));
        }
    }
    float profile = exp(-max(0.0, height_above_sea) / KV_HAZE_HEIGHT);
    dry_air = haze_density(climate, 0.0) * profile;
    return haze_density(climate, exposure * rainStrength) * profile + exposure * mist;
}

#ifdef KV_OVERWORLD
// The rain shaft ends at the local roof. The density of falling drops
// is independent of the ground mist's exponential height profile.
float precipitation_fraction(vec3 position) {
    if (precipitation_radius == 0u || !in_voxel_window(ivec3(floor(position)))) return 0.0;
    WeatherColumn weather = falling_weather(ivec2(floor(position.xz)), int(precipitation_radius));
    if (weather.kind == NO_PRECIPITATION) return 0.0;
    float below_cloud = precipitation_ceiling - (position.y - eye_in_grid().y);
    return smoothstep(0.0, 1.0, position.y - float(weather.roof_height)) * smoothstep(0.0, 80.0, below_cloud);
}

// Lamp energy scattered per block. Let weak light carry outwards, but
// soften the bright core so it cannot bleach an emitter's own texture.
vec3 lamp_scattering(vec3 lamps, vec3 position, float extinction, float dry_air) {
    float energy = peak(lamps);
    if (rainStrength <= 0.0 || energy <= 0.0) return lamps * extinction;
    vec3 tint = lamps / max(energy, 1e-5);
    float droplet_density = 0.0062 * precipitation_fraction(position);
    vec3 glint = lamps * mix(vec3(1.0), tint, 0.76) * inversesqrt(1.0 + 0.42 * energy);
    return mix(lamps * extinction, KV_FOG * (lamps * dry_air + droplet_density * glint), rainStrength);
}
#endif

// A broad art-directed band of converging shafts modulates the FFT
// caustics in suspension. Integrate along the projected ray footprint
// so thin shafts don't break up at the logarithmic shell boundaries.
float shaft_convergence(vec2 entry) {
    vec4 wave_noise = sample_noise_volume(vec3(entry, secondsNow * (164.0 / 65536.0)));
    float broad = smoothstep(0.52, 0.735, 0.57 * wave_noise.r + 0.43 * wave_noise.g);
    float narrow = smoothstep(0.53, 0.75, 0.41 * wave_noise.g + 0.59 * wave_noise.b);
    return 0.1 + 3.9 * broad * broad + 2.8 * narrow * narrow;
}

float underwater_shaft_gain(vec3 receiver_in_grid, vec3 to_light, vec3 to_surface,
                            float water_distance, vec2 footprint) {
    if (water_distance <= 0.0) return 1.0;
    vec2 entry_xz = water_entry_xz(receiver_in_grid, to_surface, water_distance);
    vec2 swell_slope = entry_swell_slope(entry_xz);
    vec2 slope = swell_slope * KV_SWELL;
    // Integer periods in the 65536 m and 65536 s rebasing windows.
    const float cycles = 2427.0 / 65536.0;
    vec2 entry = (entry_xz - 1.65 * slope) * cycles - vec2(388.0, 158.0) * (secondsNow / 65536.0);
    vec2 half_step = (0.288675 * cycles) * footprint;
    float shafts = 0.5 * (shaft_convergence(entry - half_step) + shaft_convergence(entry + half_step));

    // Horizontal caustic planes use vertical depth. Shaft coherence fades
    // with the full distance traveled along the refracted beam.
    float vertical_depth = water_distance * to_surface.y;
    float strength = caustic_strength(to_light.y, vertical_depth);
    float gain = 1.0;
    if (strength != 0.0)
        gain = min(2.6, caustic_gain(entry_xz, swell_slope, to_light, to_surface, vertical_depth, strength).x);
    float detail = 1.0 - smoothstep(0.17, 0.8, length(footprint));
    float coherence = smoothstep(0.2, 3.0, water_distance) * (1.0 - smoothstep(29.0, 49.0, water_distance));
    return mix(1.0, shafts * mix(1.0, gain, 0.82 * detail), coherence);
}

// Water occupies the first camera segment. The pixel shader supplies
// its exact endpoint, so it does not need a low-resolution depth approximation.
// Evaluate the directional source before integrating the three channels.
vec3 submerged_source(vec3 receiver_in_grid, vec3 ray, uvec2 voxel, float slice_length) {
    if (voxel_kind(voxel) == KV_SOLID) return vec3(0.0);
    vec3 to_light = key_light_direction();
    vec3 to_surface = refracted_sun_direction(to_light);
    float anisotropy = 0.4;
    WaterExit path;
    vec3 transmittance = trace_sun_through_water(receiver_in_grid, to_light, to_surface, path);
    float scatter_cosine = clamp(dot(ray, to_surface), -1.0, 1.0);
    float lobe = mix(henyey_greenstein(scatter_cosine, 0.47), henyey_greenstein(scatter_cosine, 0.78), 0.24);
    float gain = 1.0;
    if (!is_end && !is_nether) {
        vec2 footprint = slice_length * (ray.xz - ray.y * to_surface.xz / to_surface.y);
        gain = underwater_shaft_gain(receiver_in_grid, to_light, to_surface, path.distance, footprint);
    }
    vec3 sun = atmospheric_beam() * transmittance * lobe * gain * vec3(1.24, 1.65, 1.47);
    MediumLight field = medium_incident_light(receiver_in_grid, ray, anisotropy, true);
    return KV_SHAFTS * sun + field.indirect + KV_LAMPS * field.lamps;
}

// A slow sheet of luminescent dust drifts between the islands. Both
// density and colour are functions of the world, so the optical length
// ends at the visible face even when looking up from underneath it.
vec4 endDust(vec3 world_position, vec3 ray, float width) {
    float band = exp(-0.036 * abs(world_position.y - 46.0));
    float background = 0.000095 + 0.00098 * band;
    if (abs(world_position.y - 34.0) > 68.0) return vec4(0.0, 0.0, 0.0, background);
    vec2 xz = (world_position.xz - vec2(0.625, 0.125) * secondsNow) / vec2(1024.0, 512.0);
    vec4 field = sample_noise_volume(vec3(xz, 0.19));
    vec3 curl_position = vec3(1.5 * xz, world_position.y / 192.0 - secondsNow / 8192.0) + 0.23 * field.yxz;
    vec4 curl = sample_noise_volume(curl_position);
    float offset = 43.0 * (field.x - 0.52) + 21.0 * (field.y - 0.49) + 8.0 * (curl.z - 0.47);
    float sheet_offset = world_position.y - 33.0 - offset;
    float slope = dot(ray, vec3(0.095, 1.0, 0.15));
    float footprint = width * (abs(slope) + 0.19);
    float scale = inversesqrt(33.0 + 0.085 * footprint * footprint);
    float thick = exp(-0.5 * sheet_offset * sheet_offset * scale * scale) * (5.75 * scale);
    float strand = smoothstep(0.40, 0.78, 0.52 * field.g + 0.18 * field.b + 0.24 * curl.y + 0.18 * curl.z);
    float cloud = (0.00084 + 0.012 * strand * strand) * thick;
    float total_extinction = background + cloud;
    vec3 light = mix(vec3(0.030, 0.011, 0.073), vec3(0.013, 0.059, 0.099),
                     smoothstep(0.40, 0.80, 0.78 * field.r + 0.22 * curl.r));
    return vec4(light * (cloud / total_extinction), total_extinction);
}

vec3 fog_beam_transmittance(MediumLight field, vec3 eye_offset, vec3 ray, float slice_start, float slice_length,
                            vec3 light_direction, float scatter_cosine) {
    float probe_weight = field.probe_coverage * (1.0 - smoothstep(0.55, 0.8, scatter_cosine));
    if (probe_weight >= 0.999) return field.beam_transmission;
    vec3 incident;
    if (scatter_cosine > 0.64 && slice_start > 1.0) {
        // In the forward cone, filter along the slice and share the cloud sample.
        vec3 offset = ray * (slice_length * 0.272);
        incident = 0.5 * (solar_visibility(eye_offset - offset, light_direction, field.sky_access)
                        + solar_visibility(eye_offset + offset, light_direction, field.sky_access));
    } else {
        incident = solar_visibility(eye_offset, light_direction, field.sky_access);
    }
    if (light_direction.y > 0.04 && peak(incident) > 0.012) incident *= cloud_shadow(eye_offset);
    return mix(incident, field.beam_transmission, probe_weight);
}

float fogPhase(float cosine, float anisotropy) {
    return mix(henyey_greenstein(cosine, anisotropy), henyey_greenstein(cosine, 0.81), 0.16);
}

// The host provides one shadow map. Near the horizon both discs can
// illuminate the air, but only the one above it has a map. Let the
// resolved visibility take over from sky access across one disc radius.
// The sunset colour and intensity already live in the two beam probes.
vec3 fogBeam(vec3 direction, float cosine, float anisotropy, float extinction, float sky_access, vec3 visibility) {
    float sun_height = world_sun_direction().y;
    float low_sun_weight = is_end ? 0.0
                                  : (1.0 - smoothstep(0.2, 0.78, sun_height)) * smoothstep(0.02, 0.18, sun_height)
                                        * (1.0 - rainStrength);
    float phase = mix(fogPhase(cosine, anisotropy),
                      mix(henyey_greenstein(cosine, 0.51), henyey_greenstein(cosine, 0.75), 0.35), low_sun_weight);
    float optical_depth = max(0.0, extinction - 0.001) * mix(12.0, 5.2, low_sun_weight);
    float transmission = exp(-optical_depth / max(0.075, direction.y));
    vec3 tint = is_end ? vec3(0.47, 0.45, 0.84) : mix(vec3(1.0), vec3(1.35, 1.14, 0.84), low_sun_weight);
    vec3 opposite = vec3(0.0);
    if (is_overworld && direction.y < SUN_RADIUS - horizon_cosine(eye_altitude_km())) {
        float horizon = smoothstep(0.58, 1.0, sky_access);
        visibility = mix(vec3(horizon), visibility, smoothstep(0.0, SUN_RADIUS, direction.y));
        vec3 other_beam = sky_probe(dot(world_sun_direction(), direction) > 0.0 ? moon_at_eye : sun_at_eye) / AIR_PI;
        opposite = other_beam * (horizon * fogPhase(-cosine, anisotropy) * exp(-optical_depth / 0.075));
    }
    return atmospheric_beam() * visibility * tint * (phase * transmission) + opposite;
}

void main() {
    ivec2 output_pixel = ivec2(gl_GlobalInvocationID.xy);
    if (!camera_ready() || any(greaterThanEqual(output_pixel, fogCells() * ivec2(8, 6)))) return;
    ivec2 columns = fogCells();
    // Each tile in the 8 x 6 atlas stores one depth slice for every view ray.
    ivec2 tile = output_pixel / columns;
    int slice_index = tile.x + tile.y * 8;
    vec2 uv = (vec2(output_pixel - tile * columns) + 0.5) / vec2(columns);
    vec3 ray = world_view_ray(uv);
    float slice_start = fogRange(float(slice_index)), slice_end = fogRange(float(slice_index + 1));
    float slice_length = slice_end - slice_start;
    vec3 eye_offset = ray * (0.5 * (slice_start + slice_end));
    vec3 sample_position = eye_in_grid() + eye_offset;
    vec3 world_position = cameraPosition.xyz + eye_offset;
    ivec3 cell = ivec3(floor(sample_position));
    uvec2 voxel = load_voxel(cell);
    if (isEyeInWater == 1) {
        vec3 incident = slice_start > 56.0 ? vec3(0.0) : submerged_source(sample_position, ray, voxel, slice_length);
        imageStore(colorimg7, output_pixel, vec4(incident, slice_length));
        return;
    }
    float anisotropy = is_nether ? 0.18 : 0.45;
    MediumLight field = medium_incident_light(sample_position, ray, anisotropy, false);
    if (field.medium_fraction <= 0.0) {
        imageStore(colorimg7, output_pixel, vec4(0.0));
        return;
    }
    float filled_distance = slice_length * field.medium_fraction;
    if (is_nether) {
        vec4 medium = cinderAir(world_position);
        vec3 local = 0.052 * KV_FOG_INDIRECT * field.indirect + 0.13 * KV_FOG_LAMPS * KV_LAMPS * field.lamps;
        float optical_depth = KV_FOG * medium.w * filled_distance;
        imageStore(colorimg7, output_pixel, vec4((medium.rgb + local) * optical_depth, optical_depth));
        return;
    }
    float sky_access = field.sky_access;
    vec4 dust = is_end ? endDust(world_position, ray, slice_length) : vec4(0.0);
    vec4 climate = viewer_climate();
    float dry_air = 0.0;
    float extinction = KV_FOG * (is_end ? dust.a : extinctionAt(world_position, climate, sky_access, dry_air));
    vec3 light_direction = key_light_direction();
    float scatter_cosine = dot(ray, light_direction);
    vec3 transmittance =
        fog_beam_transmittance(field, eye_offset, ray, slice_start, slice_length, light_direction, scatter_cosine);
    vec3 radiance = KV_SHAFTS * fogBeam(light_direction, scatter_cosine, anisotropy, extinction,
                                       sky_access, transmittance);
    radiance = (radiance + KV_FOG_INDIRECT * field.indirect) * haze_tint(climate);
    if (flash_active()) {
        vec3 direction;
        vec3 light = storm_irradiance(eye_offset, sky_access, direction);
        radiance += light * (0.048 + 0.29 * pow(saturate(dot(direction, ray)), 9.0));
    }
    vec3 source = (0.91 * radiance + dust.rgb) * extinction;
#ifdef KV_OVERWORLD
    vec3 lamp_source = lamp_scattering(field.lamps, sample_position, extinction, dry_air);
#else
    vec3 lamp_source = field.lamps * extinction;
#endif
    source += 0.91 * KV_FOG_LAMPS * KV_LAMPS * lamp_source;
    imageStore(colorimg7, output_pixel, vec4(source, extinction) * filled_distance);
}
