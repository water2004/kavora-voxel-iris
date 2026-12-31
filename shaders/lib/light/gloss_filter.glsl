// The two passes integrate the same reflected cone. The width along
// each image axis comes from the actual projection, including zoom and
// grazing incidence. A unit ray avoids dependence on camera translation.
float gloss_radius(vec3 ray, vec3 normal, float angular_width, int axis) {
    mat4 rows = transpose(gbufferProjection * gbufferModelView);
    vec3 perspective = rows[3].xyz;
    vec3 row = rows[axis].xyz;
    float inverse_depth = 1.0 / max(1e-6, dot(perspective, ray));
    vec3 gradient = row - dot(row, ray) * inverse_depth * perspective;
    float scale = length(dot(gradient, normal) * ray - dot(ray, normal) * gradient);
    return 0.5 * render_extent()[axis] * inverse_depth * scale * angular_width;
}

// Integrate a GGX marginal over pixel cells, including partial outer
// cells so taps enter continuously as the reflected object recedes.
float gloss_weight(float offset, float radius) {
    vec2 bounds = clamp(offset + vec2(-0.5, 0.5), -radius, radius);
    vec2 integral = bounds * inversesqrt(bounds * bounds + 0.25 * radius * radius);
    return integral.y - integral.x;
}

vec3 root_radiance(vec3 light) {
    return light * inversesqrt(max(1e-10, luminance(light)));
}
