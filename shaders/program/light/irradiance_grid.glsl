// The same pixel owns a ray, its supporting plane and its normal map.
ivec2 receiver_pixel(ivec2 texel, ivec2 size) {
    vec2 resolution = render_extent();
    vec2 center = vec2(texel) + 0.5;
    // At exactly half resolution, dividing then truncating can select
    // the pixel to the left of the intended integer boundary.
    vec2 projected = center * resolution / vec2(size);
    return ivec2(mix(projected, center * 2.0, equal(resolution, 2.0 * vec2(size))));
}

// A sloping floor can span many metres between two adjacent rays. Measure
// the distance to the neighbour's plane, independent of the view angle.
// Plane offsets use the normal decoded from the same half floats as the reader.
vec4 receiver_plane(vec3 position, vec3 face) {
    vec2 encoded = unpackHalf2x16(packHalf2x16(encode_octahedral(face)));
    return vec4(dot(position, decode_octahedral(encoded)), encoded, 1.0);
}

float plane_weight(vec4 receiver, vec3 position, vec3 face, float pixel_span) {
    if (receiver.w <= 0.0) return 0.0;
    vec3 neighbor_face = decode_octahedral(receiver.yz);
    float alignment = smoothstep(0.65, 0.98, dot(face, neighbor_face));
    float separation = abs(dot(neighbor_face, position) - receiver.x);
    float tolerance = 0.012 + pixel_span + 0.0005 * abs(receiver.x);
    return alignment * (1.0 - smoothstep(tolerance, 2.0 * tolerance, separation));
}

// Invert receiver_pixel on each 2x2 axis in pixel units. A round trip
// through normalized UV can leave a tiny nonzero tap on an unrelated
// surface, which takes the entire weight if every other tap is rejected.
// Odd viewports and scaled rendering still use their actual grid ratio.
vec2 irradiance_texel(vec2 pixel_center, ivec2 size) {
    vec2 resolution = render_extent();
    vec2 projected = pixel_center * vec2(size) / resolution;
    vec2 half_grid = (pixel_center - 0.5) * 0.5;
    return mix(projected, half_grid, equal(resolution, 2.0 * vec2(size))) - 0.5;
}
