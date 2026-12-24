#include "/lib/core/gbuffer.glsl"
uniform sampler2D colortex3;

// Compare near depth directly in clip space. Distant geometry has its own projection.
bool screenBehind(vec3 ray_position, vec3 projected_point, ivec2 pixel) {
    float depth = texelFetch(depthtex1, pixel, 0).r;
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

// Diffuse, glossy and sun rays validate the same opaque depth, including Voxy.
// A diffuse sample covers a larger solid angle and needs less subpixel refinement.
struct ScreenTraceBudget {
    int steps;
    int refinements;
};
const ScreenTraceBudget glossy_trace = ScreenTraceBudget(KV_SSR_STEPS, 5);
const ScreenTraceBudget diffuse_trace = ScreenTraceBudget(9, 2);
const ScreenTraceBudget sunlight_trace = ScreenTraceBudget(15, 3);

struct ScreenHit {
    vec2 uv;
    vec3 position;
    float travel;
};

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
    float stride = max(0.078, length(ray_origin) * 1.9 / renderSize().y);
    for (int step_index = 0; step_index < budget.steps; step_index++) {
        float previous_distance = ray_distance;
        ray_distance = min(ray_distance + stride, reach);
        vec4 clip = clip_origin + ray_distance * clip_direction;
        vec3 projected_point = clip.xyz * (0.5 / clip.w) + bias;
        if (clip.w <= 0.0 || any(greaterThanEqual(abs(projected_point.xy - 0.5), vec2(0.5)))) break;
        if (screenBehind(ray_origin + ray_direction * ray_distance, projected_point,
                         ivec2(projected_point.xy * render_size))) {
            SceneHit candidate = opaque_hit(projected_point.xy);
            if (!candidate.found) break;
            vec3 ray_position = ray_origin + ray_direction * ray_distance;
            if (length(ray_position) - length(candidate.position)
                >= max(0.18, 0.028 * length(ray_position) + stride))
                break;
            for (int refinement = 0; refinement < budget.refinements; refinement++) {
                float mid_distance = (previous_distance + ray_distance) * 0.5;
                vec4 refined_clip = clip_origin + mid_distance * clip_direction;
                vec3 mid_projection = refined_clip.xyz * (0.5 / refined_clip.w) + bias;
                // Only the final hit decides validity. Keep intermediate
                // depth fetches inside the active viewport during refinement.
                mid_projection.xy = clamp(mid_projection.xy, 0.5 / render_size, 1.0 - 0.5 / render_size);
                if (screenBehind(ray_origin + mid_distance * ray_direction, mid_projection,
                                 ivec2(mid_projection.xy * render_size)))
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
        if (ray_distance >= reach) break;
        stride *= 1.0 + 5.6 / float(budget.steps);
    }
    return 0.0;
}
