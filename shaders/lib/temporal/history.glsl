// colortex10.a stores the PREVIOUS frame's distance in blocks, not
// colortex7's motion tag. Negative values exclude non-static receivers
// from the static TAA path. Keep within the finite range of a half-float attachment.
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

// Signed history tags distinguish sky, actors and opaque surfaces. Take the
// nearest tag even when the colour itself has been filtered across pixels.
struct HistorySurface {
    float tag;
    bool actor;
    bool sky;
    float distance_to_eye;
};

HistorySurface previous_surface(sampler2D history_color, vec2 previous_uv) {
    float tag = nearest_history(history_color, previous_uv).a;
    bool actor = tag < FORWARD_HISTORY;
    bool sky = tag < 0.0 && !actor;
    float distance_to_eye = max(tag, 0.1);
    if (actor)
        distance_to_eye = max(0.1, ACTOR_HISTORY - tag);
    else if (sky)
        distance_to_eye = 1e4;
    return HistorySurface(tag, actor, sky, distance_to_eye);
}
