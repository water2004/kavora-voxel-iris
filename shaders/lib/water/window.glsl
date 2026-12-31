#include "/lib/water/dielectric.glsl"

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
    float front_distance = length(position);
    WindowPath path = unobstructed_window(background, front_distance);
    bool wet = isEyeInWater == 1;
    vec3 front_normal = normal;
    bool parallel = true;
    vec3 rear_reflection = vec3(0.0);
    float print_distance = 0.0;
    float remaining = 1.0;
    for (int index = 0; index < max_window_layers; ++index) {
        // Dye affects extinction over distance. Printed details instead
        // cover part of this face and move with it, even on a rear pane.
        float coverage = window_print_coverage(sprite.a);
        if (coverage > 0.0) {
            vec3 illumination = skyIrradiance() * layer.sky + interpolated_lamp_flux(position);
            path.print_light += path.transmission * (0.31 * coverage) * sprite.rgb * sprite.rgb * illumination;
            float clear = window_print_transmission(coverage);
            path.transmission *= clear;
            remaining *= clear;
            if (remaining < 0.5 && print_distance == 0.0) print_distance = path.apparent_distance;
        }

        GlassExit leaving = leave_window(position, incoming, normal, wet, layer.material, sprite.rgb);
        GlassPlate plate = glass_plate(saturate(-dot(incoming, normal)), wet, leaving);
        // Sum specular returns between parallel plates. They have the
        // same direction, so the stack needs only one reflected query.
        parallel = parallel && leaving.opposite_face && dot(front_normal, normal) > 0.9999;
        if (index == 0 || parallel) {
            vec3 series = 1.0 / max(vec3(1e-7), 1.0 - rear_reflection * plate.reflection);
            path.reflection += path.transmission * path.transmission * plate.reflection * series;
            rear_reflection = plate.reflection + plate.transmission * plate.transmission * rear_reflection * series;
            path.transmission *= series;
        }
        path.transmission *= plate.transmission;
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
        path.transmission *= through;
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

        // Both kinds of hit use the same footprint. Only a voxel hit
        // knows the receiver plane and can shade missing samples.
        vec3 receiver_face = found ? hit.face : vec3(0.0);
        // Motion follows the same taps that supplied transmitted light.
        // The opaque pixel directly behind the pane can be a different object.
        vec4 sampled = screen_hit_radiance(receiver_position, receiver_face, colortex0, receiver);
        path.endpoint = sampled.rgb;
        if (found && sampled.a < 0.999) {
            Shading world = shade_hit(hit, leaving.direction, DRY, transmitted_view);
            path.endpoint = mix(world.camera, sampled.rgb, sampled.a);
            vec4 world_receiver = receiver_motion(cell_material(hit.cell.x), vec2(0.0), world.light_change);
            receiver = combine_receivers(world_receiver, receiver, sampled.a);
        } else if (!found && sampled.a <= 0.0) {
            ivec2 source_pixel = ivec2(screen.uv * renderSize());
            path.endpoint = texelFetch(colortex0, source_pixel, 0).rgb;
            receiver = texelFetch(colortex23, source_pixel, 0);
        }
        break;
    }
    path.on_print = print_distance > 0.0;
    if (path.on_print) path.apparent_distance = print_distance;
    else if (!parallel) path.apparent_distance = 0.0;
    return path;
}
