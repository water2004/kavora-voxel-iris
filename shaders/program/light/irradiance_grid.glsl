// The same pixel owns a ray, its supporting plane and its normal map.
ivec2 receiver_pixel(ivec2 texel, ivec2 size) {
    return ivec2((vec2(texel) + 0.5) * renderSize() / vec2(size));
}

// A sloping floor can span many metres between two adjacent rays. Measure
// the distance to the neighbour's plane, independent of the view angle.
// Plane offsets use the normal decoded from the same half floats as the reader.
vec4 receiver_plane(vec3 position, vec3 face, float age) {
    vec2 encoded = unpackHalf2x16(packHalf2x16(octEncode(face)));
    return vec4(dot(position, octDecode(encoded)), encoded, age);
}

float plane_weight(vec4 receiver, vec3 position, vec3 face, float pixel_span) {
    if (receiver.w <= 0.0) return 0.0;
    vec3 neighbor_face = octDecode(receiver.yz);
    float alignment = smoothstep(0.65, 0.98, dot(face, neighbor_face));
    float separation = abs(dot(neighbor_face, position) - receiver.x);
    float tolerance = 0.012 + pixel_span + 0.0005 * abs(receiver.x);
    return alignment * (1.0 - smoothstep(tolerance, 2.0 * tolerance, separation));
}

// Each 2x2 footprint uses its upper-right sample. Place its centre back
// at that full-resolution pixel for reprojection and the final gather.
// On odd axes the rounding error changes sign across the viewport.
vec2 irradiance_texel(vec2 screen_uv, ivec2 size) {
    vec2 resolution = renderSize();
    vec2 sample_offset = mix(vec2(0.0), vec2(0.5), equal(resolution, 2.0 * vec2(size)));
    return (screen_uv - sample_offset / resolution) * vec2(size) - 0.5;
}
