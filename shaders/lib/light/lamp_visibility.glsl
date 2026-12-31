#include "/lib/light/lamp_geometry.glsl"
#include "/lib/light/lamp_cache.glsl"
#include "/lib/world/scene.glsl"

// A common pixel phase would move every partly occluded lamp in lockstep.
// Anchor each aperture pattern to its emitter, including across grid scrolls.
vec2 aperture_phase(ivec3 cell) {
    uint slot = uint(world_slot_index(cell));
    uvec2 scrambled = (slot + 1u) * uvec2(0x9e3779b9u, 0x85ebca6bu);
    scrambled ^= scrambled >> 16u;
    return (vec2(scrambled >> 9u) + 0.5) * (1.0 / 8388608.0);
}

const int LAMP_SAMPLES = 13;

// A box can present up to three faces to the receiver. Choose a face by
// projected area, then sample its interior. The visible domain no longer
// rotates by 90 degrees when the dominant component of the ray changes.
vec3 visible_faces(vec3 to_light) {
    vec3 projected = max(abs(to_light) - 0.5, vec3(0.0));
    return projected / max(1e-8, dot(projected, vec3(1.0)));
}

vec3 face_delta(vec3 to_light, int axis) {
    to_light[axis] -= sign(to_light[axis]) * 0.5;
    return to_light;
}

#include "/lib/light/area_visibility.glsl"

// Alpha cutouts need finite ray segments. Distribute the budget by
// projected area without changing the phase when the camera moves.
vec3 sampled_aperture(vec3 receiver, Aperture light, ivec3 cell, bool planar, float samples, float clear_fraction) {
    vec2 shift = aperture_phase(cell);
    vec3 phase = vec3(shift, fract(shift.x + shift.y));
    vec3 sum = vec3(0.0);
    for (int index = 0; index < int(ceil(samples)); ++index) {
        float weight = min(1.0, samples - float(index));
        vec3 ray = light.center;
        if (planar) {
            vec2 point = vec2((float(index) + shift.x * weight) / samples,
                              fract(shift.y + float(index) * 0.61803399));
            ray[(light.axis + 1) % 3] += light.radius * (2.0 * point.x - 1.0);
            ray[(light.axis + 2) % 3] += light.radius * (2.0 * point.y - 1.0);
        } else {
            vec3 lattice = fract(phase + float(index) * (vec3(3.0, 9.0, 2.0) / float(LAMP_SAMPLES)));
            ray += light.radius * (2.0 * lattice - 1.0);
        }
        bool through_water;
        sum += weight * lamp_segment_transmission(receiver, ray, cell, clear_fraction, through_water);
    }
    return sum / samples;
}

vec3 lamp_visibility(vec3 receiver, vec3 to_light, ivec3 cell, LampGeometry shape, float budget) {
    bool cube = shape.axis == cube_aperture;
    // A compact source has a single projected aperture. Choose the
    // largest component to keep the perspective divide well conditioned.
    vec3 span = abs(to_light);
    int dominant = span.x >= max(span.y, span.z) ? 0 : span.y >= span.z ? 1 : 2;
    if (shape.axis >= 0) dominant = shape.axis;
    vec3 faces = cube ? visible_faces(to_light) : vec3(1.0);
    vec3 total = vec3(0.0);
    for (int axis = cube ? 0 : dominant; axis < (cube ? 3 : dominant + 1); ++axis) {
        if (faces[axis] <= 0.0) continue;
        vec3 to_face = to_light;
        // A ray to a cube stops at its near face. The entire layer
        // behind that plane has zero length in this visibility integral.
        ivec3 last_cell = cell;
        if (cube) {
            last_cell[axis] -= int(sign(to_light[axis]));
            if (kind_at(last_cell) == KV_SOLID) continue;
            to_face = face_delta(to_light, axis);
        }

        Aperture light = Aperture(to_face, axis, shape.radius);
        FaceVisibility face = FaceVisibility(vec4(0.0), vec4(0.0), mat4x3(0.0), uvec4(0u));
        // A cutout may overlap just one face. The other faces still have
        // independent visibility, including their own glass transmission.
        vec3 transmitted;
        float clear_fraction;
        if (!project_beam(face, receiver, light, cell, last_cell, clear_fraction)) {
            // A bulb's samples span a volume beyond its projected disk.
            bool planar = shape.axis != bulb_aperture;
            transmitted = sampled_aperture(receiver, light, cell, planar, max(1.0, budget * faces[axis]),
                                           planar ? clear_fraction : 0.0);
        } else {
            transmitted = integrated_transmission(face);
        }
        total += faces[axis] * transmitted;
    }
    return total;
}
