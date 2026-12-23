// Both cloud and scene history omit the corner texels of a 4 x 4
// Catmull-Rom footprint. Each vec2 evaluates both axes independently.
struct CubicKernel {
    vec2 inner_uv;
    vec2 lower_uv;
    vec2 upper_uv;
    vec2 inner_weight;
    vec2 weight_minus_one;
    vec2 weight_plus_two;
    vec2 inner_fraction;
    vec2 gather_uv;
    float retained_weight;
};

CubicKernel cubic_kernel(vec2 previous_uv, vec2 texture_size) {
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

    // The centre uses four texels. Each outer row or column needs
    // one bilinear read aligned with the centre along the other axis.
    vec2 outer_weight = weight_minus_one + weight_plus_two;
    return CubicKernel((first_inner_center + inner_fraction) / texture_size,
                       (first_inner_center - 1.0) / texture_size, (first_inner_center + 2.0) / texture_size,
                       inner_weight, weight_minus_one, weight_plus_two, inner_fraction,
                       (first_inner_center + 0.5) / texture_size, 1.0 - outer_weight.x * outer_weight.y);
}
