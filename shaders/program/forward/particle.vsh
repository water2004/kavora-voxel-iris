#include "/program/forward/common_vertex.glsl"
#include "/program/forward/common_light.glsl"
#include "/lib/light/water_exit.glsl"

#include "/lib/iris/lightmap.glsl"

// Particles are blended over a background that already includes water fog.
// Attenuates their light and coverage along the underwater path so distant particles do not erase water fog.
vec4 apply_underwater_particle_transport(vec3 pos_relative_to_camera, vec3 incident_light) {
    bool eye_is_in_water = isEyeInWater == 1;
    if (!eye_is_in_water && pos_relative_to_camera.y >= 0.0) return vec4(incident_light, 1.0);

    float dist_to_particle = max(0.0001, length(pos_relative_to_camera));
    // Trace from the wet side to the first air/water interface.
    vec3 origin = eye_is_in_water ? eye_in_grid() : camera_to_grid(pos_relative_to_camera);
    vec3 direction = (eye_is_in_water ? 1.0 : -1.0) * pos_relative_to_camera / dist_to_particle;
    WaterExit path = trace_water_exit(origin, direction, dist_to_particle);
    float water_crossing = path.distance;
    if (!eye_is_in_water && water_crossing < 0.0) return vec4(incident_light, 1.0);

    float submerged_path = water_crossing < 0.0 ? dist_to_particle : min(water_crossing, dist_to_particle);
    bool particle_is_submerged = !eye_is_in_water || water_crossing < 0.0;
    vec3 transmittance = exp(-path.extinction * submerged_path);

    float opacity = 1.0;
    if (particle_is_submerged) {
        // Match the near fade of suspended underwater particles while keeping splash transitions smooth.
        opacity = mix(1.0, smoothstep(0.28, 0.92, dist_to_particle) * 0.25, smoothstep(0.0, 0.28, submerged_path));
    }
    float coverage = peak(transmittance);
    return vec4(incident_light * transmittance / max(coverage, 0.0001), coverage * opacity);
}

#ifdef IRIS_PARTICLE_PROPERTIES_SUPPORT
in vec2 mc_Entity;
#endif

void main() {
    vec4 camera_space_pos = init_forward_vertex();
#ifdef IRIS_PARTICLE_PROPERTIES_SUPPORT
    // Some game versions spawn rain particles even with weather particles off.
    if (is_overworld && mc_Entity.x == 1.0 && rainStrength > 0.0) {
        gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
        return;
    }
#endif
    vec2 block_and_sky_light = vertex_light_levels();
    vec3 pos_relative_to_camera = (gbufferModelViewInverse * camera_space_pos).xyz;

    vec3 light = compute_forward_light(pos_relative_to_camera, block_and_sky_light, vec3(0.0, 1.0, 0.0), 0.28);
    if (block_and_sky_light.x >= 1.0) light = max(light, vec3(1.0));
    vertex_illumination = apply_underwater_particle_transport(pos_relative_to_camera, light);
}
