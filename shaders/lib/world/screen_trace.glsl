#include "/lib/core/gbuffer.glsl"
uniform sampler2D colortex3;

// Compare near depth directly in clip space. Distant geometry has its own projection.
bool screenBehind(vec3 ray_position, vec3 projected_point, float depth) {
    if (depth < 1.0) return projected_point.z > depth;
#ifdef VOXY
    depth = textureLod(vxDepthTexOpaque, projected_point.xy, 0.0).r;
    if (depth > 0.0 && depth < 1.0) {
        vec3 surface = distant_position(projected_point.xy, depth);
        return dot(ray_position - surface, ray_position) > 0.0;
    }
#endif
    return false;
}

float screen_edge_support(vec2 screen_uv) {
    vec2 edge_pixels = min(screen_uv, 1.0 - screen_uv) / pixelSize();
    return smoothstep(0.0, 2.0, min(edge_pixels.x, edge_pixels.y));
}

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

// Project a prospective step once. A step outside the active viewport
// terminates the walk and never addresses a texel.
bool projected_depth(vec4 clip, vec3 bias, vec2 render_size, out vec3 point, out float depth) {
    point = clip.xyz * (0.5 / clip.w) + bias;
    if (clip.w <= 0.0 || any(greaterThanEqual(abs(point.xy - 0.5), vec2(0.5)))) return false;
    depth = texelFetch(depthtex1, ivec2(point.xy * render_size), 0).r;
    return true;
}

// The only input to secondary rays is opaque, unattenuated radiance.
// Validate depth against a ray segment rather than sampling a displaced UV.
// Keep the ray homogeneous during the walk. The scene depth is already
// projected. Reconstruct one world position at the accepted pixel only.
float screenRay(vec3 ray_origin, vec3 ray_direction, float reach, ScreenTraceBudget budget, bool through_water,
                out ScreenHit hit) {
    hit = ScreenHit(vec2(0.0), vec3(0.0), 0.0);
    vec4 clip_origin = gbufferProjection * (gbufferModelView * vec4(ray_origin, 1.0));
    vec4 clip_direction = gbufferProjection * (gbufferModelView * vec4(ray_direction, 0.0));
    vec3 bias = vec3(0.5 + currentJitter(), 0.5);
    vec2 render_size = renderSize();
    float ray_distance = 0.045;
    float stride = max(0.078, length(ray_origin) * 1.9 / render_size.y);
    float previous_distance = ray_distance;
    ray_distance = min(ray_distance + stride, reach);
    vec3 projected_point;
    float depth;
    if (!projected_depth(clip_origin + ray_distance * clip_direction, bias, render_size, projected_point, depth))
        return 0.0;

    // Project the next step while waiting for the current depth. Only the
    // first crossing can supply a bracket, even if the next step left the view.
    for (int step_index = 1; ; step_index++) {
        float next_stride = stride * (1.0 + 5.6 / float(budget.steps));
        float next_distance = min(ray_distance + next_stride, reach);
        vec3 next_point;
        float next_depth;
        bool next_valid = projected_depth(clip_origin + next_distance * clip_direction, bias, render_size,
                                          next_point, next_depth);
        if (screenBehind(ray_origin + ray_direction * ray_distance, projected_point, depth)) break;
        if (!next_valid || ray_distance >= reach || step_index >= budget.steps) return 0.0;
        previous_distance = ray_distance;
        ray_distance = next_distance;
        stride = next_stride;
        projected_point = next_point;
        depth = next_depth;
    }

    SceneHit candidate = opaque_hit(projected_point.xy);
    if (!candidate.found) return 0.0;
    vec3 ray_position = ray_origin + ray_direction * ray_distance;
    if (length(ray_position) - length(candidate.position)
        >= max(0.18, 0.028 * length(ray_position) + stride))
        return 0.0;
    for (int refinement = 0; refinement < budget.refinements; refinement++) {
        float mid_distance = (previous_distance + ray_distance) * 0.5;
        vec4 refined_clip = clip_origin + mid_distance * clip_direction;
        vec3 mid_projection = refined_clip.xyz * (0.5 / refined_clip.w) + bias;
        // Only the final hit decides validity. Keep intermediate
        // depth fetches inside the active viewport during refinement.
        mid_projection.xy = clamp(mid_projection.xy, 0.5 / render_size, 1.0 - 0.5 / render_size);
        float mid_depth = texelFetch(depthtex1, ivec2(mid_projection.xy * render_size), 0).r;
        if (screenBehind(ray_origin + mid_distance * ray_direction, mid_projection, mid_depth))
            ray_distance = mid_distance;
        else
            previous_distance = mid_distance;
    }
    vec4 refined_clip = clip_origin + ray_distance * clip_direction;
    vec2 hit_uv =
        (floor((refined_clip.xy * (0.5 / refined_clip.w) + bias.xy) * render_size) + 0.5) / render_size;
    if (any(greaterThanEqual(abs(hit_uv - 0.5), vec2(0.5)))) return 0.0;
    SceneHit refined = opaque_hit(hit_uv);
    if (!refined.found) return 0.0;
    vec3 surface_position = refined.position;
    float travel = dot(surface_position - ray_origin, ray_direction);
    if (travel < 0.03 || travel > reach) return 0.0;
    hit = ScreenHit(hit_uv, surface_position, travel);
    if (through_water) {
        float error = length(surface_position - (ray_origin + travel * ray_direction));
        float tolerance = max(0.035, 1.25 * render_pixel_span(length(surface_position)));
        return screen_edge_support(hit_uv) * (1.0 - smoothstep(0.65 * tolerance, 1.25 * tolerance, error))
               * (1.0 - smoothstep(0.8 * reach, reach, travel));
    }
    // A front depth can be the back of an overhanging ledge
    // when seen in a reflection. Keep two-sided cutouts.
    vec4 face = texelFetch(colortex3, ivec2(hit_uv * render_size), 0);
    int material_id = unpackSurfaceId(face);
    if (material_id == MAT_HAND) return 0.0;
    if (material_id != MAT_NONE && material_id != MAT_ENTITY && !isFoliage(material_id)
        && dot(octDecode(face.xy), ray_direction) >= 0.0)
        return 0.0;
    vec3 refined_position = ray_origin + ray_direction * ray_distance;
    float tolerance = 0.095 + 0.013 * length(refined_position);
    vec2 edge = min(hit_uv, 1.0 - hit_uv);
    return smoothstep(0.0, 0.07, min(edge.x, edge.y))
           * (1.0 - smoothstep(tolerance, 2.0 * tolerance, length(surface_position - refined_position)));
}
