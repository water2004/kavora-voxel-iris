#include "/lib/temporal/cubic_kernel.glsl"

vec4 sample_cubic_history(sampler2D history_color, vec2 previous_uv) {
    CubicKernel kernel = cubic_kernel(previous_uv, vec2(textureSize(history_color, 0)));
    // A cubic footprint crossing a moving silhouette or a window rim
    // would feed its colour to the background, even if the nearest tag agrees.
    // Gather order is upper left, upper right, lower right, lower left.
    vec4 tags = textureGather(history_color, kernel.gather_uv, 3);
    bvec4 actors = lessThanEqual(tags, vec4(ACTOR_EDGE_HISTORY));
    bvec4 glass_prints = equal(tags, vec4(GLASS_PRINT_HISTORY));
    if ((any(actors) && !all(actors)) || (any(glass_prints) && !all(glass_prints)))
        return nearest_history(history_color, previous_uv);
    bool right = kernel.inner_fraction.x >= 0.5;
    float nearest_tag = kernel.inner_fraction.y >= 0.5 ? (right ? tags.y : tags.x) : (right ? tags.z : tags.w);

    // Gather the central four texels in OpenGL order. Take square roots
    // before blending so an intense highlight spreads less into dark pixels.
    vec2 opposite_fraction = 1.0 - kernel.inner_fraction;
    vec4 gather_weights =
        vec4(opposite_fraction.x, kernel.inner_fraction.x, kernel.inner_fraction.x, opposite_fraction.x)
        * vec4(kernel.inner_fraction.y, kernel.inner_fraction.y, opposite_fraction.y, opposite_fraction.y);
    vec3 center_color =
        vec3(dot(gather_weights, sqrt(max(textureGather(history_color, kernel.gather_uv, 0), 0.0))),
             dot(gather_weights, sqrt(max(textureGather(history_color, kernel.gather_uv, 1), 0.0))),
             dot(gather_weights, sqrt(max(textureGather(history_color, kernel.gather_uv, 2), 0.0))));

    // Each outer row or column uses one hardware bilinear sample. Its
    // position along the other axis already includes the inner weights.
    vec3 left_color =
        sqrt(max(textureLod(history_color, vec2(kernel.lower_uv.x, kernel.inner_uv.y), 0.0).rgb, 0.0));
    vec3 right_color =
        sqrt(max(textureLod(history_color, vec2(kernel.upper_uv.x, kernel.inner_uv.y), 0.0).rgb, 0.0));
    vec3 bottom_color =
        sqrt(max(textureLod(history_color, vec2(kernel.inner_uv.x, kernel.lower_uv.y), 0.0).rgb, 0.0));
    vec3 top_color = sqrt(max(textureLod(history_color, vec2(kernel.inner_uv.x, kernel.upper_uv.y), 0.0).rgb, 0.0));

    vec3 weighted_color =
        center_color * (kernel.inner_weight.x * kernel.inner_weight.y)
        + kernel.inner_weight.y * (kernel.weight_minus_one.x * left_color + kernel.weight_plus_two.x * right_color)
        + kernel.inner_weight.x * (kernel.weight_minus_one.y * bottom_color + kernel.weight_plus_two.y * top_color);

    // Renormalize the remaining taps, then return to linear HDR.
    vec3 filtered_color = max(vec3(0.0), weighted_color / kernel.retained_weight);
    return vec4(filtered_color * filtered_color, nearest_tag);
}
