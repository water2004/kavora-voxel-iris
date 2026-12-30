struct Highlight {
    vec3 normal;
    vec3 view;
    vec3 f0;
    float alpha2;
    float coherent_area;
};

// Relief can face away from a lamp, but cannot expose the back of
// the supporting plane. Fade both lobes at its geometric horizon.
float direct_cosine(vec3 face, vec3 shading, vec3 direction) {
    return clamp(dot(shading, direction), 0.0, 2.0 * max(0.0, dot(face, direction)));
}

// The reflected image integrates the narrow peak. Represent only the
// unresolved tail analytically, using the same roughness boundary as
// mirror_fraction so the proxy cannot create a second image of the light.
Highlight lamp_highlight_tail(Highlight highlight, vec3 broad) {
    float resolved = 1.0 - min(broad.r, min(broad.g, broad.b));
    const float tail_alpha = mirror_roughness_limit * mirror_roughness_limit;
    if (highlight.alpha2 > 0.0)
        highlight.alpha2 = mix(highlight.alpha2, max(highlight.alpha2, tail_alpha * tail_alpha), resolved);
    return highlight;
}

// Return the specular BRDF times pi. Light intensities use E/pi for white
// Lambertian reflection. Widen the half-vector lobe by the finite emitter
// radius, retaining a normalized distribution as the emitter approaches.
vec3 ggx(Highlight highlight, vec3 light_direction, float radius2) {
    float normal_dot_light = dot(highlight.normal, light_direction);
    if (highlight.alpha2 <= 0.0 || normal_dot_light <= 0.001) return vec3(0.0);
    float normal_dot_view = max(0.001, dot(highlight.normal, highlight.view));
    float effective_alpha_squared = highlight.alpha2 + 0.25 * radius2;
    vec3 half_vector = normalize(highlight.view + light_direction);
    float normal_dot_half = saturate(dot(highlight.normal, half_vector));
    float distribution_denominator =
        effective_alpha_squared * normal_dot_half * normal_dot_half + (1.0 - normal_dot_half * normal_dot_half);
    float view_masking_term =
        sqrt(effective_alpha_squared + (1.0 - effective_alpha_squared) * normal_dot_view * normal_dot_view);
    float light_masking_term =
        sqrt(effective_alpha_squared + (1.0 - effective_alpha_squared) * normal_dot_light * normal_dot_light);
    float smith = 0.5 / (normal_dot_light * view_masking_term + normal_dot_view * light_masking_term);
    float edge = 1.0 - saturate(dot(highlight.view, half_vector));
    float edge2 = edge * edge;
    return mix(highlight.f0, vec3(1.0), edge * edge2 * edge2)
           * (highlight.coherent_area * smith * effective_alpha_squared / (distribution_denominator * distribution_denominator));
}

vec3 visible_normal(vec3 geometric_normal, vec3 shading_normal, vec3 view_direction) {
    // Keep visible relief walls intact. Only fold a back-facing map
    // normal back to the horizon of the view.
    float normal_dot_view = dot(shading_normal, view_direction);
    if (normal_dot_view >= 0.0) return shading_normal;
    vec3 tangent = shading_normal - normal_dot_view * view_direction;
    return dot(tangent, tangent) > 1e-8 ? normalize(tangent) : geometric_normal;
}
