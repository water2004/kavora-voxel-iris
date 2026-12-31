// The window is traversed in voxel coordinates. Only the entry from
// rasterization is reconstructed from depth. Subsequent crossings land
// exactly on a model plane, including the inner edges of connected panes.
const float glass_ior = 1.5;
const int max_glass_crossings = 32;
const int max_window_layers = 4;

struct GlassExit {
    vec3 position;       // camera relative
    vec3 direction;
    vec3 tint;
    float travel;        // length inside the dielectric, in blocks
    uint medium;
    float exit_cosine;
    bool opposite_face;
};

struct GlassPlate {
    vec3 reflection;
    vec3 transmission;
};

// Exact unpolarized reflectance, with the cosine in the outside medium.
float glass_fresnel(float cosine, bool wet) {
    float index_ratio = wet ? glass_ior * WATER_ETA : glass_ior;
    float inside = sqrt(1.0 - (1.0 - cosine * cosine) / (index_ratio * index_ratio));
    vec2 incident = vec2(cosine, index_ratio * cosine);
    vec2 transmitted = vec2(index_ratio * inside, inside);
    vec2 amplitude = (incident - transmitted) / (incident + transmitted);
    return 0.5 * dot(amplitude, amplitude);
}

// Sum the attenuated round trips between the two faces. Glass directly
// against a wall has no rear glass-air interface.
GlassPlate glass_plate(float cosine, bool wet, GlassExit leaving) {
    float front = glass_fresnel(cosine, wet);
    float rear = leaving.medium == KV_SOLID ? 0.0 : glass_fresnel(leaving.exit_cosine, leaving.medium == KV_WATER);
    vec3 first_pass = (1.0 - front) * leaving.tint;
    vec3 series = first_pass / max(vec3(1e-7), 1.0 - front * rear * leaving.tint * leaving.tint);
    return GlassPlate(front + rear * first_pass * series, (1.0 - rear) * series);
}

// A parallel stack sends every specular return in the same direction.
// Sum those round trips here so the reflection pass only traces one ray.
struct GlassStack {
    vec3 transmission;
    vec3 reflection;
    vec3 rear_reflection;
};

void append_plate(inout GlassStack stack, GlassPlate plate, bool shares_reflection) {
    if (shares_reflection) {
        vec3 series = 1.0 / max(vec3(1e-7), 1.0 - stack.rear_reflection * plate.reflection);
        stack.reflection += stack.transmission * stack.transmission * plate.reflection * series;
        stack.rear_reflection = plate.reflection
                              + plate.transmission * plate.transmission * stack.rear_reflection * series;
        stack.transmission *= series;
    }
    stack.transmission *= plate.transmission;
}

vec3 glass_absorption(int material, vec3 pigment) {
    return -log(glass_unit_transmission(material, pigment));
}

// Raster normals are octahedrally encoded. A decoded zero can be off
// by one UNORM step. Never snap either tangent coordinate to a texel.
vec3 snap_window_plane(vec3 point, vec3 normal) {
    int axis = dominant_face_axis(normal);
    point[axis] = round(point[axis] * 16.0) / 16.0;
    return point;
}

GlassExit leave_window(vec3 position, vec3 incoming, vec3 normal, bool wet, int material, vec3 pigment) {
    float exterior_index = wet ? 1.0 / WATER_ETA : 1.0;
    vec3 inside = refract(incoming, normal, exterior_index / glass_ior);
    vec3 entry = snap_window_plane(camera_to_grid(position), normal);
    vec3 point = entry;
    vec3 direction = inside;
    vec3 outward = -normal;
    vec3 optical_depth = vec3(0.0);
    float travel = 0.0;
    bool unbounced = true;

    for (int crossing = 0; crossing < max_glass_crossings; ++crossing) {
        // Select the cell ahead of the ray, even for a negative step
        // from an integer plane. Do not add an epsilon to the path.
        vec3 cell = mix(floor(point), ceil(point) - 1.0, lessThan(direction, vec3(0.0)));
        uint record = geometry_at(ivec3(cell));
        uint kind = geometry_kind(record);
        if (kind == KV_GLASS && is_window_glass(cell_material(record))) {
            uint model = texelFetch(voxelBounds, ivec3(cell), 0).r;
            WindowSpan span = window_span(model, point - cell, grid_inverse(direction));
            if (span.entry <= 0.0 && span.exit_at > 0.0) {
                optical_depth += span.exit_at * glass_absorption(cell_material(record), cell_color(record));
                travel += span.exit_at;
                outward = span.exit_normal;
                point = snap_window_plane(point + span.exit_at * direction, outward);
                continue;
            }
        }
        if (travel <= 0.0) break;
        bool opposite_face = unbounced && dot(normal, outward) < -0.9999;
        bool touching = kind == KV_SOLID;
        if (kind == KV_PARTIAL) {
            vec3 contact_normal;
            uvec2 voxel = load_voxel(ivec3(cell));
            touching = voxel_shape_hit(ivec3(cell), voxel, point - cell, grid_inverse(direction),
                                       0.0, 0.0001, contact_normal);
        }
        if (touching)
            return GlassExit(point - eye_in_grid(), direction, exp(-optical_depth), travel, KV_SOLID, 1.0,
                             opposite_face);
        bool flooded = kind == KV_WATER && point.y - cell.y < water_surface_height(ivec3(cell));
        vec3 outside = refract(direction, -outward, flooded ? glass_ior * WATER_ETA : glass_ior);
        if (dot(outside, outside) > 0.5) {
            if (opposite_face && wet == flooded) outside = incoming;
            else outside = normalize(outside);
            return GlassExit(point - eye_in_grid(), outside, exp(-optical_depth), travel,
                             flooded ? KV_WATER : KV_AIR, saturate(dot(outside, outward)), opposite_face);
        }
        // A ray striking a side wall above the critical angle remains inside.
        direction = reflect(direction, outward);
        unbounced = false;
    }

    // Out of capture range only the raster face is known. Its offset
    // from block center gives the thickness of a symmetric plate.
    int axis = dominant_face_axis(normal);
    float center_offset = abs(fract(entry[axis]) - 0.5);
    float thickness = center_offset > 0.0 ? 2.0 * center_offset : 1.0;
    travel = thickness / max(1e-5, -dot(normal, inside));
    vec3 outside = wet ? refract(inside, normal, glass_ior) : incoming;
    if (dot(outside, outside) < 0.5) outside = reflect(incoming, normal);
    return GlassExit(position + travel * inside, outside, exp(-travel * glass_absorption(material, pigment)),
                     travel, KV_AIR, saturate(-dot(outside, normal)), !wet);
}
