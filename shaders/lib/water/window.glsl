#include "/lib/water/dielectric.glsl"

struct WindowPath {
    GlassStack glass;
    vec3 print_light;
    float apparent_distance;
    float air_distance;
    bool on_print;
    int target;
    vec3 endpoint;
    vec3 direction;
    vec3 boundary;
};

WindowPath unobstructed_window(vec3 background, float distance_to_eye) {
    GlassStack clear = GlassStack(vec3(1.0), vec3(0.0), vec3(0.0));
    return WindowPath(clear, vec3(0.0), distance_to_eye, 0.0, false,
                      window_surface, background, vec3(0.0), vec3(0.0));
}

// A parallel plate translates the ray without moving its vanishing
// point. Seed the search with opaque depth and project back onto the
// displaced ray. Only accept a receiver within one pixel of that ray.
bool window_screen_hit(GlassExit leaving, SceneHit opaque, out ScreenHit hit) {
    if (!opaque.found) return false;
    float travel = dot(opaque.position - leaving.position, leaving.direction);
    for (int refinement = 0; refinement < 3; ++refinement) {
        if (travel < 0.0) return false;
        vec3 projected = toScreen(leaving.position + travel * leaving.direction);
        if (projected.z <= 0.0 || any(greaterThanEqual(abs(projected.xy - 0.5), vec2(0.5)))) return false;
        ivec2 pixel = ivec2(projected.xy * renderSize());
        vec2 sample_uv = (vec2(pixel) + 0.5) * pixelSize();
        SceneHit candidate = opaque_hit(sample_uv);
        if (!candidate.found) return false;
        travel = dot(candidate.position - leaving.position, leaving.direction);
        vec3 on_ray = leaving.position + travel * leaving.direction;
        if (travel >= 0.0 && length(candidate.position - on_ray) <= render_pixel_span(length(candidate.position))) {
            if (unpack_surface_id(texelFetch(colortex3, pixel, 0)) == MAT_HAND) return false;
            hit = ScreenHit(sample_uv, on_ray, travel);
            return true;
        }
    }
    return false;
}

WindowPath trace_window(vec3 position, vec3 incoming, vec3 normal, InterfaceLayer layer,
                        vec4 sprite, SceneHit opaque, vec3 background, inout vec4 receiver) {
    WindowPath path = unobstructed_window(background, length(position));
    bool wet = isEyeInWater == 1;
    vec3 front_normal = normal;
    bool parallel = true;
    float print_distance = 0.0;
    float print_transmission = 1.0;
    for (int index = 0; index < max_window_layers; ++index) {
        // Dye affects extinction over distance. Printed details instead
        // cover part of this face and move with it, even on a rear pane.
        float coverage = window_print_coverage(sprite.a);
        if (coverage > 0.0) {
            vec3 illumination = skyIrradiance() * layer.sky + interpolated_lamp_flux(position);
            vec3 print_radiance = (0.31 * coverage) * sprite.rgb * sprite.rgb * illumination;
            path.print_light += path.glass.transmission * print_radiance;
            float clear = window_print_transmission(coverage);
            path.glass.transmission *= clear;
            print_transmission *= clear;
            if (print_transmission < 0.5 && print_distance == 0.0) print_distance = path.apparent_distance;
        }

        GlassExit leaving = leave_window(position, incoming, normal, wet, layer.material, sprite.rgb);
        GlassPlate plate = glass_plate(saturate(-dot(incoming, normal)), wet, leaving);
        parallel = parallel && leaving.opposite_face && dot(front_normal, normal) > 0.9999;
        append_plate(path.glass, plate, index == 0 || parallel);
        path.apparent_distance += leaving.travel / glass_ior;
        if (leaving.medium == KV_WATER) {
            path.target = window_submerged;
            path.endpoint = leaving.position;
            path.direction = leaving.direction;
            break;
        }

        // An opaque depth bounds traversal but may hide another pane,
        // a pool, or a surface occluded from the original viewpoint.
        ScreenHit screen;
        bool visible = window_screen_hit(leaving, opaque, screen);
        float reach = visible ? screen.travel : length(vec3(voxel_extent));
        int query = index + 1 < max_window_layers ? interface_query : transmitted_query;
        OpticalHit hit;
        vec3 through;
        bool found = trace_world_ray(leaving.position, leaving.direction, reach, query, hit, through);
        path.glass.transmission *= through;
        if (!found && !visible) {
            if (opaque.found && dot(incoming, leaving.direction) > 0.999999) {
                float untracked = length(opaque.position - leaving.position);
                path.apparent_distance += untracked;
                path.air_distance += untracked;
            } else {
                receiver = static_receiver;
                path.target = window_sky;
                path.endpoint = leaving.direction;
                path.apparent_distance += 1e4;
            }
            break;
        }

        vec3 receiver_position = found ? hit.point : screen.position;
        float gap = found ? length(receiver_position - leaving.position) : screen.travel;
        path.apparent_distance += gap;
        path.air_distance += gap;
        if (found) {
            int material = cell_material(hit.cell.x);
            if (is_window_glass(material)) {
                position = hit.point;
                incoming = leaving.direction;
                normal = hit.face;
                layer.material = material;
                layer.sky = voxel_sky_access(hit.cell);
                sprite = vec4(hit.base, hit.opacity);
                wet = false;
                continue;
            }
            if (is_water_material(material)) {
                path.target = window_water;
                path.endpoint = hit.point;
                path.direction = leaving.direction;
                path.boundary = hit.face;
                break;
            }
        }

        ReceiverSample surface = screen_receiver(receiver_position, found ? hit.face : vec3(0.0));
        if (found) {
            shade_missing_receiver(surface, hit, leaving.direction, DRY);
        } else if (surface.screen_weight <= 0.0) {
            // A confirmed screen crossing still has its original depth tap.
            ivec2 source_pixel = ivec2(screen.uv * renderSize());
            surface.radiance = texelFetch(colortex0, source_pixel, 0).rgb;
            surface.motion = texelFetch(colortex23, source_pixel, 0);
        }
        path.endpoint = surface.radiance;
        receiver = surface.motion;
        break;
    }
    path.on_print = print_distance > 0.0;
    if (path.on_print) path.apparent_distance = print_distance;
    else if (!parallel) path.apparent_distance = 0.0;
    return path;
}
