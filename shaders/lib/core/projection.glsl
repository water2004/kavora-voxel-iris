#ifndef KV_PROJECTION
#define KV_PROJECTION
uniform mat4 gbufferProjectionInverse;

// During world entry Iris can submit a level before the window has a
// perspective projection. No screen ray or depth sample exists in that frame.
bool camera_ready() {
    vec3 vertical = gbufferProjectionInverse[1].xyz;
    return !any(isnan(vertical)) && !any(isinf(vertical)) && any(notEqual(vertical, vec3(0.0)));
}
#endif
