#include "/lib/water/dielectric.glsl"

// The first pane comes from rasterization. All others come from voxel hits.
struct WindowPane {
    vec3 position;
    vec3 normal;
    int material;
    float sky;
    vec4 sprite;
};

struct WindowPrint {
    vec3 radiance;
    float transmission;
    float focus_distance;  // first pane at which prints cover half the view
};

struct WindowPath {
    GlassStack glass;
    WindowPrint decoration;
    float apparent_distance;
    float air_distance;
    WindowEndpoint endpoint;
    vec4 receiver;
    vec3 water_direction;
    vec3 water_normal;
};

// Dye attenuates light inside the glass. A print covers the face and
// moves with it, even if the print belongs to a second pane.
void accumulate_print(WindowPane pane, float distance_to_eye, inout WindowPrint decoration,
                      inout vec3 transmission) {
    float coverage = window_print_coverage(pane.sprite.a);
    if (coverage > 0.0) {
        vec3 illumination = diffuse_sky_light() * pane.sky + interpolated_lamp_flux(pane.position);
        vec3 radiance = (0.31 * coverage) * pane.sprite.rgb * pane.sprite.rgb * illumination;
        decoration.radiance += transmission * radiance;
        float clear_fraction = window_print_transmission(coverage);
        transmission *= clear_fraction;
        decoration.transmission *= clear_fraction;
        if (decoration.transmission < 0.5 && decoration.focus_distance == 0.0)
            decoration.focus_distance = distance_to_eye;
    }
}

// A parallel plate translates the ray without moving its vanishing
// point. Seed the search with opaque depth and project back onto the
// displaced ray. Only accept a receiver within one pixel of that ray.
bool window_screen_hit(GlassExit leaving, SceneHit opaque, out ScreenHit hit) {
    if (!opaque.found) return false;
    float travel = dot(opaque.position - leaving.position, leaving.direction);
    for (int refinement = 0; refinement < 3; ++refinement) {
        if (travel < 0.0) return false;
        vec3 projected = project_to_screen(leaving.position + travel * leaving.direction);
        if (projected.z <= 0.0 || any(greaterThanEqual(abs(projected.xy - 0.5), vec2(0.5)))) return false;
        ivec2 pixel = ivec2(projected.xy * render_extent());
        vec2 sample_uv = (vec2(pixel) + 0.5) * render_pixel_uv();
        SceneHit candidate = opaque_hit(sample_uv);
        if (!candidate.found) return false;
        travel = dot(candidate.position - leaving.position, leaving.direction);
        vec3 on_ray = leaving.position + travel * leaving.direction;
        if (travel >= 0.0 && length(candidate.position - on_ray) <= render_pixel_span(length(candidate.position))) {
            vec4 face_meta = texelFetch(colortex3, pixel, 0);
            if (unpack_surface_id(face_meta) == MAT_HAND) return false;
            hit = ScreenHit(sample_uv, on_ray, travel, face_meta);
            return true;
        }
    }
    return false;
}

WindowPath trace_window(WindowPane pane, vec3 incoming, SceneHit opaque, ivec2 pixel) {
    WindowPath path;
    path.glass = GlassStack(vec3(1.0), vec3(0.0), vec3(0.0));
    path.decoration = WindowPrint(vec3(0.0), 1.0, 0.0);
    path.apparent_distance = length(pane.position);
    path.air_distance = 0.0;
    path.endpoint = WindowEndpoint(window_surface, texelFetch(colortex0, pixel, 0).rgb);
    path.receiver = texelFetch(colortex23, pixel, 0);
    path.water_normal = vec3(0.0);
    path.water_direction = vec3(0.0);
    bool entering_from_water = isEyeInWater == 1;
    vec3 front_normal = pane.normal;
    bool parallel = true;
    for (int index = 0; index < max_window_layers; ++index) {
        accumulate_print(pane, path.apparent_distance, path.decoration, path.glass.transmission);
        GlassExit leaving = leave_window(pane.position, incoming, pane.normal, entering_from_water,
                                         pane.material, pane.sprite.rgb);
        GlassPlate plate = glass_plate(saturate(-dot(incoming, pane.normal)), entering_from_water, leaving);
        parallel = parallel && leaving.opposite_face && dot(front_normal, pane.normal) > 0.9999;
        append_plate(path.glass, plate, index == 0 || parallel);
        path.apparent_distance += leaving.travel / glass_ior;
        if (leaving.medium == KV_WATER) {
            path.endpoint = WindowEndpoint(window_submerged, leaving.position);
            path.water_direction = leaving.direction;
            break;
        }

        // A screen crossing bounds the voxel search. A closer pane,
        // a pool or a surface hidden from the camera still wins.
        ScreenHit screen;
        bool screen_hit = window_screen_hit(leaving, opaque, screen);
        float reach = screen_hit ? screen.travel : length(vec3(voxel_extent));
        int query = index + 1 < max_window_layers ? interface_query : transmitted_query;
        OpticalHit hit;
        vec3 gap_transmission;
        bool world_hit = trace_world_ray(leaving.position, leaving.direction, reach, query, hit,
                                         gap_transmission);
        path.glass.transmission *= gap_transmission;
        if (!world_hit && !screen_hit) {
            if (opaque.found && dot(incoming, leaving.direction) > 0.999999) {
                float untracked = length(opaque.position - leaving.position);
                path.apparent_distance += untracked;
                path.air_distance += untracked;
            } else {
                path.endpoint = WindowEndpoint(window_sky, leaving.direction);
                path.receiver = static_receiver;
                path.apparent_distance += sky_path_length;
            }
            break;
        }

        vec3 receiver_position = world_hit ? hit.point : screen.position;
        float gap = world_hit ? length(receiver_position - leaving.position) : screen.travel;
        path.apparent_distance += gap;
        path.air_distance += gap;
        if (world_hit) {
            int material = cell_material(hit.cell.x);
            if (is_window_glass(material)) {
                pane = WindowPane(hit.point, hit.face, material, voxel_sky_access(hit.cell), vec4(hit.base, hit.opacity));
                incoming = leaving.direction;
                entering_from_water = false;
                continue;
            }
            if (is_water_material(material)) {
                path.endpoint = WindowEndpoint(window_water, hit.point);
                path.water_direction = leaving.direction;
                path.water_normal = hit.face;
                break;
            }
        }

        ReceiverSample surface = screen_receiver(receiver_position, world_hit ? hit.face : vec3(0.0));
        if (world_hit) {
            shade_missing_receiver(surface, hit, leaving.direction, DRY);
        } else if (surface.screen_weight <= 0.0) {
            // A confirmed screen crossing still has its original depth tap.
            ivec2 source_pixel = ivec2(screen.uv * render_extent());
            surface.radiance = texelFetch(colortex0, source_pixel, 0).rgb;
            surface.motion = texelFetch(colortex23, source_pixel, 0);
        }
        path.endpoint = WindowEndpoint(window_surface, surface.radiance);
        path.receiver = surface.motion;
        break;
    }
    // Nonparallel plates have no single virtual depth. A print still
    // follows the pane carrying it, even on these paths.
    float background_distance = parallel ? path.apparent_distance : 0.0;
    path.apparent_distance = path.decoration.focus_distance > 0.0 ? path.decoration.focus_distance
                                                                  : background_distance;
    return path;
}
