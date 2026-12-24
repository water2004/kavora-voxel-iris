#include "/lib/cloud/state.glsl"
#include "/lib/cloud/filter.glsl"
// All storage is X, Z, height. Each cascade is a separate torus in XZ
// and a clamped, quadratically stretched stack in altitude. The two spare
// half cells keep trilinear filtering away from the other cascades.
const float CLOUD_RANGE = 24000.0;
float cloud_extinction() {
    return 0.178 * cloudDensity();
}

// Reserve the first 48 m for high frequency self-shadowing. The
// optical grid stores the remaining sun integral at the shading point.
const float CLOUD_NEAR_SUN = 48.0;

// Above terrain the upper deck remains sunlit for longer. The beam
// lookup in skyview.comp uses this same solar to lunar transition.
vec3 cloudLight() {
    return sunDir().y < -0.061 ? -sunDir() : sunDir();
}

const vec4 CLOUD_JOIN = vec4(1190.0, 3230.0, 8640.0, 21000.0);
const vec4 CLOUD_END = vec4(1650.0, 4260.0, 11520.0, 24000.0);

float cloudHeight(float cell) {
    return CLOUD_BASE + cell * (12.0 + 0.09375 * cell);
}

float heightCell(float height) {
    float height_above_base = max(0.0, height - CLOUD_BASE);
    return 2.0 * height_above_base / (12.0 + sqrt(144.0 + 0.375 * height_above_base));
}

int cloudLevel(float horizontal_distance) {
    return horizontal_distance < CLOUD_END.x   ? 0
           : horizontal_distance < CLOUD_END.y ? 1
           : horizontal_distance < 11520.0     ? 2
                                               : 3;
}

// Position relative to the eye in XZ, absolute altitude in Y. Sampling
// wraps only the physical storage, never the world coordinates used to
// populate it. Low bits are sufficient at the world border.
vec2 cloudGridXZ(int level, vec2 horizontal_position) {
    vec4 grid = cloudResidual[level];
    return (horizontal_position + grid.xy) * grid.w + vec2(cloudWindow[level].xy & 255);
}

vec3 cloudUVW(int level, vec2 xz, float height_cell) {
    return vec3(xz, clamp(height_cell, 0.5, 127.5) + float(level * 128)) / vec3(256.0, 256.0, 512.0);
}

bool cloudRefresh(int level) {
    return cloudRelight != 0 || ((frameCounter - level) & responseMask) == 0;
}

bool cloudDirty(int level) {
    return any(notEqual(cloudWindow[level].zw, ivec2(0)));
}

bool cloudNew(ivec2 local, int level) {
    // local is the unsigned cell index in the NEW window. A previous
    // local coordinate outside the old window identifies the exposed L.
    return any(greaterThanEqual(uvec2(local + cloudWindow[level].zw), uvec2(256)));
}

ivec2 cloudBlock(ivec2 cell, int level) {
    int stride = int(cloudResidual[level].z);
    return cell * stride + (stride >> 1);
}

// In overcast conditions the gap between convection towers fills
// progressively with layered condensate. Keep this envelope independent
// of the four convective families and use it in every distance band.
float deckFraction() {
    float rain_deck = smoothstep(0.04, 0.86, rainStrength) * saturate(cloudCover());
    return max(rain_deck, smoothstep(1.07, 1.83, cloudCover()));
}

float layerWater(float front, float span) {
    return front * (0.39 - 0.14 * rainStrength + 0.085 * saturate(thunderStrength))
           * smoothstep(100.0, 480.0, span);
}

// Fraction of a coarse cell expected to survive detail erosion. Both the
// distant horizon and the ground shadow integrate unresolved cloud edges.
float surviving_cloud_fraction(vec4 material) {
    float profile = max(0.001, material.r);
    float kind = saturate(material.b / profile);
    float half_coverage = 0.108 + 0.118 * kind;
    return exp2(-pow(half_coverage / profile, 2.25 + 4.0 * kind * kind));
}

float convectiveGrowth(float height_cell, vec2 state, vec4 mass) {
    float height_factor = smoothstep(15.0, 78.0, height_cell);
    float humidity = mix(state.x, state.y, 0.19 + 0.54 * height_factor);
    float threshold = mass.w / max(0.001, mass.r);
    return smoothstep(max(0.0, threshold - 0.17), threshold + 0.075, humidity);
}

vec2 forecastOrigin() {
    return vec2(uvec2(cloudSeed, cloudSeed >> 16) & 65535u) * (1.0 / 65536.0);
}

// Distant liquid uses the last snap origin. One column is twice as
// wide as in the fourth ring. An eight-cell shift remains exact.
ivec2 farCell(ivec2 local) {
    return (cloudWindow[3].xy >> 1) + local - 256;
}

ivec2 farBlock(ivec2 cell) {
    return (cell * 2 + 1) * int(cloudResidual[3].z);
}

bool farNew(ivec2 local) {
    ivec2 shift = cloudWindow[3].zw;
    // A saturated CPU shift may denote a much larger teleport.
    return any(greaterThanEqual(abs(shift), ivec2(256)))
           || any(greaterThanEqual(uvec2(local + (shift >> 1)), uvec2(512)));
}

// Fill only the portion of the sample not already occupied by a plume.
// Keep the condensate and type premultiplied by the new coverage.
void addDeck(inout vec4 field, vec4 air, float height_cell, float front, float water) {
    float height_above_base = cloudHeight(height_cell) - air.z;
    float inward = min(height_above_base, air.w - height_above_base);
    float deck_water = water * smoothstep(0.0, min(168.0, air.w * 0.43), inward);
    float layer = deck_water * (1.0 - field.r);
    field.rgb +=
        layer * vec3(1.0, 0.295 + 0.03 * rainStrength + 0.025 * saturate(thunderStrength), 0.075 + 0.26 * air.g);
    field.a = max(field.a, front * clamp(inward / 128.0, 0.0, 1.0));
}
