#include "/lib/core/gbuffer.glsl"
// Compare near depth directly in clip space. Distant geometry has its own projection.
bool screenBehind(vec3 ray_position, vec3 projected_point, ivec2 pixel) {
    float depth = texelFetch(depthtex1, pixel, 0).r;
    if (depth < 1.0) return projected_point.z > depth;
#ifdef VOXY
    depth = texelFetch(vxDepthTexOpaque, pixel, 0).r;
    if (depth > 0.0 && depth < 1.0) {
        vec3 surface = distant_position(projected_point.xy, depth);
        return dot(ray_position - surface, ray_position) > 0.0;
    }
#endif
    return false;
}

float bedSupport(vec2 screen_uv) {
    vec2 edge_pixels = min(screen_uv, 1.0 - screen_uv) / pixelSize();
    return smoothstep(0.0, 2.0, min(edge_pixels.x, edge_pixels.y));
}

vec4 registeredBed(vec3 hit_position) {
    vec3 projected_hit = toScreen(hit_position);
    if (projected_hit.z <= 0.0 || any(greaterThanEqual(abs(projected_hit.xy - 0.5), vec2(0.5)))) return vec4(0.0);
    vec2 pixel = projected_hit.xy / pixelSize() - 0.5;
    ivec2 base_pixel = ivec2(floor(pixel));
    vec2 fraction = fract(pixel);
    float pixel_span = max(1e-6, pixelSpan(length(hit_position)));
    vec4 radiance_and_weight = vec4(0.0);
    for (int corner = 0; corner < 4; corner++) {
        ivec2 corner_offset = ivec2(corner & 1, corner >> 1);
        ivec2 sample_pixel = base_pixel + corner_offset;
        if (any(greaterThanEqual(uvec2(sample_pixel), uvec2(renderSize())))) continue;
        SceneHit surface = opaque_hit((vec2(sample_pixel) + 0.5) * pixelSize());
        if (!surface.found) continue;
        vec2 axis_weight = mix(1.0 - fraction, fraction, vec2(corner_offset));
        float sample_weight = axis_weight.x * axis_weight.y
                              * (1.0 - smoothstep(1.0, 2.0, length(surface.position - hit_position) / pixel_span));
        if (sample_weight > 0.0)
            radiance_and_weight += sample_weight * vec4(texelFetch(colortex6, sample_pixel, 0).rgb, 1.0);
    }
    return vec4(radiance_and_weight.rgb / max(radiance_and_weight.a, 1e-6),
                min(1.0, radiance_and_weight.a) * bedSupport(projected_hit.xy));
}

// The only input to secondary rays is opaque, unattenuated radiance.
// Validate depth against a ray segment rather than sampling a displaced UV.
// Keep the ray homogeneous during the walk. The scene depth is already
// projected. Reconstruct one world position at the accepted pixel only.
float screenRay(vec3 ray_origin, vec3 ray_direction, float reach, bool through_water, out vec2 hit_uv,
                out float hit_distance) {
    hit_distance = 0.0;
    hit_uv = vec2(0.0);
    vec4 clip_origin = gbufferProjection * (gbufferModelView * vec4(ray_origin, 1.0));
    vec4 clip_direction = gbufferProjection * (gbufferModelView * vec4(ray_direction, 0.0));
    vec3 bias = vec3(0.5 + currentJitter(), 0.5);
    vec2 render_size = renderSize();
    float ray_distance = 0.045;
    float stride = max(0.078, length(ray_origin) * 1.9 / renderSize().y);
    for (int step_index = 0; step_index < KV_SSR_STEPS; step_index++) {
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
            if (length(ray_position) - length(candidate.position) >= max(0.18, 0.028 * length(ray_position) + stride))
                break;
            for (int refinement = 0; refinement < 5; refinement++) {
                float mid_distance = (previous_distance + ray_distance) * 0.5;
                vec4 refined_clip = clip_origin + mid_distance * clip_direction;
                vec3 mid_projection = refined_clip.xyz * (0.5 / refined_clip.w) + bias;
                if (screenBehind(ray_origin + mid_distance * ray_direction, mid_projection,
                                 ivec2(mid_projection.xy * render_size)))
                    ray_distance = mid_distance;
                else
                    previous_distance = mid_distance;
            }
            vec4 refined_clip = clip_origin + ray_distance * clip_direction;
            hit_uv =
                (floor((refined_clip.xy * (0.5 / refined_clip.w) + bias.xy) * render_size) + 0.5) / render_size;
            if (any(greaterThanEqual(abs(hit_uv - 0.5), vec2(0.5)))) return 0.0;
            SceneHit refined = opaque_hit(hit_uv);
            if (!refined.found) return 0.0;
            vec3 surface_position = refined.position;
            float travel = dot(surface_position - ray_origin, ray_direction);
            if (travel < 0.03 || travel > reach) return 0.0;
            hit_distance = travel;
            if (through_water) {
                float error = length(surface_position - (ray_origin + travel * ray_direction));
                float tolerance = max(0.035, 1.25 * pixelSpan(length(surface_position)));
                return bedSupport(hit_uv) * (1.0 - smoothstep(0.65 * tolerance, 1.25 * tolerance, error))
                       * (1.0 - smoothstep(0.8 * reach, reach, travel));
            }
            // A front depth can be the back of an overhanging ledge
            // when seen in a reflection. Keep two-sided cutouts.
            vec4 face = texelFetch(colortex3, ivec2(hit_uv * render_size), 0);
            int material_id = unpackSurfaceId(face);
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
        stride *= 1.0 + 5.6 / float(KV_SSR_STEPS);
    }
    return 0.0;
}

// The screen, the secondary hit and the unobstructed pixel behind the
// surface are distinct ray endpoints. Beer attenuation precedes blending.
