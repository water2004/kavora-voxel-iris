#include "/lib/light/daylight.glsl"
#include "/lib/sky/weather.glsl"
#include "/lib/light/water_sun.glsl"

vec3 probe_sunlight(vec3 center, uvec2 voxel, uint kind) {
    vec3 direction = keyDir();
    if (kind == KV_WATER) {
        WaterExit path;
        return waterSunlight(center, direction, refractedSun(direction), path);
    }
    if (kind == KV_SOLID) return vec3(0.0);
    vec3 eye_offset = center - eyePoint();
    vec3 transmission = solar_visibility(eye_offset, direction, skyAccess(voxel));
    if (direction.y > 0.04 && peak(transmission) > 0.01) transmission *= cloudShadow(eye_offset);
    return transmission;
}

void main() {
    if (gl_GlobalInvocationID == uvec3(0)) {
        int frame_slot = frameCounter & 1;
        light_viewport[frame_slot] = camera_ready() ? vec4(currentJitter(), renderSize()) : vec4(0.0);
        for (int hand = 0; hand < 2; hand++) {
            int slot = 2 * frame_slot + hand;
            hand_sources[slot] = held_source(hand);
            hand_offsets[slot] = vec4(held_offset(hand), 0.0);
        }
    }
    ivec3 probe_cell = probe_coordinates(gl_GlobalInvocationID.xy);
    ivec3 cell = gridBase() + probe_cell;
    vec3 center = vec3(cell) + 0.5;
    uvec2 voxel = worldLoad(cell);
    uint kind = worldKind(voxel);
    vec3 transmission = probe_sunlight(center, voxel, kind);
    uvec2 entry = stationary_lamp_field(cell);
    if (kind != KV_UNKNOWN && kind != KV_SOLID && has_moving_lights()) {
        // Probes store mean incident energy and its directional first moment.
        // Preserve the stationary field and add each hand once, before packing.
        vec3 stationary = energy(entry.y);
        vec3 held_energy = vec3(0.0);
        vec3 held_moment = vec3(0.0);
        for (int hand = 0; hand < 2; hand++) {
            HeldLight light;
            if (!held_light_at(hand, center, light)) continue;
            vec3 incoming = light.radiance * lampSegment(center, light.to_light, ivec3(-1));
            held_energy += incoming * 0.25;
            held_moment += light.direction * (luminance(incoming) * 0.25);
        }
        entry = packDirect(transmission, stationary + held_energy,
                           held_moment + lampMoment(entry) * luminance(stationary));
    } else {
        // The high byte carries the existing lamp moment.
        entry.x = (entry.x & 0xff000000u) | packUnorm4x8(vec4(transmission, 0.0));
    }
    probeData[directBase + gridIndex(probe_cell)] = entry;
}
