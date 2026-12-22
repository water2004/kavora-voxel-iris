#include "/lib/dimensions.glsl"
#include "/lib/cloud/state.glsl"
#ifdef KV_TEMPORAL_SAMPLING
const float temporalEnabled = 1.;
#else
const float temporalEnabled = 0.;
#endif
// Water is the front endpoint. Glass is composed after its opaque background.
float cloudEndpoint(vec2 tc) {
    vec3 p;
    bool water = interfaceAt(tc).material == MAT_WATER;
    return surfaceAt(tc, water, p)?min(CLOUD_SKY-32., length(p)):CLOUD_SKY;
}
vec2 cloudOffset() {
    // Shift the ray lattice, not the world grid. Reconstruct uses the
    // same offset. No temporal dither if the player has disabled TAA.
    return temporalEnabled>.5 ? .84*(fract(vec2(.754877666, .569840291)*float(frameCounter&63)+.5)-.5) : vec2(0.);
}

float acceptEndpoint(float stop, vec2 meta) {
    // Separate disocclusions from changes behind the optically active
    // segment. A thin foreground object can never borrow a sky sample.
    float tol = 3.+.06*min(stop, meta.y);
    float agree = 1.-smoothstep(.35*tol, 2.*tol, abs(stop-meta.y));
    float clear = meta.x>0.?smoothstep(1.08, 1.52, min(stop, meta.y)/meta.x):0.;
    return max(agree, clear);
}
