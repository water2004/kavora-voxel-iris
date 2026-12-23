// Reconstruct a moving pixel between the previous frame's texel centres.
// Catmull-Rom interpolation normally needs a 4 x 4 neighbourhood. We omit
// the four corners and combine the inner pair of weights on each axis.
// Every vec2 below holds the same calculation for the x and y axes.
vec3 sample_cubic_history(sampler2D history_color, vec2 previous_uv) {
    vec2 texture_size = vec2(textureSize(history_color, 0));
    // In this coordinate system, integer positions land on texel centres.
    vec2 texel_position = previous_uv * texture_size - 0.5;
    vec2 fraction = fract(texel_position);
    vec2 first_inner_center = floor(texel_position) + 0.5;

    // The four taps along either axis are at offsets -1, 0, +1 and +2.
    // Their weights sum to one. The negative outer lobes preserve detail.
    vec2 remaining = 1.0 - fraction;
    vec2 weight_minus_one = -0.5 * fraction * remaining * remaining;
    vec2 weight_plus_two = -0.5 * fraction * fraction * remaining;
    vec2 weight_plus_one = fraction * (0.5 + fraction * (2.0 - 1.5 * fraction));
    vec2 inner_weight = 1.0 - weight_minus_one - weight_plus_two;
    vec2 inner_fraction = weight_plus_one / inner_weight;

    // Gather the central four texels in OpenGL order. Take square roots
    // before blending so an intense highlight spreads less into dark pixels.
    vec2 gather_uv = (first_inner_center + 0.5) / texture_size;
    vec2 opposite_fraction = 1.0 - inner_fraction;
    vec4 gather_weights = vec4(opposite_fraction.x, inner_fraction.x, inner_fraction.x, opposite_fraction.x)
                        * vec4(inner_fraction.y, inner_fraction.y, opposite_fraction.y, opposite_fraction.y);
    vec3 center_color = vec3(
        dot(gather_weights, sqrt(max(textureGather(history_color, gather_uv, 0), 0.0))),
        dot(gather_weights, sqrt(max(textureGather(history_color, gather_uv, 1), 0.0))),
        dot(gather_weights, sqrt(max(textureGather(history_color, gather_uv, 2), 0.0)))
    );

    // Each outer row or column uses one hardware bilinear sample. Its
    // position along the other axis already includes the inner weights.
    vec2 inner_uv = (first_inner_center + inner_fraction) / texture_size;
    vec2 lower_uv = (first_inner_center - 1.0) / texture_size;
    vec2 upper_uv = (first_inner_center + 2.0) / texture_size;
    vec3 left_color = sqrt(max(textureLod(history_color, vec2(lower_uv.x, inner_uv.y), 0.0).rgb, 0.0));
    vec3 right_color = sqrt(max(textureLod(history_color, vec2(upper_uv.x, inner_uv.y), 0.0).rgb, 0.0));
    vec3 bottom_color = sqrt(max(textureLod(history_color, vec2(inner_uv.x, lower_uv.y), 0.0).rgb, 0.0));
    vec3 top_color = sqrt(max(textureLod(history_color, vec2(inner_uv.x, upper_uv.y), 0.0).rgb, 0.0));

    vec3 weighted_color = center_color * (inner_weight.x * inner_weight.y)
        + inner_weight.y * (weight_minus_one.x * left_color + weight_plus_two.x * right_color)
        + inner_weight.x * (weight_minus_one.y * bottom_color + weight_plus_two.y * top_color);

    // Renormalize the remaining taps, then return to linear HDR.
    vec2 outer_weight = weight_minus_one + weight_plus_two;
    float retained_weight = 1.0 - outer_weight.x * outer_weight.y;
    vec3 filtered_color = max(vec3(0.0), weighted_color / retained_weight);
    return filtered_color * filtered_color;
}
