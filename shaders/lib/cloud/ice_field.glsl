#include "/lib/cloud/mips.glsl"
#include "/lib/cloud/front.glsl"
const float ICE_RADIUS = 6371000.0;
const float ICE_HORIZON = 102400.0;
// Two overlapping distributions of the precipitating crystals and the
// source populations. Each vec2 holds the base altitude and full thickness.
const vec2 ICE_FALL = vec2(5320.0, 232.0);
const vec2 ICE_HEAD = vec2(5468.0, 224.0);

vec2 iceAxes(vec2 horizontal_vector) {
    return vec2(dot(horizontal_vector, vec2(0.8, 0.6)), dot(horizontal_vector, vec2(-0.6, 0.8)));
}

// RG stores Cloud Lab's upper/lower streamers at 48 m per texel.
// B is a continuous ripple field at 16 m per texel. The weather page
// assigns the banks. Sampling the pattern never moves a region boundary.
struct IceRegion {
    vec2 stream_uv;
    vec2 ripple_uv;
    vec2 amount;
    vec2 lod;
};

IceRegion iceRegion(vec2 horizontal, float footprint, vec2 salt) {
    vec2 travel = iceAxes(horizontal);
    vec2 climate = icePhaseUV.zw + travel / 131072.0 + salt;
    float weather_lod = log2(max(1.0, footprint / 128.0));
    vec4 weather = iceField(vec3(climate, 1.0), weather_lod);
    vec2 material = icePhaseUV.xy + travel / 49152.0 + salt.yx;
    vec2 knots = mat2(5.0, -3.0, 3.0, 5.0) * material;
    vec2 turbulence = iceField(vec3(knots, 1.0), log2(max(1.0, footprint / 8.0))).ba - 0.5;
    weather.rg = clamp(weather.rg + 0.34 * turbulence, 0.0, 1.0);
    float cover = saturate(0.59 * cloudCover() * KV_ICE_COVER);
    float cloudy = smoothstep(-0.22, 0.22, 1.44 * cover - 0.22 - weather.r);
    float ripples = smoothstep(-0.17, 0.17, 1.34 * KV_ICE_RIPPLES - 0.17 - weather.g);

    // Use the broad front beneath the ice, rather than the weather at
    // the observer. Moist air with a strong water deck mutes the ice.
    vec2 origin = vec2((cloudWindow[0].xy * int(cloudResidual[0].z)) & 32767) + cloudResidual[0].xy;
    vec2 forecast = (origin + horizontal) / 32768.0 + weather_seed_offset();
    float humid = sample_front(forecast + weatherDrift.xy).humidity;
    float low_cover = smoothstep(0.38, 0.72, humid);
    vec2 amount = vec2(1.0 - ripples, ripples) * (cloudy * (1.0 - 0.47 * low_cover));
    vec2 flow = weather.ba - 0.5;
    vec2 stream = material + vec2(0.047, 0.082) * flow + 0.0034 * turbulence;
    vec2 ripple = material * 3.0 + 0.055 * flow + 0.005 * turbulence;
    return IceRegion(stream, ripple, amount, log2(max(vec2(1.0), footprint / vec2(48.0, 16.0))));
}

float iceColumn(IceRegion region, vec2 offset, bool upper, float cone_width) {
    float column = 0.0;
    if (region.amount.x > 0.0) {
        vec2 uv = region.stream_uv + offset / 49152.0;
        float lod = max(region.lod.x, log2(max(1.0, cone_width / 48.0)));
        vec2 streams = iceField(vec3(uv, 0.0), lod).rg;
        column = 0.91 * region.amount.x * (upper ? streams.r : streams.g);
    }
    if (!upper && region.amount.y > 0.0) {
        vec2 uv = region.ripple_uv + offset / 16384.0;
        float lod = max(region.lod.y, log2(max(1.0, cone_width / 16.0)));
        float mass = iceField(vec3(uv, 0.0), lod).b;
        // Cells first shrink towards their crests as air dries. The
        // remaining wisps fade without drawing the region contour.
        float coverage = region.amount.y;
        column += 0.96 * coverage * mass * mix(mass * mass, 1.0, coverage);
    }
    return column * KV_ICE_DENSITY;
}

float iceRangeWeight(float distance_to_ice) {
    return 1.0 - smoothstep(42000.0, ICE_HORIZON, distance_to_ice);
}

// Sparse columns transmit more light through the gaps than a uniform slab
// of the same mass. Use the same oblique-ray response for view and light.
float icePathDepth(float column, float path) {
    return column * path * inversesqrt(1.0 + 0.084 * path * path);
}

// Project the light onto both ice populations. A finite disk averages
// crystal groups over hundreds of metres before the beam reaches water
// clouds. Share one weather sample across the two nearby projections.
float incidentIceDepth(vec3 origin, vec3 light) {
    if (KV_ICE_DENSITY == 0.0 || KV_ICE_COVER == 0.0 || cloudCover() <= 0.0 || light.y <= 0.0) return 0.0;
    const float fall_center = ICE_FALL.x + 0.5 * ICE_FALL.y;
    const float head_center = ICE_HEAD.x + 0.5 * ICE_HEAD.y;
    float climb = 0.5 * (head_center + fall_center) - origin.y - 0.5 * dot(origin.xz, origin.xz) / ICE_RADIUS;
    float slope = light.y + dot(origin.xz, light.xz) / ICE_RADIUS;
    if (climb <= 0.0) return 0.0;
    float incidence = sqrt(slope * slope + 2.0 * climb * dot(light.xz, light.xz) / ICE_RADIUS);
    float distance_to_ice = 2.0 * climb / (slope + incidence);
    if (distance_to_ice >= ICE_HORIZON) return 0.0;
    float disk_width = 2.0 * SUN_RADIUS * distance_to_ice * inversesqrt(incidence);
    IceRegion region = iceRegion(origin.xz + light.xz * distance_to_ice, disk_width, weather_seed_offset());
    vec2 shift = iceAxes(light.xz) * (0.5 * (head_center - fall_center) / incidence);
    float column = iceColumn(region, -shift, false, disk_width) + iceColumn(region, shift, true, disk_width);
    return iceRangeWeight(distance_to_ice) * icePathDepth(column, 1.0 / incidence);
}
