#include "/lib/core/scene_depth.glsl"
#include "/lib/core/gbuffer.glsl"
uniform sampler2D colortex3;

// Diffuse and glossy rays validate the same opaque depth, including Voxy.
// A diffuse sample covers a larger solid angle and needs less subpixel refinement.
struct ScreenTraceBudget {
    int steps;
    int refinements;
};
const ScreenTraceBudget glossy_trace = ScreenTraceBudget(KV_SSR_STEPS, 5);
const ScreenTraceBudget diffuse_trace = ScreenTraceBudget(9, 2);

struct ScreenHit {
    vec2 uv;
    vec3 position;
    float travel;
};

float screen_edge_support(vec2 screen_uv) {
    vec2 edge_pixels = min(screen_uv, 1.0 - screen_uv) / pixelSize();
    return smoothstep(0.0, 2.0, min(edge_pixels.x, edge_pixels.y));
}

// Keep distance in blocks along the same ray in both coordinate systems.
// The homogeneous direction includes the change in w per block.
struct ProjectedRay {
    vec3 origin;
    vec3 direction;
    vec4 clip_origin;
    vec4 clip_direction;
    vec3 viewport_bias;
    vec2 render_size;
};

struct DepthStep {
    vec3 projected;   // Logical UV and hardware depth at this point on the ray.
    float near_depth; // Opaque scene depth fetched at that UV.
};

bool read_depth_step(ProjectedRay ray, float travel, out DepthStep step_depth) {
    vec4 clip = ray.clip_origin + travel * ray.clip_direction;
    vec3 projected = clip.xyz * (0.5 / clip.w) + ray.viewport_bias;
    if (clip.w <= 0.0 || any(greaterThanEqual(abs(projected.xy - 0.5), vec2(0.5)))) return false;
    ivec2 pixel = ivec2(projected.xy * ray.render_size);
    step_depth = DepthStep(projected, texelFetch(depthtex1, pixel, 0).r);
    return true;
}

// Only near geometry shares the ray's projection. For Voxy, compare
// camera-relative positions along the line of sight through the pixel.
bool behind_opaque_surface(vec3 ray_position, DepthStep step_depth) {
    if (step_depth.near_depth < 1.0) return step_depth.projected.z > step_depth.near_depth;
#ifdef VOXY
    vec2 screen_uv = step_depth.projected.xy;
    float distant_depth = textureLod(vxDepthTexOpaque, screen_uv, 0.0).r;
    if (distant_depth > 0.0 && distant_depth < 1.0) {
        vec3 surface = distant_position(screen_uv, distant_depth);
        return dot(ray_position - surface, ray_position) > 0.0;
    }
#endif
    return false;
}

// The first crossing owns the interval. If its depth jumps too far across
// a silhouette, fall back to world geometry instead of accepting a later hit.
bool first_screen_crossing(ProjectedRay ray, float reach, int step_count,
                           out float interval_start, out float interval_end) {
    float stride = max(0.078, length(ray.origin) * 1.9 / ray.render_size.y);
    interval_start = 0.045;
    interval_end = min(interval_start + stride, reach);
    DepthStep current_depth;
    if (!read_depth_step(ray, interval_end, current_depth)) return false;

    for (int step_index = 1; ; step_index++) {
        // Issue the next fetch before consuming the current depth. A valid
        // crossing at the last visible step survives an off-screen lookahead.
        float next_stride = stride * (1.0 + 5.6 / float(step_count));
        float next_distance = min(interval_end + next_stride, reach);
        DepthStep next_depth;
        bool next_in_view = read_depth_step(ray, next_distance, next_depth);
        if (behind_opaque_surface(ray.origin + ray.direction * interval_end, current_depth)) break;
        if (!next_in_view || interval_end >= reach || step_index >= step_count) return false;
        interval_start = interval_end;
        interval_end = next_distance;
        stride = next_stride;
        current_depth = next_depth;
    }

    SceneHit candidate = opaque_hit(current_depth.projected.xy);
    if (!candidate.found) return false;
    vec3 ray_position = ray.origin + ray.direction * interval_end;
    float depth_gap = length(ray_position) - length(candidate.position);
    float max_gap = max(0.18, 0.028 * length(ray_position) + stride);
    if (depth_gap >= max_gap) return false;
    return true;
}

