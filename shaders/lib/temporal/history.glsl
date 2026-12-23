// colortex10.a stores the PREVIOUS frame's distance in blocks, not
// colortex7's motion tag. Negative values exclude non-static receivers
// from SSGI. Keep within the finite range of a half-float attachment.
const float SKY_HISTORY = -1.0;
const float FORWARD_HISTORY = -1.5;
const float ACTOR_HISTORY = -2.0;
float encode_history(vec3 position, bool sky, bool actor, float overlay_alpha) {
    if (overlay_alpha > 0.0) return FORWARD_HISTORY;
    if (sky) return SKY_HISTORY;
    float distance_metres = min(60000.0, length(position));
    return actor ? ACTOR_HISTORY - distance_metres : distance_metres;
}

vec4 nearest_history(sampler2D history, vec2 screen_uv) {
    // Never interpolate the sign of a surface class across an edge.
    ivec2 size = textureSize(history, 0);
    ivec2 pixel = clamp(ivec2(screen_uv * size), ivec2(0), size - 1);
    return texelFetch(history, pixel, 0);
}
