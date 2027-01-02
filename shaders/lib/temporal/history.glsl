// colortex10.a stores the PREVIOUS frame's distance in blocks, not
// colortex7's motion tag. Negative values exclude non-static receivers
// from the static TAA path. Keep within the finite range of a half-float attachment.
// A common finite distance lets sky pixels use the same relative-error test.
const float sky_history_distance = 1e4;
const float SKY_HISTORY = -1.0;
// Sky seen through a cutout may disappear for one jitter phase. A new
// tree loading over open sky must still discard the old sky colour.
const float FOLIAGE_GAP_HISTORY = -1.125;
// The pane and its clear holes have identical front depth, but their
// colours follow different images. Keep the printed footprint separate.
const float GLASS_PRINT_HISTORY = -1.25;
const float FORWARD_HISTORY = -1.5;
// The centre hit the background, but the reconstruction filter also
// covered a moving model. This colour cannot become static history.
const float ACTOR_EDGE_HISTORY = -1.75;
const float ACTOR_HISTORY = -2.0;
// (-1, 0) holds the inverse range of foliage receivers. Reciprocal
// depth keeps half-float relative precision without reserving a far plane.
float encode_history(vec3 position, bool sky, bool actor, bool foliage, float overlay_alpha) {
    if (overlay_alpha > 0.0) return FORWARD_HISTORY;
    if (sky) return SKY_HISTORY;
    float distance_metres = min(60000.0, length(position));
    if (foliage) return -1.0 / (1.0 + distance_metres);
    return actor ? ACTOR_HISTORY - distance_metres : distance_metres;
}

vec4 nearest_history(sampler2D history, vec2 screen_uv) {
    // Never interpolate the sign of a surface class across an edge.
    ivec2 size = textureSize(history, 0);
    ivec2 pixel = clamp(ivec2(screen_uv * size), ivec2(0), size - 1);
    return texelFetch(history, pixel, 0);
}

// Signed history tags distinguish sky, actors, foliage and static surfaces. Take the
// nearest tag even when the colour itself has been filtered across pixels.
struct HistorySurface {
    float tag;
    bool actor;
    bool foliage;
    bool sky;
    float distance_to_eye;
};

HistorySurface previous_surface(float tag) {
    bool actor = tag <= ACTOR_HISTORY;
    bool sky = tag == SKY_HISTORY || tag == FOLIAGE_GAP_HISTORY || tag == FORWARD_HISTORY;
    bool foliage = tag > SKY_HISTORY && tag < 0.0;
    float distance_to_eye = max(tag, 0.1);
    if (actor)
        distance_to_eye = max(0.1, ACTOR_HISTORY - tag);
    else if (foliage)
        distance_to_eye = max(0.1, -1.0 / tag - 1.0);
    else if (sky)
        distance_to_eye = sky_history_distance;
    return HistorySurface(tag, actor, foliage, sky, distance_to_eye);
}