float refine_screen_crossing(ProjectedRay ray, float interval_start, float interval_end, int refinements) {
    for (int refinement = 0; refinement < refinements; refinement++) {
        float midpoint = (interval_start + interval_end) * 0.5;
        vec4 clip = ray.clip_origin + midpoint * ray.clip_direction;
        vec3 projected = clip.xyz * (0.5 / clip.w) + ray.viewport_bias;
        // Only intermediate fetches clamp to the viewport. The final
        // pixel must stand on its own or yield to the world-space path.
        projected.xy = clamp(projected.xy, 0.5 / ray.render_size, 1.0 - 0.5 / ray.render_size);
        ivec2 pixel = ivec2(projected.xy * ray.render_size);
        DepthStep depth = DepthStep(projected, texelFetch(depthtex1, pixel, 0).r);
        if (behind_opaque_surface(ray.origin + midpoint * ray.direction, depth))
            interval_end = midpoint;
        else
            interval_start = midpoint;
    }
    return interval_end;
}

// Return the confidence used to blend the screen and world paths. The
// caller samples unattenuated radiance only after the hit passes validation.
float trace_screen_ray(vec3 ray_origin, vec3 ray_direction, float reach, ScreenTraceBudget budget,
                       bool through_water, out ScreenHit hit) {
    hit = ScreenHit(vec2(0.0), vec3(0.0), 0.0);
    vec4 clip_origin = gbufferProjection * (gbufferModelView * vec4(ray_origin, 1.0));
    vec4 clip_direction = gbufferProjection * (gbufferModelView * vec4(ray_direction, 0.0));
    vec3 viewport_bias = vec3(0.5 + current_jitter_uv(), 0.5);
    vec2 render_size = renderSize();
    ProjectedRay ray =
        ProjectedRay(ray_origin, ray_direction, clip_origin, clip_direction, viewport_bias, render_size);
    float interval_start, interval_end;
    if (!first_screen_crossing(ray, reach, budget.steps, interval_start, interval_end)) return 0.0;
    float crossing_distance = refine_screen_crossing(ray, interval_start, interval_end, budget.refinements);

    // Snapping to a pixel moves the reconstructed point off the ray.
    // Use its projected travel for absorption, retaining the crossing for validation.
    vec4 hit_clip = clip_origin + crossing_distance * clip_direction;
    vec2 hit_pixel = floor((hit_clip.xy * (0.5 / hit_clip.w) + viewport_bias.xy) * render_size);
    vec2 hit_uv = (hit_pixel + 0.5) / render_size;
    if (any(greaterThanEqual(abs(hit_uv - 0.5), vec2(0.5)))) return 0.0;
    SceneHit surface = opaque_hit(hit_uv);
    if (!surface.found) return 0.0;
    float travel = dot(surface.position - ray_origin, ray_direction);
    if (travel < 0.03 || travel > reach) return 0.0;
    hit = ScreenHit(hit_uv, surface.position, travel);

    if (through_water) {
        float lateral_error = length(surface.position - (ray_origin + travel * ray_direction));
        float tolerance = max(0.035, 1.25 * render_pixel_span(length(surface.position)));
        return screen_edge_support(hit_uv) * (1.0 - smoothstep(0.65 * tolerance, 1.25 * tolerance, lateral_error))
               * (1.0 - smoothstep(0.8 * reach, reach, travel));
    }

    // A front depth can be the back of an overhanging ledge
    // when seen in a reflection. Keep two-sided cutouts.
    vec4 face = texelFetch(colortex3, ivec2(hit_uv * render_size), 0);
    int material_id = unpack_surface_id(face);
    if (material_id == MAT_HAND) return 0.0;
    if (material_id != MAT_NONE && material_id != MAT_ENTITY && !is_foliage(material_id)
        && dot(octDecode(face.xy), ray_direction) >= 0.0)
        return 0.0;
    vec3 crossing = ray_origin + ray_direction * crossing_distance;
    float tolerance = 0.095 + 0.013 * length(crossing);
    vec2 edge = min(hit_uv, 1.0 - hit_uv);
    return smoothstep(0.0, 0.07, min(edge.x, edge.y))
           * (1.0 - smoothstep(tolerance, 2.0 * tolerance, length(surface.position - crossing)));
}
