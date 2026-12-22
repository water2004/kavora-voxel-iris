#ifndef VOXEL_EMISSION
#define VOXEL_EMISSION

// Weak decorative sources are largely self-luminous. Keep a continuous
// transition to torch-like output between game light levels 7 and 10.
float lampGain(float level) {
    return .035+.965*smoothstep(7./15., 10./15., level);
}

float emitterRise(uint type) { return type == 7u ? .15 : 0.; }

vec3 lampCenter(ivec3 cell, uint kind) {
    return vec3(cell)+vec3(.5, .5+emitterRise(kind), .5);
}

// Split each source by distance to the receiver, independent of how many
// other lights share its tile. Within two sample spacings even the sign
// of the incident cosine can change over a probe's support. Fade to the
// low-frequency field over the next two spacings (one 4-cell brick).
const float NEAR_LAMP_RADIUS = 4.;
float nearLampWeight(float r2) {
    float limit = NEAR_LAMP_RADIUS*NEAR_LAMP_RADIUS;
    return 1.-smoothstep(.25*limit, limit, r2);
}

// The same finite emitter is evaluated at a surface, a probe or from
// an isolated brick. Only the quality of the visibility query changes.
const float LAMP_RADIUS = 14.;
float lampIntensity(float level, float r2, bool fullBlock) {
    float radius = min(LAMP_RADIUS, 4.+level*15.);
    float edge = max(0., 1.-r2/(radius*radius));
    // Spread a block-sized source over its emitting area. Close receivers
    // see a broad panel while distant receivers retain the same flux.
    float spread = fullBlock ? 1.82 : .38;
    return 5.8*level*level*sqrt(level)*lampGain(level)*edge*edge/(r2+spread);
}
float lampIntensity(float level, float r2) {
    return lampIntensity(level, r2, false);
}

// Game light levels specify reach. Keep the surface's own colour and
// texture contrast, including black ink, lamp housings and cutout edges.
// A broad LabPBR mask should retain the same texture contrast as a small
// bright detail. Normalize only the visible surface, never the light field.
float maskGain(float mean) { return 5./(1.+4.*mean); }

vec3 luminousPaint(vec3 albedo, float level, bool fullBlock) {
    float peak = max(albedo.r, max(albedo.g, albedo.b));
    float coverage = fullBlock ? 1. : smoothstep(.07, .49, peak);
    return albedo*(level*level*coverage*(.38+.46*peak));
}

// The green channel of the animated fluid texture varies much more
// than its nearly constant red. Retain its spatial variation in the
// high-energy tail while preserving a red-orange mean for transport.
vec3 molten(vec3 albedo) {
    float g = albedo.g;
    float hot = saturate((g-.082)*4.1);
    return KV_EMISSION*vec3(1.38+4.95*g, .052+1.94*g+.88*hot, .016+.165*g+.48*hot*hot);
}
#endif
